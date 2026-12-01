import Foundation
import Speech
import AVFoundation
import Darwin

enum AudioInputMode: Int, CaseIterable {
    case speakerA2DP = 0       // Mic iPhone + Giữ Bluetooth A2DP Stereo (không treo Soundcore R50i NC)
    case bluetoothHfpMic = 1   // Mic tai nghe Soundcore R50i NC (khi đàm thoại HelloTalk)
    case broadcastInternal = 2 // Thu âm thanh nội bộ YouTube/HelloTalk qua ReplayKit (tai nghe kín)

    var title: String {
        switch self {
        case .speakerA2DP: return "Mic iPhone (A2DP)"
        case .bluetoothHfpMic: return "Mic Bluetooth"
        case .broadcastInternal: return "Nội Bộ Bluetooth"
        }
    }
}

/// Dual-language speech recognizer tailored for iPhone 14 Plus + Bluetooth (Soundcore R50i NC).
/// Fixes Bluetooth route switches (AVAudioSession.routeChangeNotification), prevents HFP call-audio
/// degradation when watching YouTube, and supports ReplayKit internal audio over localhost UDP.
final class SpeechManager: NSObject {
    static let shared = SpeechManager()

    private let enRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let viRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "vi-VN"))

    private let audioEngine = AVAudioEngine()
    private var activeRequest: SFSpeechAudioBufferRecognitionRequest?
    private var activeTask: SFSpeechRecognitionTask?
    private var restartWorkItem: DispatchWorkItem?

    private(set) var inputMode: AudioInputMode = .speakerA2DP
    private(set) var isListening = false
    private(set) var isPaused = false
    private(set) var isVietnamesePttActive = false
    private(set) var isBroadcastRunning = false

    private var lastVoiceTimestamp = Date()
    private var turnSilenceFired = false
    private var latestViPttTranscript = ""

    // Localhost UDP receiver for ReplayKit Broadcast internal audio (16kHz Mono Int16)
    private let udpPort: UInt16 = 49210
    private var udpSockFd: Int32 = -1
    private var udpThread: Thread?
    private let pcm16kFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)

    var onPartialSpeech: ((String) -> Void)?
    var onFinalSpeech: ((String) -> Void)?
    var onSpeakerTurnPause: (() -> Void)?
    var onVietnamesePttPartial: ((String) -> Void)?
    var onBroadcastStateChanged: ((Bool) -> Void)?
    var onRouteChanged: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleAudioInterruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleRouteChange(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        registerDarwinBroadcastObservers()
    }

    func setInputMode(_ mode: AudioInputMode) {
        let changed = (inputMode != mode)
        inputMode = mode
        if changed && isListening && !isVietnamesePttActive {
            stopListening()
            try? startListening()
        }
    }

    func currentOutputRouteDescription() -> String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.first?.portName ?? "Loa iPhone"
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
        isPaused = false
        isVietnamesePttActive = false

        try configureAudioSession(forVietnamesePtt: false)

        isListening = true
        if inputMode == .broadcastInternal {
            startUdpBroadcastReceiver()
        } else {
            try startAudioEngineCapture()
        }
        beginRecognitionTask(forVietnamese: false)
    }

    func stopListening() {
        restartWorkItem?.cancel()
        restartWorkItem = nil
        isListening = false
        isPaused = false
        isVietnamesePttActive = false

        activeTask?.cancel()
        activeTask = nil
        activeRequest?.endAudio()
        activeRequest = nil

        stopAudioEngineCapture()
        stopUdpBroadcastReceiver()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
    }

    func startVietnamesePtt() {
        guard isListening else { return }
        latestViPttTranscript = ""
        isVietnamesePttActive = true
        // When in broadcast internal mode, temporarily start hardware mic so user can speak Vietnamese
        if inputMode == .broadcastInternal {
            stopUdpBroadcastReceiver()
            try? configureAudioSession(forVietnamesePtt: true)
            try? startAudioEngineCapture()
        }
        beginRecognitionTask(forVietnamese: true)
    }

    func finishVietnamesePtt() -> String {
        let captured = latestViPttTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        latestViPttTranscript = ""
        isVietnamesePttActive = false
        if isListening {
            if inputMode == .broadcastInternal {
                stopAudioEngineCapture()
                try? configureAudioSession(forVietnamesePtt: false)
                startUdpBroadcastReceiver()
            }
            beginRecognitionTask(forVietnamese: false)
        }
        return captured
    }

    // MARK: - AVAudioSession Configuration (Bluetooth A2DP vs HFP Fix)

    private func configureAudioSession(forVietnamesePtt: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        let effectiveMode: AudioInputMode = forVietnamesePtt ? .speakerA2DP : inputMode

        switch effectiveMode {
        case .broadcastInternal:
            // Pure .playback with .mixWithOthers keeps Soundcore R50i NC in 100% HD A2DP Stereo!
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

        case .speakerA2DP:
            // CRITICAL FIX: Use .allowBluetoothA2DP (NOT .allowBluetooth HFP!) so connecting
            // Soundcore R50i NC never degrades audio or hijacks route into call mode!
            try session.setCategory(.playAndRecord, mode: .default, options: [
                .mixWithOthers,
                .defaultToSpeaker,
                .allowBluetoothA2DP
            ])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            if let builtInMic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
                try? session.setPreferredInput(builtInMic)
            }

        case .bluetoothHfpMic:
            // Explicit HFP Bluetooth Mic mode (for capturing directly through Soundcore R50i NC mic)
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [
                .mixWithOthers,
                .allowBluetooth
            ])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            if let btInput = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
                try? session.setPreferredInput(btInput)
            }
        }
    }

    private func startAudioEngineCapture() throws {
        stopAudioEngineCapture()
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0 && format.channelCount > 0 else {
            throw NSError(domain: "SpeechManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "Định dạng micro chưa sẵn sàng"])
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self = self, !self.isPaused else { return }
            self.activeRequest?.append(buffer)
            self.evaluateFloatEnergyTurn(buffer: buffer)
        }
        audioEngine.prepare()
        try audioEngine.start()
    }

    private func stopAudioEngineCapture() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
    }

    // MARK: - ReplayKit Broadcast UDP Receiver (16kHz Mono Int16)

    private func startUdpBroadcastReceiver() {
        stopUdpBroadcastReceiver()
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }

        var reuse: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = udpPort.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindOk = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindOk == 0 else {
            Darwin.close(fd)
            return
        }

        var tv = timeval(tv_sec: 0, tv_usec: 200_000)
        Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        udpSockFd = fd
        let thread = Thread { [weak self] in
            self?.udpReceiveLoop(fd: fd)
        }
        thread.name = "HT-Broadcast-UDP"
        udpThread = thread
        thread.start()
    }

    private func udpReceiveLoop(fd: Int32) {
        var rawBytes = [UInt8](repeating: 0, count: 4096)
        while isListening && inputMode == .broadcastInternal && !isVietnamesePttActive && udpSockFd == fd {
            let n = Darwin.recv(fd, &rawBytes, rawBytes.count, 0)
            if n > 1 && !isPaused {
                let sampleCount = n / 2
                guard let fmt = pcm16kFormat,
                      let pcmBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(sampleCount)),
                      let int16Ptr = pcmBuf.int16ChannelData?[0] else { continue }
                pcmBuf.frameLength = AVAudioFrameCount(sampleCount)

                var sumSq: Double = 0
                rawBytes.withUnsafeBytes { rawPtr in
                    let src = rawPtr.bindMemory(to: Int16.self)
                    for i in 0..<sampleCount {
                        let s = src[i]
                        int16Ptr[i] = s
                        let d = Double(s)
                        sumSq += d * d
                    }
                }
                activeRequest?.append(pcmBuf)
                evaluateRmsTurn(rms: sqrt(sumSq / Double(max(1, sampleCount))), threshold: 350.0)
            }
        }
    }

    private func stopUdpBroadcastReceiver() {
        let fd = udpSockFd
        udpSockFd = -1
        if fd >= 0 {
            Darwin.close(fd)
        }
        udpThread?.cancel()
        udpThread = nil
    }

    // MARK: - SFSpeechRecognizer Task Loop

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
                } else if !self.isPaused {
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

    private func evaluateFloatEnergyTurn(buffer: AVAudioPCMBuffer) {
        guard !isVietnamesePttActive, let channelData = buffer.floatChannelData?[0] else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }
        var sum: Float = 0
        for idx in 0..<frameCount {
            let s = channelData[idx]
            sum += s * s
        }
        evaluateRmsTurn(rms: Double(sqrt(sum / Float(frameCount))), threshold: 0.015)
    }

    private func evaluateRmsTurn(rms: Double, threshold: Double) {
        let now = Date()
        if rms > threshold {
            lastVoiceTimestamp = now
            turnSilenceFired = false
        } else if !turnSilenceFired && now.timeIntervalSince(lastVoiceTimestamp) > 1.4 {
            turnSilenceFired = true
            DispatchQueue.main.async { [weak self] in
                self?.onSpeakerTurnPause?()
            }
        }
    }

    // MARK: - Route Recovery & Interruption Handling (Prevents Bluetooth Stalls!)

    @objc private func handleRouteChange(_ notification: Notification) {
        let routeDesc = currentOutputRouteDescription()
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.onRouteChanged?(routeDesc)

            // Re-attach AVAudioEngine tap safely if hardware format changed when Soundcore R50i NC connected/disconnected
            if self.isListening && self.inputMode != .broadcastInternal {
                do {
                    try self.configureAudioSession(forVietnamesePtt: self.isVietnamesePttActive)
                    try self.startAudioEngineCapture()
                    self.beginRecognitionTask(forVietnamese: self.isVietnamesePttActive)
                } catch {
                    self.onError?("Lỗi chuyển thiết bị âm thanh: \(error.localizedDescription)")
                }
            }
        }
    }

    @objc private func handleAudioInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        if type == .ended && isListening {
            try? configureAudioSession(forVietnamesePtt: isVietnamesePttActive)
            if inputMode != .broadcastInternal || isVietnamesePttActive {
                try? startAudioEngineCapture()
            }
            beginRecognitionTask(forVietnamese: isVietnamesePttActive)
        }
    }

    // MARK: - Darwin Notifications for ReplayKit Broadcast State

    private func registerDarwinBroadcastObservers() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()

        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, obs, _, _, _ in
                guard let obs = obs else { return }
                let mgr = Unmanaged<SpeechManager>.fromOpaque(obs).takeUnretainedValue()
                DispatchQueue.main.async {
                    mgr.isBroadcastRunning = true
                    mgr.onBroadcastStateChanged?(true)
                }
            },
            "com.hellotalk.livecaption.broadcast.started" as CFString,
            nil,
            .deliverImmediately
        )

        CFNotificationCenterAddObserver(
            center,
            observer,
            { _, obs, _, _, _ in
                guard let obs = obs else { return }
                let mgr = Unmanaged<SpeechManager>.fromOpaque(obs).takeUnretainedValue()
                DispatchQueue.main.async {
                    mgr.isBroadcastRunning = false
                    mgr.onBroadcastStateChanged?(false)
                }
            },
            "com.hellotalk.livecaption.broadcast.stopped" as CFString,
            nil,
            .deliverImmediately
        )
    }
}
