import Foundation
import Speech
import AVFoundation
import NaturalLanguage
import Darwin
import Network

enum AudioInputMode: Int, CaseIterable {
    case speakerA2DP = 0       // Mic iPhone + Giữ Bluetooth A2DP Stereo (không làm rè Soundcore R50i NC)
    case bluetoothHfpMic = 1   // Mic tai nghe Soundcore R50i NC (khi đàm thoại HelloTalk)
    case broadcastInternal = 2 // Thu âm thanh nội bộ HelloTalk qua ReplayKit (tai nghe kín)

    var title: String {
        switch self {
        case .speakerA2DP: return "Mic iPhone (A2DP)"
        case .bluetoothHfpMic: return "Mic Bluetooth"
        case .broadcastInternal: return "Nội Bộ Mọi App"
        }
    }
}

enum SourceLanguage: Int, CaseIterable {
    case english = 0
    case chinese = 1
    case japanese = 2
    case korean = 3
    case auto = 4
    case french = 5
    case german = 6
    case spanish = 7
    case thai = 8

    static let concreteLanguages: [SourceLanguage] = [
        .english, .chinese, .japanese, .korean, .french, .german, .spanish, .thai
    ]

    static let pickerOrder: [SourceLanguage] = [
        .auto, .english, .chinese, .japanese, .korean, .french, .german, .spanish, .thai
    ]

    static let defaultAutoPool: [SourceLanguage] = [
        .english, .chinese, .japanese, .korean
    ]

    var isAuto: Bool { self == .auto }

    /// In Auto mode, Vietnamese PTT ("Nói Việt") always translates to English per user preference.
    var pttTargetLanguage: SourceLanguage { isAuto ? .english : self }

    var speechLocaleId: String {
        switch self {
        case .auto, .english: return "en-US"
        case .chinese: return "zh-CN"
        case .japanese: return "ja-JP"
        case .korean: return "ko-KR"
        case .french: return "fr-FR"
        case .german: return "de-DE"
        case .spanish: return "es-ES"
        case .thai: return "th-TH"
        }
    }

    var translateCode: String {
        switch self {
        case .auto: return "auto"
        case .english: return "en"
        case .chinese: return "zh-CN"
        case .japanese: return "ja"
        case .korean: return "ko"
        case .french: return "fr"
        case .german: return "de"
        case .spanish: return "es"
        case .thai: return "th"
        }
    }

    var nlLanguage: NLLanguage? {
        switch self {
        case .auto: return nil
        case .english: return .english
        case .chinese: return .simplifiedChinese
        case .japanese: return .japanese
        case .korean: return .korean
        case .french: return .french
        case .german: return .german
        case .spanish: return .spanish
        case .thai: return .thai
        }
    }

    var shortBadge: String {
        switch self {
        case .auto: return "🌐 AUTO"
        case .english: return "🇺🇸 EN"
        case .chinese: return "🇨🇳 ZH"
        case .japanese: return "🇯🇵 JA"
        case .korean: return "🇰🇷 KO"
        case .french: return "🇫🇷 FR"
        case .german: return "🇩🇪 DE"
        case .spanish: return "🇪🇸 ES"
        case .thai: return "🇹🇭 TH"
        }
    }

    var pttButtonTitle: String {
        switch self {
        case .auto, .english: return "🎙 Việt→Anh"
        case .chinese: return "🎙 Việt→Trung"
        case .japanese: return "🎙 Việt→Nhật"
        case .korean: return "🎙 Việt→Hàn"
        case .french: return "🎙 Việt→Pháp"
        case .german: return "🎙 Việt→Đức"
        case .spanish: return "🎙 Việt→TBN"
        case .thai: return "🎙 Việt→Thái"
        }
    }

    var displayNameVi: String {
        switch self {
        case .auto: return "Tự nhận dạng (Auto)"
        case .english: return "Tiếng Anh"
        case .chinese: return "Tiếng Trung"
        case .japanese: return "Tiếng Nhật"
        case .korean: return "Tiếng Hàn"
        case .french: return "Tiếng Pháp"
        case .german: return "Tiếng Đức"
        case .spanish: return "Tiếng Tây Ban Nha"
        case .thai: return "Tiếng Thái"
        }
    }

    static func fromCode(_ raw: String) -> SourceLanguage? {
        let low = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !low.isEmpty else { return nil }
        if low.hasPrefix("en") || low == "english" { return .english }
        if low.hasPrefix("zh") || low.hasPrefix("cmn") || low == "chinese" || low == "mandarin" { return .chinese }
        if low.hasPrefix("ja") || low.hasPrefix("jp") || low == "japanese" { return .japanese }
        if low.hasPrefix("ko") || low == "korean" { return .korean }
        if low.hasPrefix("fr") || low == "french" { return .french }
        if low.hasPrefix("de") || low == "german" { return .german }
        if low.hasPrefix("es") || low == "spanish" { return .spanish }
        if low.hasPrefix("th") || low == "thai" { return .thai }
        return nil
    }
}

/// Dual-language speech recognizer engineered for iPhone 14 Plus + Bluetooth (Soundcore R50i NC).
/// - Dynamically converts ReplayKit 16kHz Int16 PCM into Float32 matching SFSpeechAudioBufferRecognitionRequest.nativeAudioFormat.
/// - Recovers cleanly on AVAudioSession.routeChangeNotification whenever Soundcore R50i NC connects/disconnects.
/// - Emits normalized audio signal levels (0.0..1.0) so users see real-time signal diagnostics.
final class SpeechManager: NSObject {
    static let shared = SpeechManager()

