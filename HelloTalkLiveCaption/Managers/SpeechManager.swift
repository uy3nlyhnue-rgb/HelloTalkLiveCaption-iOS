import Foundation
import Speech
import AVFoundation

/// Dual-language speech recognizer (English Live Caption + Vietnamese Push-to-Speak)
/// plus Smart Silence Turn Detector (~1.4s pauses) for iPhone 14 Plus.
final class SpeechManager: NSObject {
    static let shared = SpeechManager()

    private let enRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let viRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "vi-VN"))

    private let audioEngine = AVAudioEngine()
    private var activeRequest: SFSpeechAudioBufferRecognitionRequest?
    private var activeTask: SFSpeechRecognitionTask?
    private var restartWorkItem: DispatchWorkItem?

    private(set) var isListening = false
    private(set) var isVietnamesePttActive = false
    private var lastVoiceTimestamp = Date()
    private var turnSilenceFired = false
    private var latestViPttTranscript = ""

    var onPartialSpeech: ((String) -> Void)?
    var onFinalSpeech: ((String) -> Void)?
    var onSpeakerTurnPause: (() -> Void)?
    var onVietnamesePttPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
    }

    func requestPermissions(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { authStatus in
            DispatchQueue.main.async {
                guard authStatus == .authorized else {
                    completion(false)
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { micAllowed in
                    DispatchQueue.main.async { completion(micAllowed) }
                }
            }
        }
    }

    func startListening() throws {
        guard !isListening else { return }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [
            .mixWithOthers,
            .defaultToSpeaker,
            .allowBluetooth
        ])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.activeRequest?.append(buffer)
            self.evaluateEnergyTurn(buffer: buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()
        isListening = true
        isVietnamesePttActive = false
        beginRecognitionTask(forVietnamese: false)
    }

    func stopListening() {
        restartWorkItem?.cancel()
        restartWorkItem = nil
        isListening = false
        isVietnamesePttActive = false

        activeTask?.cancel()
        activeTask = nil
        activeRequest?.endAudio()
        activeRequest = nil

        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func startVietnamesePtt() {
        guard isListening else { return }
        latestViPttTranscript = ""
        isVietnamesePttActive = true
        beginRecognitionTask(forVietnamese: true)
    }

    func finishVietnamesePtt() -> String {
        let captured = latestViPttTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        latestViPttTranscript = ""
        isVietnamesePttActive = false
        if isListening {
            beginRecognitionTask(forVietnamese: false)
        }
        return captured
    }

    private func beginRecognitionTask(forVietnamese: Bool) {
        restartWorkItem?.cancel()
        activeTask?.cancel()
        activeTask = nil
        activeRequest?.endAudio()

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        let recognizer = forVietnamese ? (viRecognizer ?? enRecognizer) : enRecognizer
        if recognizer?.supportsOnDeviceRecognition == true {
            req.requiresOnDeviceRecognition = true
        }
        activeRequest = req

        activeTask = recognizer?.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self, self.isListening else { return }
            if forVietnamese != self.isVietnamesePttActive { return }

            if let res = result {
                let text = res.bestTranscription.formattedString
                if forVietnamese {
                    self.latestViPttTranscript = text
                    DispatchQueue.main.async { self.onVietnamesePttPartial?(text) }
                } else {
                    if res.isFinal {
                        DispatchQueue.main.async { self.onFinalSpeech?(text) }
                    } else {
                        DispatchQueue.main.async { self.onPartialSpeech?(text) }
                    }
                }
            }

            if (error != nil || result?.isFinal == true) && self.isListening && !self.isVietnamesePttActive {
                self.scheduleTaskRestart()
            }
        }
    }

    private func scheduleTaskRestart() {
        restartWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.isListening, !self.isVietnamesePttActive else { return }
            self.beginRecognitionTask(forVietnamese: false)
        }
        restartWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    private func evaluateEnergyTurn(buffer: AVAudioPCMBuffer) {
        guard !isVietnamesePttActive, let channelData = buffer.floatChannelData?[0] else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }

        var sum: Float = 0
        for idx in 0..<frameCount {
            let sample = channelData[idx]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameCount))
        let now = Date()

        if rms > 0.015 {
            lastVoiceTimestamp = now
            turnSilenceFired = false
        } else if !turnSilenceFired && now.timeIntervalSince(lastVoiceTimestamp) > 1.4 {
            turnSilenceFired = true
            DispatchQueue.main.async { [weak self] in
                self?.onSpeakerTurnPause?()
            }
        }
    }

    @objc private func handleAudioInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        if type == .ended && isListening {
            try? AVAudioSession.sharedInstance().setActive(true)
            if !audioEngine.isRunning {
                try? audioEngine.start()
            }
            beginRecognitionTask(forVietnamese: isVietnamesePttActive)
        }
    }
}
