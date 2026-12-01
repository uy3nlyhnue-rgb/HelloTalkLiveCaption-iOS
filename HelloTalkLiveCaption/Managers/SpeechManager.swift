import Foundation
import Speech
import AVFoundation

final class SpeechManager: NSObject {
    static let shared = SpeechManager()
    
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let audioEngine = AVAudioEngine()
    
    var onPartialSpeech: ((String) -> Void)?
    var onFinalSpeech: ((String) -> Void)?
    var onError: ((String) -> Void)?
    
    private(set) var isListening = false
    private var restartTimer: Timer?
    
    private override init() {
        super.init()
    }
    
    func requestPermissions(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { authStatus in
            DispatchQueue.main.async {
                switch authStatus {
                case .authorized:
                    AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
                        DispatchQueue.main.async {
                            completion(micGranted)
                        }
                    }
                default:
                    completion(false)
                }
            }
        }
    }
    
    func startListening() throws {
        guard !isListening else { return }
        
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [
            .mixWithOthers,
            .defaultToSpeaker,
            .allowBluetooth,
            .allowBluetoothA2DP
        ])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        
        recognitionTask?.cancel()
        recognitionTask = nil
        
        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else {
            throw NSError(domain: "SpeechManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "Không thể tạo recognition request"])
        }
        
        recognitionRequest.shouldReportPartialResults = true
        if #available(iOS 13.0, *), speechRecognizer?.supportsOnDeviceRecognition == true {
            recognitionRequest.requiresOnDeviceRecognition = true
        }
        
        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
        }
        
        audioEngine.prepare()
        try audioEngine.start()
        
        isListening = true
        
        recognitionTask = speechRecognizer?.recognitionTask(with: recognitionRequest) { [weak self] result, error in
            guard let self = self else { return }
            
            if let result = result {
                let transcription = result.bestTranscription.formattedString
                if result.isFinal {
                    self.onFinalSpeech?(transcription)
                } else {
                    self.onPartialSpeech?(transcription)
                }
            }
            
            if error != nil || (result?.isFinal ?? false) {
                self.handleTaskCompletion()
            }
        }
    }
    
    func stopListening() {
        guard isListening else { return }
        
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        
        recognitionRequest = nil
        recognitionTask = nil
        isListening = false
        restartTimer?.invalidate()
        restartTimer = nil
        
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    
    private func handleTaskCompletion() {
        guard isListening else { return }
        // Seamless restart loop when speech ends or times out
        restartTimer?.invalidate()
        restartTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            guard let self = self, self.isListening else { return }
            self.restartListening()
        }
    }
    
    private func restartListening() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        
        do {
            try startListening()
        } catch {
            onError?(error.localizedDescription)
        }
    }
}