    private var sourceRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let viRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "vi-VN"))
    private let enPracticeRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    private var audioEngine = AVAudioEngine()
    private var isAudioTapInstalled = false
    private var activeRequest: SFSpeechAudioBufferRecognitionRequest?
    private var activeTask: SFSpeechRecognitionTask?
    private var taskGeneration: UInt64 = 0
    private var taskStartedTime = Date()
    private var lastSpeechCallbackTime = Date()
    private var lastActiveAudioEnergyTime = Date.distantPast
    private var restartWorkItem: DispatchWorkItem?
    private var watchdogTimer: DispatchSourceTimer?
    private let watchdogQueue = DispatchQueue(label: "ht.speech.watchdog")

    private(set) var inputMode: AudioInputMode = .speakerA2DP
    private(set) var sourceLanguage: SourceLanguage = .auto
    private(set) var detectedLanguage: SourceLanguage = .english
    private(set) var extraDetectedBadge: String?
    private(set) var autoDetectPool: [SourceLanguage] = SourceLanguage.defaultAutoPool
    private let autoDetector = AutoLanguageDetector()
    private var latestPrimaryCandidate: AutoLanguageDetector.RecognitionCandidate?
    private var probeTasks: [SFSpeechRecognitionTask] = []
    private var isProbeRunning = false
    private var lastProbeCycleDate = Date.distantPast
    private var probeCursor = 0
    private var probeBuffers: [AVAudioPCMBuffer] = []
    private var probeFrameCount: Int = 0
    private var probeFormat: AVAudioFormat?
    private var utteranceFloat16kSamples: [Float] = []
    var effectiveSourceLanguage: SourceLanguage { sourceLanguage.isAuto ? detectedLanguage : sourceLanguage }
    var currentAutoBadge: String {
        guard sourceLanguage.isAuto else { return sourceLanguage.shortBadge }
        return "🌐→\(extraDetectedBadge ?? detectedLanguage.shortBadge)"
    }
    private(set) var isListening = false
    private(set) var isPaused = false
    private var isSessionInterrupted = false
    private var suppressRouteReconfigureUntil: Date = .distantPast
    private var routeReconfigureWorkItem: DispatchWorkItem?
    private(set) var isVietnamesePttActive = false
    private var pttStandaloneCapture = false
    private(set) var isVietnamesePttExclusiveActive = false
    private var pttRestoreGeneration: UInt64 = 0
    var autoMuteRoomOnVietnamesePtt: Bool = UserDefaults.standard.object(forKey: "auto_mute_room_on_vi_ptt") as? Bool ?? true
    private(set) var isEnglishCheckActive = false
    private var enCheckStandaloneCapture = false
    private var latestEnCheckText = ""
    private var latestEnCheckSegments: [PronunciationEvaluator.SpokenWordSegment] = []
    private var enCheckAutoFinishWorkItem: DispatchWorkItem?
    private var enCheckMaxTimeoutWorkItem: DispatchWorkItem?
    private(set) var isBroadcastRunning = false
    private(set) var broadcastPacketsReceived: Int = 0

    private var lastVoiceTimestamp = Date()
    private var turnSilenceFired = false
    private var latestViPttTranscript = ""

    // Multi-transport ReplayKit Broadcast receivers (App Group Ring -> TCP :49211 -> UDP :49210)
    private let udpPort: UInt16 = 49210
    private let tcpPort: UInt16 = 49211
    private var udpSockFd: Int32 = -1
    private var udpThread: Thread?
    private var ringBridge: AudioRingBridge?
    private var ringThread: Thread?
    private var tcpListener: NWListener?
    private var tcpConnections: [NWConnection] = []
    private let tcpQueue = DispatchQueue(label: "ht.speech.tcp")
    private var tcpLeftoverByte: UInt8?
    private var tcpBindRetryCount = 0
    private var broadcastWatchdogTimer: DispatchSourceTimer?
    private var broadcastListeningStartTime: CFAbsoluteTime = 0
    private var lastBroadcastPacketTime: CFAbsoluteTime = 0
    private var lastBroadcastAudibleTime: CFAbsoluteTime = 0
    private var isBroadcastSilenceAlerted = false
    private var pttAutoFinishWorkItem: DispatchWorkItem?
    private var pttMaxTimeoutWorkItem: DispatchWorkItem?
    private let float16kFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)
    private var nativeConverter: AVAudioConverter?
    private var nativeTargetFormat: AVAudioFormat?
    private var preRollBuffers: [AVAudioPCMBuffer] = []
    private var preRollFrameCount: Int = 0
    private var preRollFormat: AVAudioFormat?

    // Silent keep-alive audio player so iOS never suspends the app/PiP when user switches to HelloTalk Voice Room
    private var silentKeepAlivePlayer: AVAudioPlayer?
    private let audioLock = NSLock()
    private var tcpBrowser: NWBrowser?
    private var udpBrowser: NWBrowser?

    var onPartialSpeech: ((String) -> Void)?
    var onFinalSpeech: ((String) -> Void)?
    var onBeforeTaskRenewal: (() -> Void)?
    var onSpeakerTurnPause: (() -> Void)?
    var onVietnamesePttPartial: ((String) -> Void)?
    var onVietnamesePttAutoFinish: (() -> Void)?
    var onVietnamesePttError: ((String) -> Void)?
    var onVietnamesePttRoomIsolationFallback: ((String) -> Void)?
    var isPiPActiveProvider: (() -> Bool)?
    var onEnglishCheckPartial: ((String, [PronunciationEvaluator.SpokenWordSegment]) -> Void)?
    var onEnglishCheckAutoFinish: ((String, [PronunciationEvaluator.SpokenWordSegment]) -> Void)?
    var onEnglishCheckError: ((String) -> Void)?
    var onBroadcastStateChanged: ((Bool) -> Void)?
    var onBroadcastDiagnostic: ((String) -> Void)?
    var onBroadcastSilenceChanged: ((Bool, String?) -> Void)?
    var onRouteChanged: ((String) -> Void)?
    var onSignalLevel: ((Float, Int) -> Void)? // (level 0..1, broadcastPacketCount)
    var onDetectedLanguageChanged: ((SourceLanguage) -> Void)?
    var onRecognitionConfidence: ((Double) -> Void)?
    var onSystemNotice: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleAudioInterruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleRouteChange(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleSecondaryAudioHint(_:)), name: AVAudioSession.silenceSecondaryAudioHintNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleEngineConfigurationChange(_:)), name: .AVAudioEngineConfigurationChange, object: nil)
        registerDarwinBroadcastObservers()
    }

    /// Dynamically discovers the actual Bundle Identifier of embedded BroadcastAudioExtension.appex
    /// so Sideloadly Free Apple ID bundle-ID rewriting never breaks RPSystemBroadcastPickerView!
    func discoverBroadcastExtensionBundleId() -> String? {
        guard let pluginsURL = Bundle.main.builtInPlugInsURL,
              let contents = try? FileManager.default.contentsOfDirectory(at: pluginsURL, includingPropertiesForKeys: nil) else {
            return nil
        }
        for url in contents where url.pathExtension == "appex" {
            if let bundle = Bundle(url: url), let bid = bundle.bundleIdentifier {
                return bid
            }
        }
        return nil
    }

    func requestLocalNetworkAuthorization() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.tcpBrowser?.cancel()
            self.udpBrowser?.cancel()

            let tcpParams = NWParameters.tcp
            tcpParams.includePeerToPeer = true
            let tBrowser = NWBrowser(for: .bonjour(type: "_htcaption._tcp", domain: nil), using: tcpParams)
            tBrowser.stateUpdateHandler = { [weak self] state in
                if case .waiting(let err) = state {
                    DispatchQueue.main.async {
                        self?.onBroadcastDiagnostic?("⚠ Quyền Mạng cục bộ đang tắt/chờ (\(err.localizedDescription)). Bật trong Cài đặt → HT LiveCaption!")
                    }
                }
            }
            tBrowser.start(queue: .main)
            self.tcpBrowser = tBrowser

            let udpParams = NWParameters.udp
            udpParams.includePeerToPeer = true
            let uBrowser = NWBrowser(for: .bonjour(type: "_htcaption._udp", domain: nil), using: udpParams)
            uBrowser.start(queue: .main)
            self.udpBrowser = uBrowser

            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self, weak tBrowser, weak uBrowser] in
                if self?.tcpBrowser === tBrowser {
                    tBrowser?.cancel()
                    self?.tcpBrowser = nil
                }
                if self?.udpBrowser === uBrowser {
                    uBrowser?.cancel()
                    self?.udpBrowser = nil
                }
            }
        }
    }

    func setInputMode(_ mode: AudioInputMode) {
        let changed = (inputMode != mode)
        inputMode = mode
        if changed && isListening && !isVietnamesePttActive {
            stopListening()
            try? startListening()
        }
    }

    func setSourceLanguage(_ lang: SourceLanguage) {
        let changed = (sourceLanguage != lang)
        sourceLanguage = lang
        extraDetectedBadge = nil
        if !lang.isAuto {
            detectedLanguage = lang
            autoDetector.forceLock(lang)
        }
        let targetLocale = effectiveSourceLanguage.speechLocaleId
        if changed || sourceRecognizer?.locale.identifier != targetLocale {
            sourceRecognizer = SFSpeechRecognizer(locale: Locale(identifier: targetLocale))
        }
        if changed && isListening && !isVietnamesePttActive {
            latestPrimaryCandidate = nil
            restartRecognitionStream(silent: true)
        }
    }

    func setAutoDetectPool(_ pool: [SourceLanguage]) {
        let filtered = pool.filter { !$0.isAuto }
        autoDetectPool = filtered.isEmpty ? SourceLanguage.defaultAutoPool : filtered
        autoDetector.updatePool(autoDetectPool)
        if sourceLanguage.isAuto && !autoDetectPool.contains(detectedLanguage),
           let first = autoDetectPool.first {
            detectedLanguage = first
            sourceRecognizer = SFSpeechRecognizer(locale: Locale(identifier: first.speechLocaleId))
            onDetectedLanguageChanged?(first)
            if isListening && !isVietnamesePttActive {
                restartRecognitionStream(silent: true)
            }
        }
    }

    func applyExternalDetectedLanguage(_ lang: SourceLanguage, confidence: Double, phraseWordCount: Int) {
        guard sourceLanguage.isAuto, !lang.isAuto else { return }
        extraDetectedBadge = nil
        if !autoDetectPool.contains(lang) {
            autoDetectPool.append(lang)
            autoDetector.updatePool(autoDetectPool)
        }
        if case .switchTo(let winner, _, _) = autoDetector.applyExternalDetection(
            detectedLanguage: lang,
            confidence: confidence,
            phraseWordCount: phraseWordCount
        ) {
            commitAutoLanguageSwitch(to: winner, promotedText: nil)
        }
    }

    func applyExternalDynamicBadge(_ badge: String) {
        guard sourceLanguage.isAuto, !badge.isEmpty else { return }
        extraDetectedBadge = badge
        onDetectedLanguageChanged?(detectedLanguage)
    }

    func consumeUtteranceWavForAutoID() -> Data? {
        guard sourceLanguage.isAuto, !isVietnamesePttActive else { return nil }
        audioLock.lock()
        let samples = utteranceFloat16kSamples
        utteranceFloat16kSamples.removeAll(keepingCapacity: true)
        audioLock.unlock()
        // Require >= 0.85s of audio (~13,600 samples at 16kHz) with meaningful vocal energy
        guard samples.count >= 13_600 else { return nil }
        return Self.encodeWav16kMono(from: samples)
    }

    static func encodeWav16kMono(from floatSamples: [Float]) -> Data {
        let clamped = floatSamples.count > 120_000 ? Array(floatSamples.suffix(120_000)) : floatSamples // max 7.5s
        let dataSize = UInt32(clamped.count * 2)
        var wav = Data(capacity: 44 + Int(dataSize))
        wav.append("RIFF".data(using: .ascii)!)
        var chunkSize = UInt32(36 + dataSize).littleEndian
        wav.append(Data(bytes: &chunkSize, count: 4))
        wav.append("WAVEfmt ".data(using: .ascii)!)
        var subchunk1: UInt32 = UInt32(16).littleEndian
        wav.append(Data(bytes: &subchunk1, count: 4))
        var audioFmt: UInt16 = UInt16(1).littleEndian
        wav.append(Data(bytes: &audioFmt, count: 2))
        var channels: UInt16 = UInt16(1).littleEndian
        wav.append(Data(bytes: &channels, count: 2))
        var rate: UInt32 = UInt32(16000).littleEndian
        wav.append(Data(bytes: &rate, count: 4))
        var byteRate: UInt32 = UInt32(32000).littleEndian
        wav.append(Data(bytes: &byteRate, count: 4))
        var blockAlign: UInt16 = UInt16(2).littleEndian
        wav.append(Data(bytes: &blockAlign, count: 2))
        var bitsPerSample: UInt16 = UInt16(16).littleEndian
        wav.append(Data(bytes: &bitsPerSample, count: 2))
        wav.append("data".data(using: .ascii)!)
        var subchunk2 = dataSize.littleEndian
        wav.append(Data(bytes: &subchunk2, count: 4))

        for s in clamped {
            let v = max(-1.0, min(1.0, s))
            var pcm = Int16(v * 32767.0).littleEndian
            wav.append(Data(bytes: &pcm, count: 2))
        }
        return wav
    }

    func restartRecognitionStream(silent: Bool = false) {
        guard isListening else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isListening, !self.isVietnamesePttActive else { return }
            self.beginRecognitionTask(forVietnamese: false)
            if !silent {
                self.onSystemNotice?("↻ Đã làm mới Mic (\(self.currentAutoBadge))")
            }
        }
    }

    static func isExternalHeadphonePortType(_ portType: AVAudioSession.Port) -> Bool {
        switch portType {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .usbAudio, .carAudio:
            return true
        default:
            return false
        }
    }

    static func resolvedPlayAndRecordOptions(
        hasHeadphones: Bool,
        allowBluetoothHfp: Bool,
        mixWithOthers: Bool
    ) -> AVAudioSession.CategoryOptions {
        var opts: AVAudioSession.CategoryOptions = [.allowBluetoothA2DP]
        if allowBluetoothHfp {
            opts.insert(.allowBluetooth)
        }
        if !hasHeadphones {
            opts.insert(.defaultToSpeaker)
        }
        if mixWithOthers {
            opts.insert(.mixWithOthers)
        }
        return opts
    }

    private var hasExternalHeadphoneConnected: Bool {
        let session = AVAudioSession.sharedInstance()
        if session.currentRoute.outputs.contains(where: { Self.isExternalHeadphonePortType($0.portType) }) {
            return true
        }
        if let inputs = session.availableInputs,
           inputs.contains(where: { Self.isExternalHeadphonePortType($0.portType) }) {
            return true
        }
        return false
    }

    private var isBluetoothHfpActiveInRoute: Bool {
        let session = AVAudioSession.sharedInstance()
        return session.currentRoute.outputs.contains(where: { $0.portType == .bluetoothHFP }) ||
            session.currentRoute.inputs.contains(where: { $0.portType == .bluetoothHFP })
    }

    func currentOutputRouteDescription() -> String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        return outputs.first?.portName ?? "Loa iPhone"
    }

    var hasSpeechAndMicPermission: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized &&
        AVAudioSession.sharedInstance().recordPermission == .granted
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
        broadcastPacketsReceived = 0

        try configureAudioSession(forVietnamesePtt: false)

        isListening = true
        beginRecognitionTask(forVietnamese: false)
        startWatchdogTimer()

        if inputMode == .broadcastInternal {
            requestLocalNetworkAuthorization()
            startSilentKeepAlive()
            startBroadcastReceivers()
        } else {
            stopSilentKeepAlive()
            try startAudioEngineCapture()
        }
    }

    func stopListening() {
        stopWatchdogTimer()
        restartWorkItem?.cancel()
        restartWorkItem = nil
        isListening = false
        isPaused = false
        isSessionInterrupted = false
        isVietnamesePttActive = false
        isVietnamesePttExclusiveActive = false
        pttRestoreGeneration &+= 1
        cancelPttAutoTimers()

        audioLock.lock()
        taskGeneration &+= 1
        broadcastPacketsReceived = 0
        activeTask?.cancel()
        activeTask = nil
        activeRequest?.endAudio()
        activeRequest = nil
        probeTasks.forEach { $0.cancel() }
        probeTasks.removeAll()
        isProbeRunning = false
        latestPrimaryCandidate = nil
        nativeConverter = nil
        nativeTargetFormat = nil
        preRollBuffers.removeAll()
        preRollFrameCount = 0
        preRollFormat = nil
        probeBuffers.removeAll()
        probeFrameCount = 0
        probeFormat = nil
        utteranceFloat16kSamples.removeAll()
        audioLock.unlock()

        stopAudioEngineCapture()
        stopBroadcastReceivers()
        stopSilentKeepAlive()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Generates an inaudible 1-second zero-amplitude WAV in memory and loops it with `.mixWithOthers`
    /// so iOS never suspends HT LiveCaption or its UDP Broadcast listener while HelloTalk is in foreground!
    private func startSilentKeepAlive() {
        guard silentKeepAlivePlayer?.isPlaying != true else { return }
        let sampleRate: UInt32 = 48000
        let numSamples: UInt32 = 48000
        let dataSize = numSamples * 2
        var wav = Data()
        wav.append("RIFF".data(using: .ascii)!)
        var chunkSize = UInt32(36 + dataSize).littleEndian
        wav.append(Data(bytes: &chunkSize, count: 4))
        wav.append("WAVEfmt ".data(using: .ascii)!)
        var subchunk1 = UInt32(16).littleEndian
        wav.append(Data(bytes: &subchunk1, count: 4))
        var audioFmt = UInt16(1).littleEndian
        wav.append(Data(bytes: &audioFmt, count: 2))
        var channels = UInt16(1).littleEndian
        wav.append(Data(bytes: &channels, count: 2))
        var rate = sampleRate.littleEndian
        wav.append(Data(bytes: &rate, count: 4))
        var byteRate = (sampleRate * 2).littleEndian
        wav.append(Data(bytes: &byteRate, count: 4))
        var blockAlign = UInt16(2).littleEndian
        wav.append(Data(bytes: &blockAlign, count: 2))
        var bitsPerSample = UInt16(16).littleEndian
        wav.append(Data(bytes: &bitsPerSample, count: 2))
        wav.append("data".data(using: .ascii)!)
        var subchunk2 = dataSize.littleEndian
        wav.append(Data(bytes: &subchunk2, count: 4))
        wav.append(Data(count: Int(dataSize)))

        if let player = try? AVAudioPlayer(data: wav) {
            player.numberOfLoops = -1
            player.volume = 0.0
            player.prepareToPlay()
            player.play()
            silentKeepAlivePlayer = player
        }
    }

    private func stopSilentKeepAlive() {
        silentKeepAlivePlayer?.stop()
        silentKeepAlivePlayer = nil
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
    }

    func startVietnamesePtt(autoFinishOnSilence: Bool = false) {
        cancelPttAutoTimers()
        clearPreRollBuffer()
        latestViPttTranscript = ""
        pttRestoreGeneration &+= 1
        isVietnamesePttActive = true
        isVietnamesePttExclusiveActive = false
        suppressRouteReconfigureUntil = Date().addingTimeInterval(0.85)
        pttStandaloneCapture = !isListening
        probeTasks.forEach { $0.cancel() }
        probeTasks.removeAll()
        isProbeRunning = false

        if pttStandaloneCapture {
            do {
                try configureAudioSession(forVietnamesePtt: true)
                try startAudioEngineCapture()
            } catch {
                isVietnamesePttActive = false
                pttStandaloneCapture = false
                DispatchQueue.main.async { [weak self] in
                    self?.onVietnamesePttError?("Không mở được Mic: \(error.localizedDescription)")
                }
                return
            }
        } else if inputMode == .broadcastInternal {
            stopBroadcastReceivers()
            stopSilentKeepAlive()
            do {
                try configureAudioSession(forVietnamesePtt: true)
                try startAudioEngineCapture()
            } catch {
                isVietnamesePttActive = false
                try? configureAudioSession(forVietnamesePtt: false)
                startSilentKeepAlive()
                startBroadcastReceivers()
                beginRecognitionTask(forVietnamese: false)
                DispatchQueue.main.async { [weak self] in
                    self?.onVietnamesePttError?("iOS chặn thu Mic khi đang ở nền (\(error.localizedDescription))")
                }
                return
            }
        } else {
            // Reconfigure audio session & restart tap cleanly so room audio/Bluetooth HFP never bleeds
            do {
                try configureAudioSession(forVietnamesePtt: true)
                if !audioEngine.isRunning || inputMode == .bluetoothHfpMic {
                    try startAudioEngineCapture()
                }
            } catch {
                isVietnamesePttActive = false
                DispatchQueue.main.async { [weak self] in
                    self?.onVietnamesePttError?("Không mở được Mic: \(error.localizedDescription)")
                }
                return
            }
        }
        beginRecognitionTask(forVietnamese: true)
        if autoFinishOnSilence {
            armVietnamesePttSilenceAutoFinish()
        }
    }

    func armVietnamesePttSilenceAutoFinish() {
        guard isVietnamesePttActive else { return }
        if pttMaxTimeoutWorkItem == nil {
            let maxItem = DispatchWorkItem { [weak self] in
                guard let self = self, self.isVietnamesePttActive else { return }
                self.onVietnamesePttAutoFinish?()
            }
            pttMaxTimeoutWorkItem = maxItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 12.0, execute: maxItem)
        }
        if !latestViPttTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            schedulePttSilenceAutoFinish()
        }
    }

    func finishVietnamesePtt() -> String {
        cancelPttAutoTimers()
        clearPreRollBuffer()
        let captured = latestViPttTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        latestViPttTranscript = ""
        let wasStandalone = pttStandaloneCapture
        let wasExclusive = isVietnamesePttExclusiveActive
        pttStandaloneCapture = false
        isVietnamesePttActive = false
        isVietnamesePttExclusiveActive = false
        pttRestoreGeneration &+= 1
        let restoreGen = pttRestoreGeneration
        suppressRouteReconfigureUntil = Date().addingTimeInterval(0.85)
        if wasStandalone && !isListening {
            audioLock.lock()
            taskGeneration &+= 1
            activeTask?.cancel()
            activeTask = nil
            activeRequest?.endAudio()
            activeRequest = nil
            audioLock.unlock()
            stopAudioEngineCapture()
            if wasExclusive || !(isPiPActiveProvider?() ?? false) {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        } else if isListening {
            if wasExclusive {
                // Stop mic tap and deactivate exclusive session first so HelloTalk receives .ended + .shouldResume
                audioLock.lock()
                taskGeneration &+= 1
                activeTask?.cancel()
                activeTask = nil
                activeRequest?.endAudio()
                activeRequest = nil
                audioLock.unlock()
                stopAudioEngineCapture()
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    guard let self = self,
                          self.pttRestoreGeneration == restoreGen,
                          !self.isVietnamesePttActive,
                          self.isListening else { return }
                    try? self.configureAudioSession(forVietnamesePtt: false)
                    if self.inputMode == .broadcastInternal {
                        self.startSilentKeepAlive()
                        self.startBroadcastReceivers()
                    } else if !self.audioEngine.isRunning {
                        try? self.startAudioEngineCapture()
                    }
                    self.beginRecognitionTask(forVietnamese: false)
                }
            } else {
                if inputMode == .broadcastInternal {
                    stopAudioEngineCapture()
                    try? configureAudioSession(forVietnamesePtt: false)
                    startSilentKeepAlive()
                    startBroadcastReceivers()
                } else {
                    try? configureAudioSession(forVietnamesePtt: false)
                }
                beginRecognitionTask(forVietnamese: false)
            }
        }
        return captured
    }

    private func cancelPttAutoTimers() {
        pttAutoFinishWorkItem?.cancel()
        pttAutoFinishWorkItem = nil
        pttMaxTimeoutWorkItem?.cancel()
        pttMaxTimeoutWorkItem = nil
    }

    private func schedulePttSilenceAutoFinish() {
        guard pttMaxTimeoutWorkItem != nil else { return }
        pttAutoFinishWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.isVietnamesePttActive else { return }
            self.onVietnamesePttAutoFinish?()
        }
        pttAutoFinishWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: item)
    }

    // MARK: - English Pronunciation Check Capture

    func startEnglishPronunciationCheck() {
        cancelEnCheckTimers()
        clearPreRollBuffer()
        latestEnCheckText = ""
        latestEnCheckSegments = []
        isEnglishCheckActive = true
        enCheckStandaloneCapture = !isListening
        probeTasks.forEach { $0.cancel() }
        probeTasks.removeAll()
        isProbeRunning = false

        if enCheckStandaloneCapture || inputMode == .broadcastInternal {
            if !enCheckStandaloneCapture && inputMode == .broadcastInternal {
                stopBroadcastReceivers()
            }
            do {
                try configureAudioSession(forVietnamesePtt: false, forEnglishCheck: true)
                try startAudioEngineCapture()
            } catch {
                isEnglishCheckActive = false
                let wasRoom = !enCheckStandaloneCapture
                enCheckStandaloneCapture = false
                if wasRoom && inputMode == .broadcastInternal {
                    try? configureAudioSession(forVietnamesePtt: false)
                    startBroadcastReceivers()
                    beginRecognitionTask(forVietnamese: false)
                }
                DispatchQueue.main.async { [weak self] in
                    self?.onEnglishCheckError?("Không mở được Mic: \(error.localizedDescription)")
                }
                return
            }
        } else {
            do {
                try configureAudioSession(forVietnamesePtt: false, forEnglishCheck: true)
                if !audioEngine.isRunning {
                    try startAudioEngineCapture()
                }
            } catch {
                isEnglishCheckActive = false
                DispatchQueue.main.async { [weak self] in
                    self?.onEnglishCheckError?("Không mở được Mic: \(error.localizedDescription)")
                }
                return
            }
        }

        beginEnglishPronunciationTask()
        let maxItem = DispatchWorkItem { [weak self] in
            guard let self = self, self.isEnglishCheckActive else { return }
            let res = self.finishEnglishPronunciationCheck()
            self.onEnglishCheckAutoFinish?(res.text, res.segments)
        }
        enCheckMaxTimeoutWorkItem = maxItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 12.0, execute: maxItem)
    }

    @discardableResult
    func finishEnglishPronunciationCheck() -> (text: String, segments: [PronunciationEvaluator.SpokenWordSegment]) {
        cancelEnCheckTimers()
        clearPreRollBuffer()
        let capturedText = latestEnCheckText.trimmingCharacters(in: .whitespacesAndNewlines)
        let capturedSegs = latestEnCheckSegments
        latestEnCheckText = ""
        latestEnCheckSegments = []
        let wasStandalone = enCheckStandaloneCapture
        enCheckStandaloneCapture = false
        isEnglishCheckActive = false

        if wasStandalone && !isListening {
            audioLock.lock()
            taskGeneration &+= 1
            activeTask?.cancel()
            activeTask = nil
            activeRequest?.endAudio()
            activeRequest = nil
            audioLock.unlock()
            stopAudioEngineCapture()
            if !(isPiPActiveProvider?() ?? false) {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        } else if isListening {
            if inputMode == .broadcastInternal {
                stopAudioEngineCapture()
                try? configureAudioSession(forVietnamesePtt: false)
                startBroadcastReceivers()
            } else {
                try? configureAudioSession(forVietnamesePtt: false)
            }
            beginRecognitionTask(forVietnamese: false)
        }
        return (capturedText, capturedSegs)
    }

    private func cancelEnCheckTimers() {
        enCheckAutoFinishWorkItem?.cancel()
        enCheckAutoFinishWorkItem = nil
        enCheckMaxTimeoutWorkItem?.cancel()
        enCheckMaxTimeoutWorkItem = nil
    }

    private func scheduleEnCheckSilenceAutoFinish() {
        guard enCheckMaxTimeoutWorkItem != nil else { return }
        enCheckAutoFinishWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.isEnglishCheckActive else { return }
            let res = self.finishEnglishPronunciationCheck()
            self.onEnglishCheckAutoFinish?(res.text, res.segments)
        }
        enCheckAutoFinishWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: item)
    }

    private func beginEnglishPronunciationTask() {
        restartWorkItem?.cancel()
        audioLock.lock()
        taskGeneration &+= 1
        let myGeneration = taskGeneration
        let oldTask = activeTask
        let oldReq = activeRequest
        activeTask = nil
        activeRequest = nil

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = false
        req.taskHint = .dictation
        activeRequest = req
        audioLock.unlock()

        oldReq?.endAudio()
        oldTask?.cancel()

        let newTask = enPracticeRecognizer?.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self, self.isEnglishCheckActive else { return }
            self.audioLock.lock()
            let isCurrentGen = (self.taskGeneration == myGeneration)
            self.audioLock.unlock()
            guard isCurrentGen else { return }

            if let res = result {
                let text = res.bestTranscription.formattedString
                let segs = res.bestTranscription.segments.map {
                    PronunciationEvaluator.SpokenWordSegment(
                        word: $0.substring,
                        confidence: Double($0.confidence),
                        alternatives: $0.alternativeSubstrings
                    )
                }
                self.latestEnCheckText = text
                self.latestEnCheckSegments = segs
                DispatchQueue.main.async {
                    self.onEnglishCheckPartial?(text, segs)
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.scheduleEnCheckSilenceAutoFinish()
                    }
                }
                if res.isFinal {
                    DispatchQueue.main.async {
                        guard self.isEnglishCheckActive else { return }
                        let finalRes = self.finishEnglishPronunciationCheck()
                        self.onEnglishCheckAutoFinish?(finalRes.text, finalRes.segments)
                    }
                }
            } else if error != nil && self.latestEnCheckText.isEmpty {
                DispatchQueue.main.async {
                    guard self.isEnglishCheckActive else { return }
                    _ = self.finishEnglishPronunciationCheck()
                    self.onEnglishCheckError?("Chưa nhận được giọng Tiếng Anh, hãy thử đọc lại rõ hơn.")
                }
            }
        }

        audioLock.lock()
        if taskGeneration == myGeneration {
            activeTask = newTask
        } else {
            newTask?.cancel()
        }
        audioLock.unlock()
    }

    // MARK: - AVAudioSession Configuration

    /// Configures audio routing so sample TTS plays clearly through the active headphones
    /// or the bottom loudspeaker (never the quiet earpiece receiver) when in Phone Mic mode.
    func prepareAudioSessionForSamplePlayback() {
        let session = AVAudioSession.sharedInstance()
        let hasActiveExternalOutput = session.currentRoute.outputs.contains {
            Self.isExternalHeadphonePortType($0.portType)
        }
        if !isListening {
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try? session.setPreferredSampleRate(48000)
            try? session.setActive(true, options: [])
            return
        }
        if inputMode == .speakerA2DP {
            let sharedOpts = Self.resolvedPlayAndRecordOptions(
                hasHeadphones: hasActiveExternalOutput,
                allowBluetoothHfp: false,
                mixWithOthers: true
            )
            try? session.setCategory(.playAndRecord, mode: .default, options: sharedOpts)
            try? session.setActive(true, options: [])
            try? session.overrideOutputAudioPort(hasActiveExternalOutput ? .none : .speaker)
        }
    }

    private func configureAudioSession(forVietnamesePtt: Bool, forEnglishCheck: Bool = false, forceActivate: Bool = true) throws {
        let session = AVAudioSession.sharedInstance()
        // Keep Bluetooth HFP when user explicitly selected Bluetooth Mic mode for English practice;
        // otherwise use built-in iPhone mic so A2DP/Broadcast audio stays clean.
        let effectiveMode: AudioInputMode
        if forEnglishCheck {
            effectiveMode = (inputMode == .bluetoothHfpMic) ? .bluetoothHfpMic : .speakerA2DP
        } else if forVietnamesePtt {
            effectiveMode = .speakerA2DP
        } else {
            effectiveMode = inputMode
        }
        let hasHeadphones = hasExternalHeadphoneConnected

        switch effectiveMode {
        case .broadcastInternal:
            // Pure .playback + .mixWithOthers keeps Soundcore R50i NC in full HD A2DP Stereo
            // and yields cleanly to Yeetalk VoIP without forcing speaker output.
            try applyAudioSessionIfNeeded(
                session: session,
                category: .playback,
                mode: .default,
                options: [.mixWithOthers],
                preferredPort: nil,
                forceActivate: forceActivate
            )

        case .speakerA2DP:
            let builtInMic = isBluetoothHfpActiveInRoute
                ? nil
                : session.availableInputs?.first(where: { $0.portType == .builtInMic })
            let wantsExclusive = forVietnamesePtt && isVietnamesePttActive && autoMuteRoomOnVietnamesePtt
            if wantsExclusive {
                do {
                    // Omit .mixWithOthers so iOS sends AVAudioSession.interruptionNotification (.began) to Voice Room
                    let exclusiveOpts = Self.resolvedPlayAndRecordOptions(
                        hasHeadphones: hasHeadphones,
                        allowBluetoothHfp: false,
                        mixWithOthers: false
                    )
                    try applyAudioSessionIfNeeded(
                        session: session,
                        category: .playAndRecord,
                        mode: .default,
                        options: exclusiveOpts,
                        preferredPort: builtInMic,
                        forceActivate: forceActivate
                    )
                    isVietnamesePttExclusiveActive = true
                    return
                } catch {
                    // Background exclusive takeover can be denied by iOS (cannotInterruptOthers); gracefully fall back to .mixWithOthers
                    isVietnamesePttExclusiveActive = false
                    DispatchQueue.main.async { [weak self] in
                        self?.onVietnamesePttRoomIsolationFallback?("⚠ iOS chặn ngắt mic phòng từ nền — đang thu song song")
                    }
                }
            }
            let sharedOpts = Self.resolvedPlayAndRecordOptions(
                hasHeadphones: hasHeadphones,
                allowBluetoothHfp: false,
                mixWithOthers: true
            )
            try applyAudioSessionIfNeeded(
                session: session,
                category: .playAndRecord,
                mode: .default,
                options: sharedOpts,
                preferredPort: builtInMic,
                forceActivate: forceActivate
            )

        case .bluetoothHfpMic:
            let btInput = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) ?? session.availableInputs?.first
            let hfpOpts = Self.resolvedPlayAndRecordOptions(
                hasHeadphones: true,
                allowBluetoothHfp: true,
                mixWithOthers: true
            )
            try? session.overrideOutputAudioPort(.none)
            try applyAudioSessionIfNeeded(
                session: session,
                category: .playAndRecord,
                mode: .default,
                options: hfpOpts,
                preferredPort: btInput,
                forceActivate: forceActivate
            )
        }
    }

    private func applyAudioSessionIfNeeded(
        session: AVAudioSession,
        category: AVAudioSession.Category,
        mode: AVAudioSession.Mode,
        options: AVAudioSession.CategoryOptions,
        preferredPort: AVAudioSessionPortDescription?,
        forceActivate: Bool = true
    ) throws {
        let needsCategoryUpdate = session.category != category ||
            session.mode != mode ||
            session.categoryOptions != options
        if needsCategoryUpdate {
            try session.setCategory(category, mode: mode, options: options)
        }
        if !options.contains(.allowBluetooth) && session.preferredSampleRate != 48000 {
            try? session.setPreferredSampleRate(48000)
        }
        if needsCategoryUpdate || forceActivate {
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        }
        if let port = preferredPort, session.currentRoute.inputs.first?.uid != port.uid {
            try? session.setPreferredInput(port)
        }
    }

    private func startAudioEngineCapture() throws {
        stopAudioEngineCapture()
        let session = AVAudioSession.sharedInstance()
        guard session.isInputAvailable else {
            throw NSError(domain: "SpeechManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "Micro chưa sẵn sàng"])
        }
        audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let hwFormat = inputNode.inputFormat(forBus: 0)
        let outFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0 && hwFormat.channelCount > 0 &&
              outFormat.sampleRate > 0 && outFormat.channelCount > 0 else {
            throw NSError(domain: "SpeechManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "Định dạng micro chưa sẵn sàng"])
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self = self, (!self.isPaused || self.isVietnamesePttActive || self.isEnglishCheckActive) else { return }
            self.appendWithPreRoll(buffer, recordPreRoll: !self.isVietnamesePttActive)
            self.evaluateFloatEnergyTurn(buffer: buffer)
        }
        isAudioTapInstalled = true
        audioEngine.prepare()
        try audioEngine.start()
    }

    private func stopAudioEngineCapture() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        if isAudioTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isAudioTapInstalled = false
        }
    }

    // MARK: - Multi-Transport ReplayKit Broadcast Receiver (App Group -> TCP -> UDP)

    private func startBroadcastReceivers() {
        stopBroadcastReceivers()

        if let bridge = AudioRingBridge.openIfAvailable(resetHeader: false) {
            ringBridge = bridge
            let thread = Thread { [weak self] in
                self?.ringPollLoop(bridge: bridge)
            }
            thread.name = "HT-Broadcast-Ring"
            ringThread = thread
            thread.start()
        }

        startTcpListener()
        startUdpBroadcastReceiver()
        startBroadcastSilenceWatchdog()
    }

    private func stopBroadcastReceivers() {
        stopBroadcastSilenceWatchdog()
        ringThread?.cancel()
        ringThread = nil
        ringBridge?.close()
        ringBridge = nil

        stopTcpListener()
        stopUdpBroadcastReceiver()
    }

    private func startBroadcastSilenceWatchdog() {
        stopBroadcastSilenceWatchdog()
        let now = CFAbsoluteTimeGetCurrent()
        broadcastListeningStartTime = now
        lastBroadcastPacketTime = 0
        lastBroadcastAudibleTime = 0
        isBroadcastSilenceAlerted = false

        let timer = DispatchSource.makeTimerSource(queue: tcpQueue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            guard self.isListening,
                  self.inputMode == .broadcastInternal,
                  self.isBroadcastRunning,
                  !self.isPaused,
                  !self.isVietnamesePttActive,
                  !self.isEnglishCheckActive else { return }

            let t = CFAbsoluteTimeGetCurrent()
            let baseline = max(self.broadcastListeningStartTime, self.lastBroadcastAudibleTime)
            if (t - baseline) >= 5.0 && !self.isBroadcastSilenceAlerted {
                self.isBroadcastSilenceAlerted = true
                let hasPackets = self.lastBroadcastPacketTime > self.broadcastListeningStartTime
                let msg = (hasPackets || self.isSessionInterrupted)
                    ? "🎙 Phòng Voice đang mở mic — tự nối lại dịch khi bạn tắt mic"
                    : "⚠ Không thấy âm thanh app (.audioApp) — Mở Loa ngoài & bấm ⏩ chuyển Mic iPhone"
                DispatchQueue.main.async { [weak self] in
                    self?.onBroadcastSilenceChanged?(true, msg)
                }
            }
        }
        timer.resume()
        broadcastWatchdogTimer = timer
    }

    private func stopBroadcastSilenceWatchdog() {
        broadcastWatchdogTimer?.cancel()
        broadcastWatchdogTimer = nil
        if isBroadcastSilenceAlerted {
            isBroadcastSilenceAlerted = false
            DispatchQueue.main.async { [weak self] in
                self?.onBroadcastSilenceChanged?(false, nil)
            }
        }
    }

    private func ringPollLoop(bridge: AudioRingBridge) {
        var samples = [Int16](repeating: 0, count: 4096)
        while isListening && inputMode == .broadcastInternal && !isVietnamesePttActive && !Thread.current.isCancelled {
            let count = bridge.readAvailableSamples(into: &samples)
            if count > 0 && !isPaused {
                samples.withUnsafeBufferPointer { ptr in
                    if let base = ptr.baseAddress {
                        feedBroadcastInt16Samples(base, sampleCount: count)
                    }
                }
            } else {
                Thread.sleep(forTimeInterval: 0.015)
            }
        }
    }

    private func startTcpListener() {
        stopTcpListener()
        tcpLeftoverByte = nil
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: tcpPort),
              let listener = try? NWListener(using: params, on: port) else { return }

        listener.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.tcpBindRetryCount = 0
            case .failed(let err):
                if self.isListening && self.inputMode == .broadcastInternal && self.tcpBindRetryCount < 3 {
                    self.tcpBindRetryCount += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                        guard let self = self, self.isListening, self.inputMode == .broadcastInternal else { return }
                        self.startTcpListener()
                    }
                } else {
                    DispatchQueue.main.async {
                        self.onBroadcastDiagnostic?("⚠ TCP: \(err.localizedDescription)")
                    }
                }
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] conn in
            guard let self = self else { return }
            self.audioLock.lock()
            self.tcpConnections.append(conn)
            self.audioLock.unlock()
            conn.start(queue: self.tcpQueue)
            self.receiveTcpChunk(from: conn)
        }
        listener.start(queue: tcpQueue)
        tcpListener = listener
    }

    private func receiveTcpChunk(from conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 2, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let data = data, !data.isEmpty, self.isListening, self.inputMode == .broadcastInternal, !self.isVietnamesePttActive, !self.isPaused {
                var combined = Data()
                if let leftover = self.tcpLeftoverByte {
                    combined.append(leftover)
                    self.tcpLeftoverByte = nil
                }
                combined.append(data)
                if combined.count % 2 == 1 {
                    self.tcpLeftoverByte = combined.removeLast()
                }
                let sampleCount = combined.count / 2
                if sampleCount > 0 {
                    combined.withUnsafeBytes { rawPtr in
                        let src = rawPtr.bindMemory(to: Int16.self)
                        if let base = src.baseAddress {
                            self.feedBroadcastInt16Samples(base, sampleCount: sampleCount)
                        }
                    }
                }
            }
            if !isComplete && error == nil && self.isListening {
                self.receiveTcpChunk(from: conn)
            } else {
                self.audioLock.lock()
                self.tcpConnections.removeAll { $0 === conn }
                self.audioLock.unlock()
                conn.cancel()
            }
        }
    }

    private func stopTcpListener() {
        tcpListener?.cancel()
        tcpListener = nil
        audioLock.lock()
        let conns = tcpConnections
        tcpConnections.removeAll()
        tcpLeftoverByte = nil
        audioLock.unlock()
        conns.forEach { $0.cancel() }
    }

    private func startUdpBroadcastReceiver() {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }

        var reuse: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = udpPort.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian

        let bindOk = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindOk == 0 else {
            let errCode = errno
            Darwin.close(fd)
            DispatchQueue.main.async { [weak self] in
                self?.onBroadcastDiagnostic?("⚠ Lỗi mở cổng UDP \(self?.udpPort ?? 49210) (errno=\(errCode))")
            }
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
                rawBytes.withUnsafeBytes { rawPtr in
                    let src = rawPtr.bindMemory(to: Int16.self)
                    if let base = src.baseAddress {
                        feedBroadcastInt16Samples(base, sampleCount: sampleCount)
                    }
                }
            }
        }
    }

    private func feedBroadcastInt16Samples(_ src: UnsafePointer<Int16>, sampleCount: Int) {
        guard sampleCount > 0,
              let srcFmt = float16kFormat,
              let floatBuf = AVAudioPCMBuffer(pcmFormat: srcFmt, frameCapacity: AVAudioFrameCount(sampleCount)),
              let floatPtr = floatBuf.floatChannelData?[0] else { return }
        floatBuf.frameLength = AVAudioFrameCount(sampleCount)

        var sumSq: Float = 0
        for i in 0..<sampleCount {
            let f = Float(src[i]) / 32768.0
            floatPtr[i] = f
            sumSq += f * f
        }

        audioLock.lock()
        broadcastPacketsReceived += 1
        let count = broadcastPacketsReceived
        audioLock.unlock()

        let rms = sqrt(sumSq / Float(max(1, sampleCount)))
        let now = CFAbsoluteTimeGetCurrent()
        lastBroadcastPacketTime = now
        if rms > 0.0005 {
            lastBroadcastAudibleTime = now
            let wasInterruptedOrAlerted = isBroadcastSilenceAlerted || isSessionInterrupted
            if isBroadcastSilenceAlerted {
                isBroadcastSilenceAlerted = false
            }
            if isSessionInterrupted && inputMode == .broadcastInternal && !isVietnamesePttActive {
                isSessionInterrupted = false
            }
            audioLock.lock()
            let needsTaskResume = (activeTask == nil)
            audioLock.unlock()
            if wasInterruptedOrAlerted || needsTaskResume {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.isListening, self.inputMode == .broadcastInternal else { return }
                    if wasInterruptedOrAlerted {
                        self.onBroadcastSilenceChanged?(false, nil)
                    }
                    if needsTaskResume && !self.isVietnamesePttActive {
                        self.beginRecognitionTask(forVietnamese: false)
                    }
                }
            }
        }
        appendAutoFloat16kSamples(from: floatBuf, rms: Double(rms))
        appendConvertedFloatBuffer(floatBuf)
        evaluateRmsTurn(rms: Double(rms), threshold: 0.012)
        emitSignal(rms: rms, packetCount: count)
    }

    /// Converts 16kHz Float32 buffer to `activeRequest.nativeAudioFormat` if SFSpeechRecognizer
    /// expects another sample rate (e.g. 44100/48000Hz on some iOS builds), otherwise appends directly.
    private func appendConvertedFloatBuffer(_ srcBuffer: AVAudioPCMBuffer) {
        audioLock.lock()
        let req = activeRequest
        audioLock.unlock()
        guard let req = req else { return }
        let targetFmt = req.nativeAudioFormat

        if targetFmt.sampleRate == srcBuffer.format.sampleRate &&
            targetFmt.commonFormat == .pcmFormatFloat32 &&
            targetFmt.channelCount == srcBuffer.format.channelCount {
            appendWithPreRoll(srcBuffer, recordPreRoll: !isVietnamesePttActive)
            return
        }

        audioLock.lock()
        if nativeTargetFormat != targetFmt || nativeConverter == nil {
            nativeTargetFormat = targetFmt
            nativeConverter = AVAudioConverter(from: srcBuffer.format, to: targetFmt)
        }
        let converter = nativeConverter
        audioLock.unlock()
        guard let converter = converter else {
            appendWithPreRoll(srcBuffer, recordPreRoll: !isVietnamesePttActive)
            return
        }

        let ratio = targetFmt.sampleRate / srcBuffer.format.sampleRate
        let outCapacity = AVAudioFrameCount(Double(srcBuffer.frameLength) * ratio + 16)
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: targetFmt, frameCapacity: outCapacity) else {
            appendWithPreRoll(srcBuffer, recordPreRoll: !isVietnamesePttActive)
            return
        }

        var consumed = false
        var convError: NSError?
        converter.convert(to: outBuf, error: &convError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return srcBuffer
        }

        if convError == nil && outBuf.frameLength > 0 {
            appendWithPreRoll(outBuf, recordPreRoll: !isVietnamesePttActive)
        } else {
            appendWithPreRoll(srcBuffer, recordPreRoll: !isVietnamesePttActive)
        }
    }

    private func clonePCMBuffer(_ src: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard src.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: src.format, frameCapacity: src.frameLength) else { return nil }
        copy.frameLength = src.frameLength
        let srcBufs = UnsafeMutableAudioBufferListPointer(src.mutableAudioBufferList)
        let dstBufs = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for i in 0..<min(srcBufs.count, dstBufs.count) {
            if let sData = srcBufs[i].mData, let dData = dstBufs[i].mData {
                let bytes = min(Int(srcBufs[i].mDataByteSize), Int(dstBufs[i].mDataByteSize))
                memcpy(dData, sData, bytes)
                dstBufs[i].mDataByteSize = UInt32(bytes)
            }
        }
        return copy
    }

    private func appendWithPreRoll(_ buffer: AVAudioPCMBuffer, recordPreRoll: Bool) {
        let cloned = recordPreRoll ? clonePCMBuffer(buffer) : nil
        let recordProbe = (recordPreRoll && sourceLanguage.isAuto && !isPaused)
        let probeClone = recordProbe ? clonePCMBuffer(buffer) : nil
        audioLock.lock()
        let req = activeRequest
        if let c = cloned {
            if preRollFormat != c.format {
                preRollBuffers.removeAll()
                preRollFrameCount = 0
                preRollFormat = c.format
            }
            preRollBuffers.append(c)
            preRollFrameCount += Int(c.frameLength)
            let maxFrames = max(4000, Int(c.format.sampleRate * 0.50))
            while preRollFrameCount > maxFrames, let first = preRollBuffers.first {
                preRollFrameCount -= Int(first.frameLength)
                preRollBuffers.removeFirst()
            }
        }
        if let pc = probeClone {
            if probeFormat != pc.format {
                probeBuffers.removeAll()
                probeFrameCount = 0
                probeFormat = pc.format
            }
            probeBuffers.append(pc)
            probeFrameCount += Int(pc.frameLength)
            let maxProbeFrames = max(16000, Int(pc.format.sampleRate * 2.4))
            while probeFrameCount > maxProbeFrames, let first = probeBuffers.first {
                probeFrameCount -= Int(first.frameLength)
                probeBuffers.removeFirst()
            }
        }
        audioLock.unlock()
        req?.append(buffer)
    }

    private func clearPreRollBuffer() {
        audioLock.lock()
        preRollBuffers.removeAll()
        preRollFrameCount = 0
        preRollFormat = nil
        probeBuffers.removeAll()
        probeFrameCount = 0
        probeFormat = nil
        utteranceFloat16kSamples.removeAll()
        audioLock.unlock()
    }

    private func appendAutoFloat16kSamples(from buffer: AVAudioPCMBuffer, rms: Double) {
        guard sourceLanguage.isAuto, !isVietnamesePttActive, !isPaused else { return }
        guard let ch = buffer.floatChannelData?[0] else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }
        // Keep audio once voice begins (skip dead silence to save WAV bandwidth)
        guard rms > 0.009 || !utteranceFloat16kSamples.isEmpty else { return }

        let sr = buffer.format.sampleRate
        var downsampled: [Float] = []
        if abs(sr - 16000.0) < 100.0 {
            downsampled = Array(UnsafeBufferPointer(start: ch, count: frameCount))
        } else if sr > 16000.0 {
            let step = max(1.0, sr / 16000.0)
            downsampled.reserveCapacity(Int(Double(frameCount) / step) + 1)
            var idx = 0.0
            while Int(idx) < frameCount {
                downsampled.append(ch[Int(idx)])
                idx += step
            }
        } else {
            downsampled = Array(UnsafeBufferPointer(start: ch, count: frameCount))
        }

        audioLock.lock()
        utteranceFloat16kSamples.append(contentsOf: downsampled)
        let maxSamples = 120_000 // 7.5s @ 16kHz
        if utteranceFloat16kSamples.count > maxSamples {
            utteranceFloat16kSamples.removeFirst(utteranceFloat16kSamples.count - maxSamples)
        }
        audioLock.unlock()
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

    private func beginRecognitionTask(forVietnamese: Bool, replayPreRoll: Bool = false) {
        restartWorkItem?.cancel()
        audioLock.lock()
        taskGeneration &+= 1
        let myGeneration = taskGeneration
        let oldTask = activeTask
        let oldReq = activeRequest
        activeTask = nil
        activeRequest = nil

        let now = Date()
        taskStartedTime = now
        lastSpeechCallbackTime = now

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = false
        req.taskHint = .dictation
        if #available(iOS 16.0, *) {
            req.addsPunctuation = true
        }
        if !forVietnamese {
            let vocabHints = VocabularyStore.shared.loadAll().prefix(40).map { $0.english }
            if !vocabHints.isEmpty {
                req.contextualStrings = Array(vocabHints)
            }
        }
        let preRollSnapshot = (replayPreRoll && !forVietnamese) ? preRollBuffers : []
        activeRequest = req
        audioLock.unlock()

        oldReq?.endAudio()
        oldTask?.cancel()

        // Feed ~0.5s buffered pre-roll so 28s task renewal never clips boundary words
        for buf in preRollSnapshot {
            req.append(buf)
        }

        let recognizer = forVietnamese ? (viRecognizer ?? sourceRecognizer) : sourceRecognizer
        let newTask = recognizer?.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self, (self.isListening || self.isVietnamesePttActive) else { return }
            self.audioLock.lock()
            let isCurrentGen = (self.taskGeneration == myGeneration)
            if isCurrentGen && result != nil {
                self.lastSpeechCallbackTime = Date()
            }
            self.audioLock.unlock()
            guard isCurrentGen else { return }
            if forVietnamese != self.isVietnamesePttActive { return }

            if let res = result {
                let text = res.bestTranscription.formattedString
                if forVietnamese {
                    self.latestViPttTranscript = text
                    DispatchQueue.main.async {
                        self.onVietnamesePttPartial?(text)
                        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.schedulePttSilenceAutoFinish()
                        }
                    }
                } else if !self.isPaused {
                    let avgConf = Self.averageConfidence(of: res.bestTranscription)
                    if avgConf > 0 {
                        DispatchQueue.main.async { self.onRecognitionConfidence?(avgConf) }
                    }
                    let activeLang = self.effectiveSourceLanguage
                    let candidate = AutoLanguageDetector.RecognitionCandidate(
                        language: activeLang,
                        text: text,
                        averageConfidence: avgConf,
                        isFinal: res.isFinal
                    )
                    self.audioLock.lock()
                    self.latestPrimaryCandidate = candidate
                    self.audioLock.unlock()

                    var switchedFromPrimaryText = false
                    if self.sourceLanguage.isAuto {
                        let decision = self.autoDetector.evaluate(candidates: [candidate])
                        if case .switchTo(let newLang, _, _) = decision {
                            switchedFromPrimaryText = true
                            DispatchQueue.main.async {
                                self.commitAutoLanguageSwitch(to: newLang, promotedText: text)
                            }
                        }
                    }

                    if !switchedFromPrimaryText {
                        if res.isFinal {
                            DispatchQueue.main.async { self.onFinalSpeech?(text) }
                        } else {
                            DispatchQueue.main.async { self.onPartialSpeech?(text) }
                        }
                    }
                }
            }

            if let err = error, forVietnamese && self.isVietnamesePttActive && self.latestViPttTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                DispatchQueue.main.async {
                    guard self.isVietnamesePttActive else { return }
                    _ = self.finishVietnamesePtt()
                    self.onVietnamesePttError?("Chưa nhận được giọng Tiếng Việt (\(err.localizedDescription)). Hãy nói gần mic hơn.")
                }
                return
            }

            if (error != nil || result?.isFinal == true) && self.isListening && !self.isVietnamesePttActive {
                let delay: TimeInterval = (result?.isFinal == true && error == nil) ? 0.12 : 0.45
                self.scheduleTaskRestart(expectedGeneration: myGeneration, delay: delay)
            }
        }

        audioLock.lock()
        if taskGeneration == myGeneration {
            activeTask = newTask
        } else {
            newTask?.cancel()
        }
        audioLock.unlock()
    }

    private func startWatchdogTimer() {
        stopWatchdogTimer()
        let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        timer.schedule(deadline: .now() + 1.2, repeating: 1.2)
        timer.setEventHandler { [weak self] in
            guard let self = self, self.isListening, !self.isPaused, !self.isVietnamesePttActive else { return }
            let now = Date()
            self.audioLock.lock()
            let age = now.timeIntervalSince(self.taskStartedTime)
            let audioIdle = now.timeIntervalSince(self.lastActiveAudioEnergyTime)
            let speechIdle = now.timeIntervalSince(self.lastSpeechCallbackTime)
            self.audioLock.unlock()

            // Keep background PiP & Broadcast alive only when not interrupted by an active foreground VoIP room.
            // Never call configureAudioSession / setActive here so we never clash with Yeetalk/HelloTalk Bluetooth handshakes.
            if self.inputMode == .broadcastInternal && !self.isSessionInterrupted && !self.isBroadcastRunning && self.silentKeepAlivePlayer?.isPlaying != true {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.isListening, self.inputMode == .broadcastInternal, !self.isSessionInterrupted, !self.isBroadcastRunning, !self.isVietnamesePttActive else { return }
                    self.startSilentKeepAlive()
                }
            }

            // Renew cleanly every 28s OR if audio has been active while SFSpeechRecognizer stalled >= 8s
            let periodicDue = age >= 28.0
            let silentStall = (audioIdle < 3.0 && speechIdle >= 8.0 && age >= 8.0)
            if self.sourceLanguage.isAuto && audioIdle < 1.2 && !periodicDue && !silentStall {
                self.maybeTriggerAutoLanguageProbe(now: now)
            }
            guard periodicDue || silentStall else { return }

            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.isListening, !self.isPaused, !self.isVietnamesePttActive else { return }
                self.onBeforeTaskRenewal?()
                self.audioLock.lock()
                self.nativeConverter = nil
                self.audioLock.unlock()
                self.beginRecognitionTask(forVietnamese: false, replayPreRoll: true)
            }
        }
        watchdogTimer = timer
        timer.resume()
    }

    private func stopWatchdogTimer() {
        watchdogTimer?.cancel()
        watchdogTimer = nil
    }

    private func scheduleTaskRestart(expectedGeneration: UInt64, delay: TimeInterval = 0.25) {
        restartWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.isListening, !self.isVietnamesePttActive else { return }
            self.audioLock.lock()
            let stillSame = (self.taskGeneration == expectedGeneration)
            self.audioLock.unlock()
            guard stillSame else { return }
            self.beginRecognitionTask(forVietnamese: false, replayPreRoll: true)
        }
        restartWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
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
        let rms = sqrt(sum / Float(frameCount))
        appendAutoFloat16kSamples(from: buffer, rms: Double(rms))
        evaluateRmsTurn(rms: Double(rms), threshold: 0.015)
        emitSignal(rms: rms, packetCount: 0)
    }

    private static func averageConfidence(of transcription: SFTranscription) -> Double {
        let vals = transcription.segments.map { Double($0.confidence) }.filter { $0 > 0 }
        guard !vals.isEmpty else { return 0.0 }
        return vals.reduce(0, +) / Double(vals.count)
    }

    private func maybeTriggerAutoLanguageProbe(now: Date) {
        audioLock.lock()
        let suspicious = AutoLanguageDetector.isSuspiciousPrimary(latestPrimaryCandidate)
        let minInterval: TimeInterval = suspicious ? 0.70 : 1.35
        guard !isProbeRunning,
              now.timeIntervalSince(lastProbeCycleDate) >= minInterval,
              let fmt = probeFormat,
              probeFrameCount >= Int(fmt.sampleRate * 0.75),
              !probeBuffers.isEmpty else {
            audioLock.unlock()
            return
        }
        let challengers = autoDetectPool.filter { $0 != detectedLanguage && !$0.isAuto }
        guard !challengers.isEmpty else {
            audioLock.unlock()
            return
        }
        var batch: [SourceLanguage] = []
        let pickCount = min(2, challengers.count)
        for offset in 0..<pickCount {
            batch.append(challengers[(probeCursor + offset) % challengers.count])
        }
        probeCursor = (probeCursor + pickCount) % challengers.count
        let snapshotBuffers = probeBuffers
        let primarySnapshot = latestPrimaryCandidate
        isProbeRunning = true
        lastProbeCycleDate = now
        audioLock.unlock()

        DispatchQueue.main.async { [weak self] in
            self?.runParallelProbes(languages: batch, buffers: snapshotBuffers, primaryCandidate: primarySnapshot)
        }
    }

    private func runParallelProbes(
        languages: [SourceLanguage],
        buffers: [AVAudioPCMBuffer],
        primaryCandidate: AutoLanguageDetector.RecognitionCandidate?
    ) {
        guard isListening, sourceLanguage.isAuto, !isPaused, !isVietnamesePttActive, !languages.isEmpty else {
            audioLock.lock()
            isProbeRunning = false
            audioLock.unlock()
            return
        }

        let group = DispatchGroup()
        let collectLock = NSLock()
        var collected: [AutoLanguageDetector.RecognitionCandidate] = []
        var spawnedTasks: [SFSpeechRecognitionTask] = []

        for lang in languages {
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: lang.speechLocaleId)),
                  recognizer.isAvailable else { continue }

            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = false
            req.requiresOnDeviceRecognition = false
            req.taskHint = .dictation
            for buf in buffers {
                req.append(buf)
            }
            req.endAudio()

            group.enter()
            var done = false
            var taskRef: SFSpeechRecognitionTask?
            let finishOne: (AutoLanguageDetector.RecognitionCandidate?) -> Void = { cand in
                collectLock.lock()
                if done {
                    collectLock.unlock()
                    return
                }
                done = true
                if let c = cand { collected.append(c) }
                collectLock.unlock()
                group.leave()
            }

            taskRef = recognizer.recognitionTask(with: req) { result, error in
                if let res = result, res.isFinal {
                    let text = res.bestTranscription.formattedString
                    let avg = Self.averageConfidence(of: res.bestTranscription)
                    finishOne(AutoLanguageDetector.RecognitionCandidate(language: lang, text: text, averageConfidence: avg, isFinal: true))
                } else if error != nil {
                    finishOne(nil)
                }
            }
            if let t = taskRef {
                spawnedTasks.append(t)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                taskRef?.cancel()
                finishOne(nil)
            }
        }

        audioLock.lock()
        probeTasks = spawnedTasks
        audioLock.unlock()

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.audioLock.lock()
            self.isProbeRunning = false
            self.probeTasks.removeAll()
            self.audioLock.unlock()

            guard self.isListening, self.sourceLanguage.isAuto, !self.isVietnamesePttActive, !collected.isEmpty else {
                return
            }
            var pool = collected
            if let prim = primaryCandidate { pool.append(prim) }
            if case .switchTo(let winner, _, let promotedText) = self.autoDetector.evaluate(candidates: pool),
               winner != self.detectedLanguage {
                self.commitAutoLanguageSwitch(to: winner, promotedText: promotedText)
            }
        }
    }

    private func commitAutoLanguageSwitch(to winner: SourceLanguage, promotedText: String?) {
        guard sourceLanguage.isAuto, !winner.isAuto else { return }
        guard detectedLanguage != winner || extraDetectedBadge != nil else { return }
        extraDetectedBadge = nil
        detectedLanguage = winner
        autoDetector.forceLock(winner)
        sourceRecognizer = SFSpeechRecognizer(locale: Locale(identifier: winner.speechLocaleId))
        onDetectedLanguageChanged?(winner)
        if let text = promotedText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            onPartialSpeech?(text)
        }
        if isListening && !isVietnamesePttActive {
            beginRecognitionTask(forVietnamese: false, replayPreRoll: true)
        }
    }

    private func emitSignal(rms: Float, packetCount: Int) {
        let normalized = min(1.0, max(0.0, rms * 10.0))
        DispatchQueue.main.async { [weak self] in
            self?.onSignalLevel?(normalized, packetCount)
        }
    }

    private func evaluateRmsTurn(rms: Double, threshold: Double) {
        let now = Date()
        if rms > threshold {
            lastVoiceTimestamp = now
            audioLock.lock()
            lastActiveAudioEnergyTime = now
            audioLock.unlock()
            turnSilenceFired = false
        } else if !turnSilenceFired && now.timeIntervalSince(lastVoiceTimestamp) > 1.4 {
            turnSilenceFired = true
            DispatchQueue.main.async { [weak self] in
                self?.onSpeakerTurnPause?()
            }
        }
    }

    // MARK: - Route Recovery & Interruption Handling

    @objc private func handleRouteChange(_ notification: Notification) {
        let routeDesc = currentOutputRouteDescription()
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.onRouteChanged?(routeDesc)
            guard self.isListening else { return }
            if Date() < self.suppressRouteReconfigureUntil { return }

            if self.inputMode == .broadcastInternal && !self.isVietnamesePttActive {
                // Passive VoIP coexistence: avoid grabbing AVAudioSession during HelloTalk Bluetooth handshakes
                return
            }
            // Debounce rapid consecutive route changes (lock/unlock, app switch, BT handshake)
            self.routeReconfigureWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self = self, self.isListening else { return }
                if Date() < self.suppressRouteReconfigureUntil { return }
                self.reconfigureMicCaptureWithRetry(allowRetry: true)
            }
            self.routeReconfigureWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }
    }

    private func reconfigureMicCaptureWithRetry(allowRetry: Bool) {
        guard isListening else { return }
        do {
            try configureAudioSession(forVietnamesePtt: isVietnamesePttActive)
            try startAudioEngineCapture()
            beginRecognitionTask(forVietnamese: isVietnamesePttActive)
        } catch {
            if allowRetry {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.reconfigureMicCaptureWithRetry(allowRetry: false)
                }
            } else {
                onError?("Lỗi chuyển thiết bị âm thanh: \(error.localizedDescription)")
            }
        }
    }

    @objc private func handleEngineConfigurationChange(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isListening else { return }
            if let sender = notification.object as? AVAudioEngine, sender !== self.audioEngine { return }
            if Date() < self.suppressRouteReconfigureUntil { return }
            guard self.inputMode != .broadcastInternal || self.isVietnamesePttActive else { return }
            self.reconfigureMicCaptureWithRetry(allowRetry: true)
        }
    }

    @objc private func handleAudioInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else { return }
        let optRaw = (info[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
        let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume)

        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.isListening else { return }
            if type == .began {
                self.isSessionInterrupted = true
                if self.inputMode == .broadcastInternal && !self.isVietnamesePttActive {
                    // Yield playback gently without deactivating AVAudioSession, so iOS keeps PiP alive and earbuds stay connected
                    self.stopSilentKeepAlive()
                    self.isBroadcastSilenceAlerted = true
                    self.onBroadcastSilenceChanged?(true, "🎙 Đang mở mic phòng — tạm nhường mic & tự nối lại khi tắt mic")
                } else {
                    self.stopAudioEngineCapture()
                    self.onError?("Phòng Voice đang dùng Mic VoIP nên app tạm nhường âm thanh (tránh mất tiếng phòng). Hãy dùng 'Nội Bộ Mọi App' hoặc nghe không bật Mic!")
                }
            } else if type == .ended {
                self.isSessionInterrupted = false
                guard shouldResume || (self.inputMode == .broadcastInternal && !self.isVietnamesePttActive) else { return }
                if self.inputMode == .broadcastInternal && !self.isVietnamesePttActive {
                    // Delay lightly and avoid calling setCategory/setActive over Yeetalk while Bluetooth switches HFP -> A2DP
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                        guard let self = self, self.isListening, self.inputMode == .broadcastInternal, !self.isSessionInterrupted, !self.isVietnamesePttActive else { return }
                        self.startSilentKeepAlive()
                        if self.isBroadcastSilenceAlerted {
                            self.isBroadcastSilenceAlerted = false
                            self.onBroadcastSilenceChanged?(false, nil)
                        }
                        self.audioLock.lock()
                        let needsTask = (self.activeTask == nil)
                        self.audioLock.unlock()
                        if needsTask {
                            self.beginRecognitionTask(forVietnamese: false)
                        }
                    }
                } else {
                    try? self.configureAudioSession(forVietnamesePtt: self.isVietnamesePttActive)
                    try? self.startAudioEngineCapture()
                    self.beginRecognitionTask(forVietnamese: self.isVietnamesePttActive)
                }
            }
        }
    }

    @objc private func handleSecondaryAudioHint(_ notification: Notification) {
        guard isListening, inputMode == .broadcastInternal, !isVietnamesePttActive else { return }
        guard let info = notification.userInfo,
              let raw = info[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt,
              let hint = AVAudioSession.SilenceSecondaryAudioHintType(rawValue: raw) else { return }
        if hint == .begin {
            isSessionInterrupted = true
            stopSilentKeepAlive()
            isBroadcastSilenceAlerted = true
            onBroadcastSilenceChanged?(true, "🎙 Đang mở mic phòng — tạm nhường mic & tự nối lại khi tắt mic")
        } else if hint == .end {
            isSessionInterrupted = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self, self.isListening, self.inputMode == .broadcastInternal, !self.isSessionInterrupted, !self.isVietnamesePttActive else { return }
                self.startSilentKeepAlive()
                if self.isBroadcastSilenceAlerted {
                    self.isBroadcastSilenceAlerted = false
                    self.onBroadcastSilenceChanged?(false, nil)
                }
                self.audioLock.lock()
                let needsTask = (self.activeTask == nil)
                self.audioLock.unlock()
                if needsTask {
                    self.beginRecognitionTask(forVietnamese: false)
                }
            }
        }
    }

    // MARK: - Darwin Notifications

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
                    mgr.broadcastListeningStartTime = CFAbsoluteTimeGetCurrent()
                    mgr.isBroadcastSilenceAlerted = false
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

        let diagEventNames = [
            "com.hellotalk.livecaption.broadcast.ipc.appgroup",
            "com.hellotalk.livecaption.broadcast.ipc.tcp",
            "com.hellotalk.livecaption.broadcast.udp.ok",
            "com.hellotalk.livecaption.broadcast.udp.eperm",
            "com.hellotalk.livecaption.broadcast.noaudioapp",
            "com.hellotalk.livecaption.broadcast.audioapp.seen",
            "com.hellotalk.livecaption.broadcast.formaterr",
            "com.hellotalk.livecaption.broadcast.audio.active",
            "com.hellotalk.livecaption.broadcast.audio.silent",
            "com.hellotalk.livecaption.broadcast.mic.seen",
            "com.hellotalk.livecaption.broadcast.mic.formaterr",
            "com.hellotalk.livecaption.broadcast.mic.ipc.appgroup",
            "com.hellotalk.livecaption.broadcast.mic.ipc.tcp",
            "com.hellotalk.livecaption.broadcast.mic.udp.ok",
            "com.hellotalk.livecaption.broadcast.mic.udp.eperm"
        ]
        for notifName in diagEventNames {
            CFNotificationCenterAddObserver(
                center,
                observer,
                { _, obs, name, _, _ in
                    guard let obs = obs, let cfName = name?.rawValue as String? else { return }
                    let mgr = Unmanaged<SpeechManager>.fromOpaque(obs).takeUnretainedValue()
                    if cfName.contains(".broadcast.mic.") {
                        let micMsg: String
                        if cfName.hasSuffix("mic.udp.eperm") {
                            micMsg = "⚠ Mic RK: bị chặn Mạng cục bộ (EPERM)"
                        } else if cfName.hasSuffix("mic.formaterr") {
                            micMsg = "⚠ Mic RK: lỗi giải mã định dạng .audioMic"
                        } else if cfName.hasSuffix("mic.ipc.appgroup") {
                            micMsg = "Mic RK: AppGroup OK — bật nút Micro trong Start Broadcast"
                        } else if cfName.hasSuffix("mic.ipc.tcp") {
                            micMsg = "Mic RK: TCP OK — bật nút Micro trong Start Broadcast"
                        } else if cfName.hasSuffix("mic.udp.ok") {
                            micMsg = "Mic RK: đang nhận qua UDP"
                        } else {
                            micMsg = "✓ Mic RK: iOS đã gửi luồng .audioMic"
                        }
                        DispatchQueue.main.async {
                            SelfSpeechMonitor.shared.reportExternalStatus(micMsg)
                        }
                        return
                    }
                    let mapped: String
                    if cfName.hasSuffix("udp.eperm") {
                        mapped = "⚠ Bị chặn Mạng cục bộ (EPERM) trên Sideloadly! Thử bật Mạng cục bộ trong Cài đặt hoặc cài qua AltStore/SideStore."
                    } else if cfName.hasSuffix("noaudioapp") {
                        mapped = "⚠ Extension TCP OK nhưng iOS KHÔNG gửi âm app (.audioApp) khi đang nối tai nghe/VoIP! Hãy test phát Safari/YouTube hoặc dùng Loa ngoài."
                    } else if cfName.hasSuffix("formaterr") {
                        mapped = "⚠ Định dạng âm thanh ReplayKit chưa giải mã được PCM."
                    } else if cfName.hasSuffix("audioapp.seen") {
                        mapped = "📡 iOS đã gửi luồng âm thanh (.audioApp) vào Extension..."
                    } else if cfName.hasSuffix("ipc.appgroup") {
                        mapped = "✓ App Group đã kết nối (không cần Mạng cục bộ)! Đang chờ âm thanh..."
                    } else if cfName.hasSuffix("ipc.tcp") {
                        mapped = "✓ Extension đã nối TCP cục bộ! Đang chờ âm thanh..."
                    } else if cfName.hasSuffix("audio.active") {
                        mapped = "✓ Đã thu âm thanh nội bộ từ ứng dụng đang phát!"
                    } else if cfName.hasSuffix("audio.silent") {
                        mapped = "⚠ Phòng Voice bật Mic VoIP nên iOS khóa thu nội bộ! Hãy Tắt Mic phòng (chỉ nghe) hoặc mở Loa ngoài + Mic iPhone."
                    } else {
                        mapped = "📡 Extension đã kết nối UDP OK! Đang chờ âm thanh..."
                    }
                    DispatchQueue.main.async {
                        mgr.onBroadcastDiagnostic?(mapped)
                    }
                },
                notifName as CFString,
                nil,
                .deliverImmediately
            )
        }
    }
}

// MARK: - Live Self Pronunciation Monitor (user's own mic via ReplayKit .audioMic)

/// Listens to the user's own microphone stream forwarded by the Broadcast extension
/// (App Group ring `ht_mic_ring.bin`, or UDP 127.0.0.1:49212 on free sideload builds),
/// runs a separate en-US recognizer per utterance and reports word confidences.
/// Never touches AVAudioSession, so the voice room app keeps full mic control.
final class SelfSpeechMonitor {
    static let shared = SelfSpeechMonitor()
    static let udpPort: UInt16 = 49212
    static let tcpPort: UInt16 = 49213
    static let enabledKey = "self_pronunciation_check_enabled"

    /// Words with confidence below this (and > 0) are flagged as unclear.
    static let unclearThreshold: Double = 0.5
    static let voiceRmsThreshold: Float = 0.004
    private static let maxPreRollBuffers = 35

    var onPartial: ((String) -> Void)?
    var onFinal: ((String, [PronunciationEvaluator.SpokenWordSegment]) -> Void)?
    var onStatusChanged: ((String) -> Void)?

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? false
    }

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private let lock = NSLock()
    private let tcpQueue = DispatchQueue(label: "ht.selfmic.tcp")
    private var running = false
    private var ring: AudioRingBridge?
    private var udpFd: Int32 = -1
    private var tcpListener: NWListener?
    private var tcpConnections: [NWConnection] = []
    private var tcpLeftoverByte: UInt8?
    private var thread: Thread?
    private var timer: DispatchSourceTimer?
    private var packetCount = 0
    private var lastStatusPushTime: CFAbsoluteTime = 0
    private var maxRmsInWindow: Float = 0
    private var lastDiagTag = "WAIT"
    private var activeTransport = ""
    private var nextTaskAllowedTime: CFAbsoluteTime = 0
    private var consecutiveErrors = 0
    private var isStartingTask = false
    private var agcGain: Float = 1.0

    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation: UInt64 = 0
    private var taskStart: CFAbsoluteTime = 0
    private var lastVoiceTime: CFAbsoluteTime = 0
    private var finishingSince: CFAbsoluteTime = 0
    private var latestText = ""
    private var latestSegments: [PronunciationEvaluator.SpokenWordSegment] = []
    private var preRoll: [AVAudioPCMBuffer] = []

    private init() {}

    func reportExternalStatus(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatusChanged?(text)
        }
    }

    func start() {
        lock.lock()
        guard !running, Self.isEnabled else { lock.unlock(); return }
        running = true
        packetCount = 0
        activeTransport = ""
        lastStatusPushTime = 0
        maxRmsInWindow = 0
        lastDiagTag = "WAIT"
        nextTaskAllowedTime = 0
        consecutiveErrors = 0
        isStartingTask = false
        agcGain = 1.0
        lock.unlock()

        if let bridge = AudioRingBridge.openIfAvailable(resetHeader: false, named: AudioRingBridge.micFileName) {
            ring = bridge
        }
        startTcpListener()
        openUdp()
        reportExternalStatus("Mic RK: đang chờ tín hiệu (bật Micro trong ReplayKit)...")
        let t = Thread { [weak self] in self?.readLoop() }
        t.name = "HT-SelfMic"
        t.qualityOfService = .userInitiated
        thread = t
        t.start()

        let tm = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        tm.schedule(deadline: .now() + 0.25, repeating: 0.25)
        tm.setEventHandler { [weak self] in self?.tick() }
        tm.resume()
        timer = tm
    }

    func stop() {
        lock.lock()
        guard running else { lock.unlock(); return }
        running = false
        let oldTask = task
        let oldReq = request
        task = nil
        request = nil
        generation &+= 1
        preRoll.removeAll()
        let conns = tcpConnections
        tcpConnections.removeAll()
        tcpLeftoverByte = nil
        lock.unlock()
        oldReq?.endAudio()
        oldTask?.cancel()
        timer?.cancel()
        timer = nil
        thread?.cancel()
        thread = nil
        ring?.close()
        ring = nil
        tcpListener?.cancel()
        tcpListener = nil
        conns.forEach { $0.cancel() }
        if udpFd >= 0 {
            Darwin.close(udpFd)
            udpFd = -1
        }
        reportExternalStatus("")
    }

    private func startTcpListener() {
        tcpListener?.cancel()
        tcpListener = nil
        tcpLeftoverByte = nil
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: Self.tcpPort),
              let listener = try? NWListener(using: params, on: port) else { return }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            if case .failed = state {
                self.lock.lock()
                let alive = self.running
                self.lock.unlock()
                if alive {
                    self.tcpQueue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        guard let self = self else { return }
                        self.lock.lock()
                        let stillAlive = self.running
                        self.lock.unlock()
                        if stillAlive { self.startTcpListener() }
                    }
                }
            }
        }
        listener.newConnectionHandler = { [weak self] conn in
            guard let self = self else { return }
            self.lock.lock()
            self.tcpConnections.append(conn)
            self.lock.unlock()
            conn.start(queue: self.tcpQueue)
            self.receiveTcpChunk(from: conn)
        }
        listener.start(queue: tcpQueue)
        tcpListener = listener
    }

    private func receiveTcpChunk(from conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 2, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            self.lock.lock()
            let alive = self.running
            self.lock.unlock()
            if let data = data, !data.isEmpty, alive {
                var combined = Data()
                self.lock.lock()
                if let leftover = self.tcpLeftoverByte {
                    combined.append(leftover)
                    self.tcpLeftoverByte = nil
                }
                combined.append(data)
                if combined.count % 2 != 0 {
                    self.tcpLeftoverByte = combined.removeLast()
                }
                self.lock.unlock()
                let sampleCount = combined.count / 2
                if sampleCount > 0 {
                    combined.withUnsafeBytes { ptr in
                        let s = ptr.bindMemory(to: Int16.self)
                        if let b = s.baseAddress {
                            self.feed(b, count: sampleCount, transport: "TCP")
                        }
                    }
                }
            }
            if alive && !isComplete && error == nil {
                self.receiveTcpChunk(from: conn)
            } else {
                conn.cancel()
                self.lock.lock()
                self.tcpConnections.removeAll { $0 === conn }
                self.lock.unlock()
            }
        }
    }

    private func openUdp() {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        var reuse: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.udpPort.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian
        let ok = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard ok == 0 else { Darwin.close(fd); return }
        var tv = timeval(tv_sec: 0, tv_usec: 20_000)
        Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        udpFd = fd
    }

    private func readLoop() {
        var samples = [Int16](repeating: 0, count: 4096)
        var raw = [UInt8](repeating: 0, count: 4096)
        while !Thread.current.isCancelled {
            lock.lock()
            let alive = running
            lock.unlock()
            guard alive else { break }

            var got = false
            if let bridge = ring {
                let n = bridge.readAvailableSamples(into: &samples)
                if n > 0 {
                    got = true
                    samples.withUnsafeBufferPointer { if let b = $0.baseAddress { feed(b, count: n, transport: "AppGroup") } }
                }
            }
            if udpFd >= 0 {
                let n = Darwin.recv(udpFd, &raw, raw.count, 0)
                if n > 1 {
                    got = true
                    raw.withUnsafeBytes { ptr in
                        let s = ptr.bindMemory(to: Int16.self)
                        if let b = s.baseAddress { feed(b, count: n / 2, transport: "UDP") }
                    }
                }
            }
            if !got && udpFd < 0 {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
    }

    private func feed(_ src: UnsafePointer<Int16>, count: Int, transport: String) {
        guard count > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let dst = buf.floatChannelData?[0] else { return }
        buf.frameLength = AVAudioFrameCount(count)
        var sumSq: Float = 0
        var peak: Float = 0
        for i in 0..<count {
            let f = Float(src[i]) / 32768.0
            let a = abs(f)
            if a > peak { peak = a }
            sumSq += f * f
        }
        let rawRms = sqrt(sumSq / Float(count))
        let now = CFAbsoluteTimeGetCurrent()

        var statusToReport: String?
        lock.lock()
        // Smooth rolling AGC across chunks (prevents pumping/clipping that breaks SFSpeechRecognizer).
        let prevGain = agcGain
        let desiredGain: Float
        if rawRms > 0.0025 && peak > 0.001 {
            let rmsTarget: Float = 0.12
            let peakCap = 0.85 / peak
            desiredGain = max(1.0, min(6.0, min(rmsTarget / rawRms, peakCap)))
        } else {
            // Gently decay gain back toward 1.0 during silence so background noise isn't amplified.
            desiredGain = 1.0
        }
        let alpha: Float = (desiredGain < prevGain) ? 0.35 : 0.08
        let newGain = prevGain + (desiredGain - prevGain) * alpha
        agcGain = newGain
        let invCount = Float(1) / Float(max(1, count))
        for i in 0..<count {
            let g = prevGain + (newGain - prevGain) * (Float(i) * invCount)
            let boosted = (Float(src[i]) / 32768.0) * g
            dst[i] = max(-0.98, min(0.98, boosted))
        }

        packetCount += 1
        activeTransport = transport
        if rawRms > maxRmsInWindow { maxRmsInWindow = rawRms }
        if packetCount == 1 || (now - lastStatusPushTime) >= 1.0 {
            lastStatusPushTime = now
            let shownRms = maxRmsInWindow
            maxRmsInWindow = 0
            let taskState = (request != nil) ? "REC" : "IDLE"
            statusToReport = String(format: "✓ Mic RK: %@ (%d, RMS %.3f, x%.1f, %@/%@)", transport, packetCount, shownRms, newGain, taskState, lastDiagTag)
        }
        if rawRms > Self.voiceRmsThreshold {
            lastVoiceTime = now
            if request == nil && finishingSince == 0 && !isStartingTask && now >= nextTaskAllowedTime {
                isStartingTask = true
                lock.unlock()
                if let msg = statusToReport { reportExternalStatus(msg) }
                beginTask()
                lock.lock()
                isStartingTask = false
                statusToReport = nil
            }
        }
        if let req = request, finishingSince == 0 {
            req.append(buf)
        } else {
            // Keep pre-roll when idle OR while waiting for Apple to finalize the previous utterance
            // so continuing speech is never dropped between utterances.
            preRoll.append(buf)
            if preRoll.count > Self.maxPreRollBuffers {
                preRoll.removeFirst(preRoll.count - Self.maxPreRollBuffers)
            }
        }
        lock.unlock()
        if let msg = statusToReport { reportExternalStatus(msg) }
    }

    private func beginTask() {
        guard let recognizer = recognizer, recognizer.isAvailable else {
            reportExternalStatus("⚠ Mic RK: nhận dạng EN chưa sẵn sàng")
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        req.requiresOnDeviceRecognition = false

        lock.lock()
        generation &+= 1
        let gen = generation
        request = req
        taskStart = CFAbsoluteTimeGetCurrent()
        finishingSince = 0
        latestText = ""
        latestSegments = []
        let pre = preRoll
        preRoll.removeAll()
        lock.unlock()

        pre.forEach { req.append($0) }

        let newTask = recognizer.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self else { return }
            self.lock.lock()
            let current = (self.generation == gen)
            self.lock.unlock()
            guard current else { return }

            if let res = result {
                let text = res.bestTranscription.formattedString
                let segs = res.bestTranscription.segments.map {
                    PronunciationEvaluator.SpokenWordSegment(
                        word: $0.substring,
                        confidence: Double($0.confidence),
                        alternatives: $0.alternativeSubstrings
                    )
                }
                self.lock.lock()
                self.latestText = text
                self.latestSegments = segs
                self.lastDiagTag = text.isEmpty ? "EMPTY" : "TX"
                if !text.isEmpty { self.consecutiveErrors = 0 }
                self.lock.unlock()
                if res.isFinal {
                    self.deliver(gen: gen)
                } else if !text.isEmpty {
                    DispatchQueue.main.async { self.onPartial?(text) }
                }
            } else if let err = error {
                let nsErr = err as NSError
                let msgLower = err.localizedDescription.lowercased()
                let isBenignNoSpeech = nsErr.code == 1110 ||
                    nsErr.code == 203 ||
                    nsErr.code == 216 ||
                    nsErr.code == 301 ||
                    msgLower.contains("no speech") ||
                    msgLower.contains("cancel")
                self.lock.lock()
                self.lastDiagTag = "E\(nsErr.code)"
                self.consecutiveErrors += 1
                let backoff = isBenignNoSpeech ? 0.25 : min(3.0, 0.8 * Double(self.consecutiveErrors))
                self.nextTaskAllowedTime = CFAbsoluteTimeGetCurrent() + backoff
                self.lock.unlock()
                if self.latestText.isEmpty && !isBenignNoSpeech {
                    self.reportExternalStatus("⚠ Mic RK: lỗi EN [\(nsErr.code)] \(err.localizedDescription)")
                }
                self.deliver(gen: gen)
            }
        }

        lock.lock()
        if generation == gen { task = newTask } else { newTask.cancel() }
        lock.unlock()
    }

    /// Silence / length watchdog: ends the utterance so Apple returns final per-word confidences.
    private func tick() {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        guard running, let req = request else { lock.unlock(); return }
        let gen = generation
        if finishingSince == 0 {
            let silent = (now - lastVoiceTime) > 1.8
            let tooLong = (now - taskStart) > 45
            if (silent && !latestText.isEmpty) || tooLong || (silent && (now - taskStart) > 6.0) {
                finishingSince = now
                lock.unlock()
                req.endAudio()
                return
            }
        } else if (now - finishingSince) > 2.0 {
            lock.unlock()
            deliver(gen: gen) // final result never arrived: use latest partial
            return
        }
        lock.unlock()
    }

    private func deliver(gen: UInt64) {
        lock.lock()
        guard generation == gen, request != nil else { lock.unlock(); return }
        let text = latestText.trimmingCharacters(in: .whitespacesAndNewlines)
        let segs = latestSegments
        let oldTask = task
        request = nil
        task = nil
        finishingSince = 0
        latestText = ""
        latestSegments = []
        generation &+= 1
        if text.isEmpty {
            nextTaskAllowedTime = max(nextTaskAllowedTime, CFAbsoluteTimeGetCurrent() + 0.2)
        }
        lock.unlock()
        oldTask?.cancel()
        guard !text.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in self?.onFinal?(text, segs) }
    }

    /// Words Apple was not confident about (likely mispronounced). Pure helper for UI + tests.
    static func unclearWords(in segments: [PronunciationEvaluator.SpokenWordSegment]) -> [String] {
        segments.filter { $0.confidence > 0 && $0.confidence < unclearThreshold }.map { $0.word }
    }
}
