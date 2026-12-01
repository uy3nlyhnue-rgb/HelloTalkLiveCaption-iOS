import UIKit
import AVFoundation
import ReplayKit

final class MainViewController: UIViewController {

    private struct TranscriptTurn {
        let english: String
        var vietnamese: String
        let accentColor: UIColor
    }

    private let ttsSynth = AVSpeechSynthesizer()
    private let segmenter = SmartSentenceSegmenter()

    private var isRunning = false
    private var isPaused = false
    private var isTranslateVisible = true
    private var isFilterFillers = true
    private var themeIndex = 0
    private var fontSizePt: CGFloat = 18
    private var pipSizePreset = 1
    private var pipOpacity: CGFloat = 0.78

    private var speakerParity = false
    private var pendingTurnBreak = false

    private var currentActiveEn = ""
    private var currentActiveVi = ""
    private var lastCommittedEn: String?
    private var lastCommittedVi: String?
    private var historyTurns: [TranscriptTurn] = []

    private var selectedWord = ""
    private var selectedWordVi = ""
    private var pttDownTime: Date?
    private var isPttHandsFree = false

    // MARK: - UI Elements

    private let headerStack: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 6
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.text = "HT"
        l.textColor = .white
        l.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        return l
    }()

    private let langButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("🇺🇸 EN ▾", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = UIColor(white: 0.2, alpha: 1.0)
        b.layer.cornerRadius = 8
        b.contentEdgeInsets = UIEdgeInsets(top: 4, left: 7, bottom: 4, right: 7)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        return b
    }()

    private let youtubeButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("📺 YT", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = UIColor(red: 211/255, green: 47/255, blue: 47/255, alpha: 1.0)
        b.layer.cornerRadius = 8
        b.contentEdgeInsets = UIEdgeInsets(top: 4, left: 7, bottom: 4, right: 7)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        return b
    }()

    private let vocabButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("📚 Từ", for: .normal)
        b.setTitleColor(UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0), for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        return b
    }()

    private let apiKeyButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("⚙", for: .normal)
        b.setTitleColor(UIColor(red: 255/255, green: 215/255, blue: 64/255, alpha: 1.0), for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        return b
    }()

    private let helpButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("❓", for: .normal)
        b.setTitleColor(UIColor(red: 128/255, green: 222/255, blue: 234/255, alpha: 1.0), for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        return b
    }()

    private let previewContainer: UIView = {
        let v = UIView()
        v.backgroundColor = UIColor(white: 0.12, alpha: 1.0)
        v.layer.cornerRadius = 16
        v.layer.borderWidth = 1
        v.layer.borderColor = UIColor(white: 0.28, alpha: 1.0).cgColor
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    // Audio Source Bar (Mic iPhone A2DP / Mic Bluetooth / Broadcast Nội Bộ + Picker)
    private let audioModeSegment: UISegmentedControl = {
        let sc = UISegmentedControl(items: AudioInputMode.allCases.map { $0.title })
        sc.selectedSegmentIndex = 0
        sc.backgroundColor = UIColor(white: 0.16, alpha: 1.0)
        sc.selectedSegmentTintColor = UIColor(red: 33/255, green: 150/255, blue: 243/255, alpha: 1.0)
        sc.setTitleTextAttributes([.foregroundColor: UIColor.lightGray, .font: UIFont.systemFont(ofSize: 11, weight: .medium)], for: .normal)
        sc.setTitleTextAttributes([.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 11, weight: .bold)], for: .selected)
        sc.translatesAutoresizingMaskIntoConstraints = false
        return sc
    }()

    private let broadcastRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        s.isHidden = true
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let broadcastHintLabel: UILabel = {
        let l = UILabel()
        l.text = "📡 Thu âm thanh nội bộ qua Soundcore R50i NC:"
        l.textColor = UIColor(red: 255/255, green: 215/255, blue: 64/255, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        l.numberOfLines = 2
        return l
    }()

    private let broadcastBtnWrapper: UIView = {
        let v = UIView()
        v.backgroundColor = UIColor(red: 33/255, green: 150/255, blue: 243/255, alpha: 1.0)
        v.layer.cornerRadius = 10
        v.clipsToBounds = true
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let broadcastBtnLabel: UILabel = {
        let l = UILabel()
        l.text = "📡 Bật Truyền Phát"
        l.textColor = .white
        l.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        l.textAlignment = .center
        l.isUserInteractionEnabled = false
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let broadcastPicker: RPSystemBroadcastPickerView = {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 150, height: 36))
        picker.showsMicrophoneButton = false
        picker.tintColor = .white
        picker.alpha = 0.05 // Keeps system picker natively tappable anywhere on the bright pill!
        picker.translatesAutoresizingMaskIntoConstraints = false
        return picker
    }()

    private let signalMeterRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let signalStatusLabel: UILabel = {
        let l = UILabel()
        l.text = "📊 Chờ tín hiệu..."
        l.textColor = UIColor(white: 0.65, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        return l
    }()

    private let signalProgress: UIProgressView = {
        let p = UIProgressView(progressViewStyle: .default)
        p.progressTintColor = UIColor(red: 0/255, green: 230/255, blue: 118/255, alpha: 1.0)
        p.trackTintColor = UIColor(white: 0.2, alpha: 1.0)
        p.progress = 0
        return p
    }()

    private let btnRefreshMic: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("↻ Mic", for: .normal)
        b.setTitleColor(UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0), for: .normal)
        b.backgroundColor = UIColor(white: 0.17, alpha: 1.0)
        b.layer.cornerRadius = 7
        b.contentEdgeInsets = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        return b
    }()

    // Control Strip (VI, Theme, Filter, Pause, Copy, Clear)
    private let controlStrip: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.spacing = 6
        s.distribution = .fillEqually
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private lazy var btnToggleVi = makeChipBtn("VI: BẬT", color: UIColor(red: 0/255, green: 230/255, blue: 118/255, alpha: 1.0))
    private lazy var btnTheme = makeChipBtn("🎨 Theme", color: .white)
    private lazy var btnFilter = makeChipBtn("🧹 Lọc từ", color: UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0))
    private lazy var btnPause = makeChipBtn("⏸ Dừng", color: .white)
    private lazy var btnCopyAll = makeChipBtn("📋 Chép", color: .white)
    private lazy var btnClear = makeChipBtn("🗑 Xóa", color: UIColor(red: 255/255, green: 138/255, blue: 128/255, alpha: 1.0))

    // Font Slider
    private let fontSliderRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let fontLabel: UILabel = {
        let l = UILabel()
        l.text = "Cỡ chữ: 18pt"
        l.textColor = UIColor(white: 0.85, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 12, weight: .medium)
        return l
    }()

    private let fontSlider: UISlider = {
        let sl = UISlider()
        sl.minimumValue = 14
        sl.maximumValue = 28
        sl.value = 18
        sl.tintColor = UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
        return sl
    }()

    // PiP Window Size & Opacity Row
    private let pipCustomizeRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 6
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let pipSizeSegment: UISegmentedControl = {
        let sc = UISegmentedControl(items: ["Nhỏ", "Vừa", "Lớn"])
        sc.selectedSegmentIndex = 1
        sc.backgroundColor = UIColor(white: 0.16, alpha: 1.0)
        sc.selectedSegmentTintColor = UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
        sc.setTitleTextAttributes([.foregroundColor: UIColor.lightGray, .font: UIFont.systemFont(ofSize: 11, weight: .medium)], for: .normal)
        sc.setTitleTextAttributes([.foregroundColor: UIColor.black, .font: UIFont.systemFont(ofSize: 11, weight: .bold)], for: .selected)
        return sc
    }()

    private let opacityLabel: UILabel = {
        let l = UILabel()
        l.text = "Mờ: 78%"
        l.textColor = UIColor(white: 0.85, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        return l
    }()

    private let opacitySlider: UISlider = {
        let sl = UISlider()
        sl.minimumValue = 0.20
        sl.maximumValue = 1.0
        sl.value = 0.78
        sl.tintColor = UIColor(red: 255/255, green: 215/255, blue: 64/255, alpha: 1.0)
        return sl
    }()

    // Tap-Word Lookup Tooltip Banner
    private let wordTooltipBar: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 6
        s.backgroundColor = UIColor(red: 30/255, green: 36/255, blue: 42/255, alpha: 1.0)
        s.layer.cornerRadius = 10
        s.isLayoutMarginsRelativeArrangement = true
        s.layoutMargins = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
        s.isHidden = true
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let wordTooltipLabel: UILabel = {
        let l = UILabel()
        l.textColor = .white
        l.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        l.numberOfLines = 2
        return l
    }()

    private let btnSpeakWord: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("🔊", for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15)
        return b
    }()

    private let btnSaveWord: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("★ Lưu", for: .normal)
        b.setTitleColor(UIColor(red: 255/255, green: 215/255, blue: 64/255, alpha: 1.0), for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        return b
    }()

    private let btnCloseTooltip: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("✕", for: .normal)
        b.setTitleColor(.lightGray, for: .normal)
        return b
    }()

    // Scrollable Bilingual Transcript
    private let transcriptScroll: UIScrollView = {
        let sv = UIScrollView()
        sv.backgroundColor = UIColor(white: 0.10, alpha: 1.0)
        sv.layer.cornerRadius = 12
        sv.layer.borderWidth = 0.5
        sv.layer.borderColor = UIColor(white: 0.22, alpha: 1.0).cgColor
        sv.translatesAutoresizingMaskIntoConstraints = false
        return sv
    }()

    private let transcriptStack: UIStackView = {
        let s = UIStackView()
        s.axis = .vertical
        s.spacing = 10
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    // Quick Reply Chips
    private let quickReplyScroll: UIScrollView = {
        let sv = UIScrollView()
        sv.showsHorizontalScrollIndicator = false
        sv.translatesAutoresizingMaskIntoConstraints = false
        return sv
    }()

    private let quickReplyStack: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let pttBannerLabel: UILabel = {
        let l = UILabel()
        l.textColor = UIColor(red: 165/255, green: 214/255, blue: 167/255, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        l.numberOfLines = 2
        l.textAlignment = .center
        l.isHidden = true
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let actionRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.spacing = 10
        s.distribution = .fillEqually
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let toggleButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Bắt Đầu Live (PiP)", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        b.backgroundColor = UIColor(red: 33/255, green: 150/255, blue: 243/255, alpha: 1.0)
        b.layer.cornerRadius = 12
        return b
    }()

    private let pttButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("🎙 Việt→Anh", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        b.backgroundColor = UIColor(white: 0.22, alpha: 1.0)
        b.layer.cornerRadius = 12
        return b
    }()

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 18/255, green: 18/255, blue: 18/255, alpha: 1.0)
        loadPreferences()
        setupLayout()
        wireLogic()
        updateRouteIndicator()
    }

    private func makeChipBtn(_ title: String, color: UIColor) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.setTitleColor(color, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        b.backgroundColor = UIColor(white: 0.17, alpha: 1.0)
        b.layer.cornerRadius = 8
        return b
    }

    private func loadPreferences() {
        let ud = UserDefaults.standard
        let savedFont = ud.double(forKey: "pip_font_pt")
        if savedFont >= 14 && savedFont <= 28 { fontSizePt = CGFloat(savedFont) }
        fontSlider.value = Float(fontSizePt)
        fontLabel.text = "Cỡ chữ: \(Int(fontSizePt))pt"

        themeIndex = ud.integer(forKey: "pip_theme_idx")
        pipSizePreset = ud.object(forKey: "pip_size_preset") as? Int ?? 1
        pipSizeSegment.selectedSegmentIndex = min(max(pipSizePreset, 0), 2)

        let savedOpacity = ud.object(forKey: "pip_opacity") as? Double ?? 0.78
        pipOpacity = PiPCaptionContentViewController.clampOpacity(CGFloat(savedOpacity))
        opacitySlider.value = Float(pipOpacity)
        opacityLabel.text = "Mờ: \(Int(round(pipOpacity * 100)))%"

        isTranslateVisible = ud.object(forKey: "vi_visible") as? Bool ?? true
        isFilterFillers = ud.object(forKey: "filter_fillers") as? Bool ?? true

        let savedLang = SourceLanguage(rawValue: ud.integer(forKey: "source_lang")) ?? .english
        SpeechManager.shared.setSourceLanguage(savedLang)
        TranslationManager.shared.setSourceLanguage(savedLang)
        langButton.setTitle("\(savedLang.shortBadge) ▾", for: .normal)
        pttButton.setTitle(savedLang.pttButtonTitle, for: .normal)

        let savedMode = AudioInputMode(rawValue: ud.integer(forKey: "audio_input_mode")) ?? .speakerA2DP
        audioModeSegment.selectedSegmentIndex = savedMode.rawValue
        SpeechManager.shared.setInputMode(savedMode)
        broadcastRow.isHidden = (savedMode != .broadcastInternal)

        PiPManager.shared.contentVC.applyFontSize(fontSizePt)
        PiPManager.shared.contentVC.applySizePreset(pipSizePreset)
        PiPManager.shared.contentVC.applyOpacity(pipOpacity)
        PiPManager.shared.contentVC.applyTheme(themeIndex)
        PiPManager.shared.contentVC.setTranslateVisible(isTranslateVisible)
        refreshControlStripUI()
    }

    private func setupLayout() {
        headerStack.addArrangedSubview(titleLabel)
        headerStack.addArrangedSubview(langButton)
        headerStack.addArrangedSubview(youtubeButton)
        headerStack.addArrangedSubview(vocabButton)
        headerStack.addArrangedSubview(apiKeyButton)
        headerStack.addArrangedSubview(helpButton)

        // Discover actual extension ID dynamically (handles Sideloadly bundle ID rewriting!)
        if let extId = SpeechManager.shared.discoverBroadcastExtensionBundleId() {
            broadcastPicker.preferredExtension = extId
            broadcastHintLabel.text = "✓ B1: Bấm 'Bắt Đầu Live (PiP)' trước → B2: Bấm 'Bật Truyền Phát'!"
        } else {
            broadcastHintLabel.text = "⚠ Không thấy Broadcast Extension (hãy dùng nút '📺 YouTube' trên góc phải cho tai nghe Bluetooth!)."
            broadcastHintLabel.textColor = UIColor(red: 255/255, green: 138/255, blue: 128/255, alpha: 1.0)
        }

        broadcastBtnWrapper.addSubview(broadcastBtnLabel)
        broadcastBtnWrapper.addSubview(broadcastPicker)
        NSLayoutConstraint.activate([
            broadcastBtnLabel.topAnchor.constraint(equalTo: broadcastBtnWrapper.topAnchor),
            broadcastBtnLabel.bottomAnchor.constraint(equalTo: broadcastBtnWrapper.bottomAnchor),
            broadcastBtnLabel.leadingAnchor.constraint(equalTo: broadcastBtnWrapper.leadingAnchor, constant: 8),
            broadcastBtnLabel.trailingAnchor.constraint(equalTo: broadcastBtnWrapper.trailingAnchor, constant: -8),
            broadcastPicker.topAnchor.constraint(equalTo: broadcastBtnWrapper.topAnchor),
            broadcastPicker.bottomAnchor.constraint(equalTo: broadcastBtnWrapper.bottomAnchor),
            broadcastPicker.leadingAnchor.constraint(equalTo: broadcastBtnWrapper.leadingAnchor),
            broadcastPicker.trailingAnchor.constraint(equalTo: broadcastBtnWrapper.trailingAnchor)
        ])

        broadcastRow.addArrangedSubview(broadcastHintLabel)
        broadcastRow.addArrangedSubview(broadcastBtnWrapper)
        broadcastBtnWrapper.widthAnchor.constraint(equalToConstant: 148).isActive = true
        broadcastBtnWrapper.heightAnchor.constraint(equalToConstant: 36).isActive = true

        signalMeterRow.addArrangedSubview(signalStatusLabel)
        signalMeterRow.addArrangedSubview(signalProgress)
        signalMeterRow.addArrangedSubview(btnRefreshMic)
        signalProgress.widthAnchor.constraint(equalToConstant: 88).isActive = true

        [btnToggleVi, btnTheme, btnFilter, btnPause, btnCopyAll, btnClear].forEach {
            controlStrip.addArrangedSubview($0)
        }

        fontSliderRow.addArrangedSubview(fontLabel)
        fontSliderRow.addArrangedSubview(fontSlider)

        pipCustomizeRow.addArrangedSubview(pipSizeSegment)
        pipCustomizeRow.addArrangedSubview(opacityLabel)
        pipCustomizeRow.addArrangedSubview(opacitySlider)
        pipSizeSegment.widthAnchor.constraint(equalToConstant: 144).isActive = true

        wordTooltipBar.addArrangedSubview(wordTooltipLabel)
        wordTooltipBar.addArrangedSubview(btnSpeakWord)
        wordTooltipBar.addArrangedSubview(btnSaveWord)
        wordTooltipBar.addArrangedSubview(btnCloseTooltip)

        actionRow.addArrangedSubview(toggleButton)
        actionRow.addArrangedSubview(pttButton)

        [headerStack, previewContainer, audioModeSegment, signalMeterRow, broadcastRow, controlStrip, fontSliderRow, pipCustomizeRow, wordTooltipBar, transcriptScroll, quickReplyScroll, pttBannerLabel, actionRow].forEach {
            view.addSubview($0)
        }

        transcriptScroll.addSubview(transcriptStack)
        quickReplyScroll.addSubview(quickReplyStack)

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            previewContainer.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 8),
            previewContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            previewContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            previewContainer.heightAnchor.constraint(equalToConstant: 136),

            audioModeSegment.topAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: 8),
            audioModeSegment.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            audioModeSegment.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            audioModeSegment.heightAnchor.constraint(equalToConstant: 30),

            signalMeterRow.topAnchor.constraint(equalTo: audioModeSegment.bottomAnchor, constant: 5),
            signalMeterRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            signalMeterRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            broadcastRow.topAnchor.constraint(equalTo: signalMeterRow.bottomAnchor, constant: 5),
            broadcastRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            broadcastRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            controlStrip.topAnchor.constraint(equalTo: broadcastRow.bottomAnchor, constant: 6),
            controlStrip.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            controlStrip.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            controlStrip.heightAnchor.constraint(equalToConstant: 30),

            fontSliderRow.topAnchor.constraint(equalTo: controlStrip.bottomAnchor, constant: 6),
            fontSliderRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            fontSliderRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            pipCustomizeRow.topAnchor.constraint(equalTo: fontSliderRow.bottomAnchor, constant: 5),
            pipCustomizeRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            pipCustomizeRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            pipCustomizeRow.heightAnchor.constraint(equalToConstant: 28),

            wordTooltipBar.topAnchor.constraint(equalTo: pipCustomizeRow.bottomAnchor, constant: 6),
            wordTooltipBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            wordTooltipBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            transcriptScroll.topAnchor.constraint(equalTo: wordTooltipBar.bottomAnchor, constant: 6),
            transcriptScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            transcriptScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            transcriptStack.topAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.topAnchor, constant: 8),
            transcriptStack.leadingAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.leadingAnchor, constant: 8),
            transcriptStack.trailingAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.trailingAnchor, constant: -8),
            transcriptStack.bottomAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.bottomAnchor, constant: -8),
            transcriptStack.widthAnchor.constraint(equalTo: transcriptScroll.frameLayoutGuide.widthAnchor, constant: -16),

            quickReplyScroll.topAnchor.constraint(equalTo: transcriptScroll.bottomAnchor, constant: 8),
            quickReplyScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            quickReplyScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            quickReplyScroll.heightAnchor.constraint(equalToConstant: 50),

            quickReplyStack.topAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.topAnchor),
            quickReplyStack.leadingAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.leadingAnchor),
            quickReplyStack.trailingAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.trailingAnchor),
            quickReplyStack.bottomAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.bottomAnchor),

            pttBannerLabel.topAnchor.constraint(equalTo: quickReplyScroll.bottomAnchor, constant: 4),
            pttBannerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            pttBannerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            actionRow.topAnchor.constraint(equalTo: pttBannerLabel.bottomAnchor, constant: 6),
            actionRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            actionRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            actionRow.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            actionRow.heightAnchor.constraint(equalToConstant: 48)
        ])
    }

    private func wireLogic() {
        PiPManager.shared.setupPiP(with: previewContainer)
        PiPManager.shared.onPiPPlayPauseToggled = { [weak self] playing in
            guard let self = self, self.isRunning else { return }
            self.isPaused = !playing
            SpeechManager.shared.setPaused(self.isPaused)
            PiPManager.shared.setPlayingState(playing)
            self.refreshControlStripUI()
        }
        PiPManager.shared.onPiPSkipBackward = { [weak self] in
            self?.onRefreshMicTapped()
        }
        PiPManager.shared.onPiPSkipForward = { [weak self] in
            self?.togglePiPVietnamesePtt()
        }

        langButton.addTarget(self, action: #selector(onLangTapped), for: .touchUpInside)
        youtubeButton.addTarget(self, action: #selector(onYouTubeTapped), for: .touchUpInside)
        vocabButton.addTarget(self, action: #selector(onVocabTapped), for: .touchUpInside)
        apiKeyButton.addTarget(self, action: #selector(onApiKeyTapped), for: .touchUpInside)
        helpButton.addTarget(self, action: #selector(onHelpTapped), for: .touchUpInside)
        btnRefreshMic.addTarget(self, action: #selector(onRefreshMicTapped), for: .touchUpInside)
        audioModeSegment.addTarget(self, action: #selector(onAudioModeChanged), for: .valueChanged)
        fontSlider.addTarget(self, action: #selector(onFontChanged), for: .valueChanged)
        pipSizeSegment.addTarget(self, action: #selector(onPipSizeChanged), for: .valueChanged)
        opacitySlider.addTarget(self, action: #selector(onOpacityChanged), for: .valueChanged)

        btnToggleVi.addTarget(self, action: #selector(onToggleViTapped), for: .touchUpInside)
        btnTheme.addTarget(self, action: #selector(onThemeTapped), for: .touchUpInside)
        btnFilter.addTarget(self, action: #selector(onFilterTapped), for: .touchUpInside)
        btnPause.addTarget(self, action: #selector(onPauseTapped), for: .touchUpInside)
        btnCopyAll.addTarget(self, action: #selector(onCopyAllTapped), for: .touchUpInside)
        btnClear.addTarget(self, action: #selector(onClearTapped), for: .touchUpInside)

        btnSpeakWord.addTarget(self, action: #selector(onSpeakWordTapped), for: .touchUpInside)
        btnSaveWord.addTarget(self, action: #selector(onSaveWordTapped), for: .touchUpInside)
        btnCloseTooltip.addTarget(self, action: #selector(onCloseTooltipTapped), for: .touchUpInside)

        toggleButton.addTarget(self, action: #selector(onToggleLiveTapped), for: .touchUpInside)
        pttButton.addTarget(self, action: #selector(onPttTouchDown), for: .touchDown)
        pttButton.addTarget(self, action: #selector(onPttTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        SpeechManager.shared.onPartialSpeech = { [weak self] raw in
            guard let self = self else { return }
            self.segmenter.onPartial(raw, filterFillers: self.isFilterFillers)
        }
        SpeechManager.shared.onFinalSpeech = { [weak self] raw in
            guard let self = self else { return }
            self.segmenter.onFinal(raw, filterFillers: self.isFilterFillers)
        }
        SpeechManager.shared.onSpeakerTurnPause = { [weak self] in
            self?.pendingTurnBreak = true
        }
        SpeechManager.shared.onRouteChanged = { [weak self] _ in
            self?.updateRouteIndicator()
        }
        SpeechManager.shared.onBroadcastStateChanged = { [weak self] active in
            self?.updateRouteIndicator()
            if active {
                self?.signalStatusLabel.text = "📡 Extension đã bật! Đang chờ gói âm thanh..."
                self?.signalStatusLabel.textColor = UIColor(red: 255/255, green: 215/255, blue: 64/255, alpha: 1.0)
                if self?.isRunning == false {
                    self?.onToggleLiveTapped()
                }
            }
        }
        SpeechManager.shared.onBroadcastDiagnostic = { [weak self] msg in
            guard let self = self else { return }
            self.signalStatusLabel.text = msg
            self.signalStatusLabel.textColor = msg.hasPrefix("⚠")
                ? UIColor(red: 255/255, green: 138/255, blue: 128/255, alpha: 1.0)
                : UIColor(red: 0/255, green: 230/255, blue: 118/255, alpha: 1.0)
            self.pttBannerLabel.isHidden = false
            self.pttBannerLabel.text = msg
            PiPManager.shared.contentVC.updateRouteBadge(msg)
        }
        SpeechManager.shared.onVietnamesePttPartial = { [weak self] viText in
            self?.pttBannerLabel.isHidden = false
            self?.pttBannerLabel.text = "🎙 Đang nghe: \"\(viText)\""
            PiPManager.shared.contentVC.updateVietnamesePttState(isListening: true, spokenText: viText, translatedTarget: nil)
        }
        SpeechManager.shared.onError = { [weak self] err in
            self?.pttBannerLabel.isHidden = false
            self?.pttBannerLabel.text = "⚠ \(err)"
        }
        SpeechManager.shared.onSystemNotice = { [weak self] note in
            self?.pttBannerLabel.isHidden = false
            self?.pttBannerLabel.text = note
        }
        SpeechManager.shared.onSignalLevel = { [weak self] level, packetCount in
            guard let self = self else { return }
            self.signalProgress.progress = level
            if packetCount > 0 {
                self.signalStatusLabel.text = "📡 Đang thu nội bộ (\(packetCount) gói)"
                self.signalStatusLabel.textColor = UIColor(red: 0/255, green: 230/255, blue: 118/255, alpha: 1.0)
            } else {
                self.signalStatusLabel.text = level > 0.05 ? "🎤 Tín hiệu đang vào" : "🎤 Đang lắng nghe..."
                self.signalStatusLabel.textColor = UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
            }
        }

        segmenter.onActiveClauseChanged = { [weak self] activeEn in
            guard let self = self else { return }
            self.currentActiveEn = activeEn
            PiPManager.shared.contentVC.updateActiveCaption(english: activeEn, vietnamese: self.currentActiveVi)

            if self.isTranslateVisible {
                TranslationManager.shared.translatePartialDebounced(text: activeEn) { [weak self] vi in
                    guard let self = self, self.currentActiveEn == activeEn else { return }
                    self.currentActiveVi = vi
                    PiPManager.shared.contentVC.updateActiveCaption(english: activeEn, vietnamese: vi)
                }
            }
        }

        segmenter.onSentenceCommitted = { [weak self] finalEn in
            self?.commitFinalSentence(finalEn)
        }
    }

    private func updateRouteIndicator() {
        let route = SpeechManager.shared.currentOutputRouteDescription()
        let mode = SpeechManager.shared.inputMode
        let langBadge = SpeechManager.shared.sourceLanguage.shortBadge
        let badge: String
        if mode == .broadcastInternal {
            badge = SpeechManager.shared.isBroadcastRunning
                ? "\(langBadge) • 📡 Nội bộ • 🎧 \(route)"
                : "\(langBadge) • 📡 Chờ Truyền phát • 🎧 \(route)"
        } else {
            badge = "\(langBadge) • 🎤 \(mode.title) • 🎧 \(route)"
        }
        PiPManager.shared.contentVC.updateRouteBadge(badge)
    }

    private func refreshControlStripUI() {
        btnToggleVi.setTitle(isTranslateVisible ? "VI: BẬT" : "VI: TẮT", for: .normal)
        btnToggleVi.setTitleColor(
            isTranslateVisible ? UIColor(red: 0/255, green: 230/255, blue: 118/255, alpha: 1.0) : .lightGray,
            for: .normal
        )
        btnFilter.setTitle(isFilterFillers ? "🧹 Lọc: BẬT" : "🧹 Lọc: TẮT", for: .normal)
        btnFilter.setTitleColor(
            isFilterFillers ? UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0) : .lightGray,
            for: .normal
        )
        btnPause.setTitle(isPaused ? "▶ Tiếp" : "⏸ Dừng", for: .normal)
        btnPause.setTitleColor(isPaused ? UIColor(red: 0/255, green: 230/255, blue: 118/255, alpha: 1.0) : .white, for: .normal)
    }

    // MARK: - Actions

    @objc private func onAudioModeChanged() {
        let mode = AudioInputMode(rawValue: audioModeSegment.selectedSegmentIndex) ?? .speakerA2DP
        UserDefaults.standard.set(mode.rawValue, forKey: "audio_input_mode")
        broadcastRow.isHidden = (mode != .broadcastInternal)
        SpeechManager.shared.setInputMode(mode)
        updateRouteIndicator()
        if mode == .broadcastInternal {
            SpeechManager.shared.requestLocalNetworkAuthorization()
            if !UserDefaults.standard.bool(forKey: "bt_checklist_shown") {
                UserDefaults.standard.set(true, forKey: "bt_checklist_shown")
                showBluetoothChecklist()
            }
        }
    }

    @objc private func onLangTapped() {
        let sheet = UIAlertController(title: "Ngôn ngữ người nói", message: "Chọn ngôn ngữ bạn đang nghe trên HelloTalk / YouTube:", preferredStyle: .actionSheet)
        let current = SpeechManager.shared.sourceLanguage
        for lang in SourceLanguage.allCases {
            let mark = (lang == current) ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: "\(mark)\(lang.shortBadge) — \(lang.displayNameVi)", style: .default) { [weak self] _ in
                self?.applySourceLanguage(lang)
            })
        }
        sheet.addAction(UIAlertAction(title: "Đóng", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = langButton
            pop.sourceRect = langButton.bounds
        }
        present(sheet, animated: true)
    }

    private func applySourceLanguage(_ lang: SourceLanguage) {
        UserDefaults.standard.set(lang.rawValue, forKey: "source_lang")
        SpeechManager.shared.setSourceLanguage(lang)
        TranslationManager.shared.setSourceLanguage(lang)
        langButton.setTitle("\(lang.shortBadge) ▾", for: .normal)
        pttButton.setTitle(lang.pttButtonTitle, for: .normal)
        updateRouteIndicator()
        pttBannerLabel.isHidden = false
        pttBannerLabel.text = "🌐 Đã chuyển sang dịch \(lang.displayNameVi) → Tiếng Việt"
    }

    @objc private func onRefreshMicTapped() {
        guard isRunning else {
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "Hãy bấm 'Bắt Đầu Live (PiP)' trước khi làm mới Mic!"
            return
        }
        SpeechManager.shared.restartRecognitionStream()
    }

    @objc private func onHelpTapped() {
        showBluetoothChecklist()
    }

    private func showBluetoothChecklist() {
        let msg = """
        Cho iPhone 14 Plus + tai nghe Soundcore R50i NC khi vào Voice Room HelloTalk:

        1️⃣ Kết nối sẵn Soundcore R50i NC trong Cài đặt Bluetooth.
        2️⃣ Chọn tab 'Nội Bộ Bluetooth' → bấm '📡 Bật Truyền Phát' → chọn HT LiveCaption → Bắt đầu truyền phát.
        3️⃣ Chuyển sang HelloTalk: khung PiP tự nổi. Dùng 2 ngón tay chụm/phóng trực tiếp lên khung PiP để đổi cỡ, hoặc chạm góc vuông PiP để chỉnh độ mờ/ngôn ngữ.
        4️⃣ App tự làm mới luồng dịch mỗi 55 giây; nếu thấy chững chữ, bấm '↻ Mic'.
        """
        let alert = UIAlertController(title: "🎧 Hướng dẫn Tai nghe Bluetooth", message: msg, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Đã hiểu", style: .default))
        present(alert, animated: true)
    }

    @objc private func onToggleViTapped() {
        isTranslateVisible.toggle()
        UserDefaults.standard.set(isTranslateVisible, forKey: "vi_visible")
        PiPManager.shared.contentVC.setTranslateVisible(isTranslateVisible)
        refreshControlStripUI()
        renderTranscriptHistory()
    }

    @objc private func onThemeTapped() {
        themeIndex = (themeIndex + 1) % 4
        UserDefaults.standard.set(themeIndex, forKey: "pip_theme_idx")
        PiPManager.shared.contentVC.applyTheme(themeIndex)
    }

    @objc private func onFilterTapped() {
        isFilterFillers.toggle()
        UserDefaults.standard.set(isFilterFillers, forKey: "filter_fillers")
        refreshControlStripUI()
    }

    @objc private func onPauseTapped() {
        guard isRunning else { return }
        isPaused.toggle()
        SpeechManager.shared.setPaused(isPaused)
        PiPManager.shared.setPlayingState(!isPaused)
        refreshControlStripUI()
    }

    @objc private func onCopyAllTapped() {
        let dump = historyTurns.map { "\($0.english)\n-> \($0.vietnamese)" }.joined(separator: "\n\n")
        UIPasteboard.general.string = dump.isEmpty ? "Chưa có hội thoại nào." : dump
        pttBannerLabel.isHidden = false
        pttBannerLabel.text = "📋 Đã sao chép \(historyTurns.count) lượt hội thoại vào Bộ nhớ tạm!"
    }

    @objc private func onClearTapped() {
        segmenter.reset()
        historyTurns.removeAll()
        lastCommittedEn = nil
        lastCommittedVi = nil
        currentActiveEn = ""
        currentActiveVi = ""
        renderTranscriptHistory()
        PiPManager.shared.contentVC.resetDisplay()
        wordTooltipBar.isHidden = true
    }

    @objc private func onYouTubeTapped() {
        let vc = UINavigationController(rootViewController: YouTubeBilingualViewController())
        vc.navigationBar.barStyle = .black
        vc.navigationBar.tintColor = .white
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: true)
    }

    @objc private func onVocabTapped() {
        let vc = UINavigationController(rootViewController: VocabularyViewController())
        vc.navigationBar.barStyle = .black
        vc.navigationBar.tintColor = .white
        present(vc, animated: true)
    }

    // MARK: - Word Tap Lookup

    private func onWordTapped(_ rawWord: String) {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'-"))
        let cleaned = rawWord.unicodeScalars.filter { allowed.contains($0) }.map(String.init).joined()
        let minLen = (SpeechManager.shared.sourceLanguage == .english) ? 2 : 1
        guard cleaned.count >= minLen else { return }

        selectedWord = cleaned
        selectedWordVi = "..."
        wordTooltipBar.isHidden = false
        wordTooltipLabel.text = "\(cleaned) ➔ đang dịch..."

        let utter = AVSpeechUtterance(string: cleaned)
        utter.voice = AVSpeechSynthesisVoice(language: SpeechManager.shared.sourceLanguage.speechLocaleId)
        ttsSynth.speak(utter)

        TranslationManager.shared.translateFinal(text: cleaned) { [weak self] vi in
            guard let self = self, self.selectedWord == cleaned else { return }
            self.selectedWordVi = vi
            self.wordTooltipLabel.text = "\(cleaned) ➔ \(vi)"
        }
    }

    @objc private func onSpeakWordTapped() {
        guard !selectedWord.isEmpty else { return }
        let utter = AVSpeechUtterance(string: selectedWord)
        utter.voice = AVSpeechSynthesisVoice(language: SpeechManager.shared.sourceLanguage.speechLocaleId)
        ttsSynth.speak(utter)
    }

    @objc private func onSaveWordTapped() {
        guard !selectedWord.isEmpty else { return }
        VocabularyStore.shared.save(english: selectedWord, vietnamese: selectedWordVi)
        pttBannerLabel.isHidden = false
        pttBannerLabel.text = "★ Đã lưu vào Sổ Từ Vựng: \(selectedWord) -> \(selectedWordVi)"
    }

    @objc private func onCloseTooltipTapped() {
        wordTooltipBar.isHidden = true
    }

    // MARK: - Transcript & Replies

    private func commitFinalSentence(_ finalEn: String) {
        if pendingTurnBreak && !historyTurns.isEmpty { speakerParity.toggle() }
        pendingTurnBreak = false

        let accent = speakerParity
            ? UIColor(red: 255/255, green: 213/255, blue: 79/255, alpha: 1.0)
            : UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)

        let previewVi = isTranslateVisible ? (currentActiveVi.isEmpty ? "..." : currentActiveVi) : ""
        historyTurns.append(TranscriptTurn(english: finalEn, vietnamese: previewVi, accentColor: accent))
        if historyTurns.count > 20 { historyTurns.removeFirst() }

        PiPManager.shared.contentVC.pushCommittedSentence(
            english: finalEn,
            vietnamese: previewVi,
            previousEn: lastCommittedEn,
            previousVi: lastCommittedVi
        )
        lastCommittedEn = finalEn
        currentActiveEn = ""
        currentActiveVi = ""

        renderTranscriptHistory()

        let geminiKey = UserDefaults.standard.string(forKey: "gemini_api_key")
        QuickReplyGenerator.shared.generateReplies(
            for: finalEn,
            geminiApiKey: geminiKey,
            onInstant: { [weak self] replies in
                self?.renderQuickReplies(replies)
                PiPManager.shared.contentVC.updateQuickReplyHint(replies.first)
            },
            onAiUpgrade: { [weak self] aiReplies in
                self?.renderQuickReplies(aiReplies)
                PiPManager.shared.contentVC.updateQuickReplyHint(aiReplies.first)
            }
        )

        if isTranslateVisible {
            let idx = historyTurns.count - 1
            let prevCtx = idx > 0 ? historyTurns[idx - 1].english : nil
            TranslationManager.shared.translateFinal(text: finalEn, contextSentence: prevCtx) { [weak self] vi in
                guard let self = self else { return }
                self.lastCommittedVi = vi
                if let matchIdx = self.historyTurns.lastIndex(where: { $0.english == finalEn }) {
                    self.historyTurns[matchIdx].vietnamese = vi
                    self.renderTranscriptHistory()
                }
                PiPManager.shared.contentVC.updateActiveCaption(english: finalEn, vietnamese: vi)
            }
        }
    }

    private func renderTranscriptHistory() {
        transcriptStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for turn in historyTurns {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 8

            let bar = UIView()
            bar.backgroundColor = turn.accentColor
            bar.widthAnchor.constraint(equalToConstant: 3).isActive = true

            let textCol = UIStackView()
            textCol.axis = .vertical
            textCol.spacing = 2

            let enTv = UITextView()
            enTv.backgroundColor = .clear
            enTv.isEditable = false
            enTv.isScrollEnabled = false
            enTv.textContainerInset = .zero
            enTv.textContainer.lineFragmentPadding = 0
            enTv.text = turn.english
            enTv.textColor = .white
            enTv.font = UIFont.systemFont(ofSize: 15, weight: .bold)

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTranscriptWordTap(_:)))
            enTv.addGestureRecognizer(tap)
            textCol.addArrangedSubview(enTv)

            if isTranslateVisible && !turn.vietnamese.isEmpty {
                let viLbl = UILabel()
                viLbl.text = turn.vietnamese
                viLbl.textColor = UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
                viLbl.font = UIFont.systemFont(ofSize: 14, weight: .regular)
                viLbl.numberOfLines = 0
                textCol.addArrangedSubview(viLbl)
            }

            row.addArrangedSubview(bar)
            row.addArrangedSubview(textCol)
            transcriptStack.addArrangedSubview(row)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let sv = self?.transcriptScroll else { return }
            let bottomOffset = CGPoint(x: 0, y: max(0, sv.contentSize.height - sv.bounds.height + 10))
            sv.setContentOffset(bottomOffset, animated: true)
        }
    }

    @objc private func handleTranscriptWordTap(_ gesture: UITapGestureRecognizer) {
        guard let tv = gesture.view as? UITextView, let fullText = tv.text, !fullText.isEmpty else { return }
        let location = gesture.location(in: tv)
        let charIndex = tv.layoutManager.characterIndex(
            for: location,
            in: tv.textContainer,
            fractionOfDistanceBetweenInsertionPoints: nil
        )
        guard charIndex < fullText.utf16.count else { return }
        let nsStr = fullText as NSString
        var start = charIndex
        var end = charIndex
        while start > 0 {
            if let sc = UnicodeScalar(nsStr.character(at: start - 1)), CharacterSet.whitespacesAndNewlines.contains(sc) {
                break
            }
            start -= 1
        }
        while end < nsStr.length {
            if let sc = UnicodeScalar(nsStr.character(at: end)), CharacterSet.whitespacesAndNewlines.contains(sc) {
                break
            }
            end += 1
        }
        let word = nsStr.substring(with: NSRange(location: start, length: max(0, end - start)))
        onWordTapped(word)
    }

    private func renderQuickReplies(_ replies: [QuickReply]) {
        quickReplyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for reply in replies {
            let btn = UIButton(type: .system)
            btn.backgroundColor = UIColor(white: 0.18, alpha: 1.0)
            btn.layer.cornerRadius = 10
            btn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
            btn.setTitle("🔊 \(reply.english)\n\(reply.vietnamese)", for: .normal)
            btn.setTitleColor(UIColor(red: 255/255, green: 245/255, blue: 157/255, alpha: 1.0), for: .normal)
            btn.titleLabel?.numberOfLines = 2
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
            btn.addAction(UIAction { [weak self] _ in
                self?.speakAndShowPrompt(reply)
            }, for: .touchUpInside)
            quickReplyStack.addArrangedSubview(btn)
        }
    }

    private func speakAndShowPrompt(_ reply: QuickReply) {
        pttBannerLabel.isHidden = false
        pttBannerLabel.text = "💡 \(reply.english) (Đọc: \(reply.phonetic))"
        let utter = AVSpeechUtterance(string: reply.english)
        utter.voice = AVSpeechSynthesisVoice(language: "en-US")
        ttsSynth.speak(utter)
    }

    @objc private func onFontChanged() {
        fontSizePt = CGFloat(round(fontSlider.value))
        fontLabel.text = "Cỡ chữ: \(Int(fontSizePt))pt"
        UserDefaults.standard.set(Double(fontSizePt), forKey: "pip_font_pt")
        PiPManager.shared.contentVC.applyFontSize(fontSizePt)
    }

    @objc private func onPipSizeChanged() {
        pipSizePreset = pipSizeSegment.selectedSegmentIndex
        UserDefaults.standard.set(pipSizePreset, forKey: "pip_size_preset")
        PiPManager.shared.contentVC.applySizePreset(pipSizePreset)
    }

    @objc private func onOpacityChanged() {
        pipOpacity = PiPCaptionContentViewController.clampOpacity(CGFloat(opacitySlider.value))
        opacityLabel.text = "Mờ: \(Int(round(pipOpacity * 100)))%"
        UserDefaults.standard.set(Double(pipOpacity), forKey: "pip_opacity")
        PiPManager.shared.contentVC.applyOpacity(pipOpacity)
    }

    @objc private func onApiKeyTapped() {
        let alert = UIAlertController(title: "Gemini API Key (Tùy chọn)", message: "Dán API Key miễn phí để nâng cấp gợi ý AI sâu hơn.", preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "AIza..."
            tf.text = UserDefaults.standard.string(forKey: "gemini_api_key")
        }
        alert.addAction(UIAlertAction(title: "Lưu", style: .default) { _ in
            let key = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            UserDefaults.standard.set(key, forKey: "gemini_api_key")
        })
        alert.addAction(UIAlertAction(title: "Hủy", style: .cancel))
        present(alert, animated: true)
    }

    @objc private func onToggleLiveTapped() {
        if isRunning {
            SpeechManager.shared.stopListening()
            PiPManager.shared.stopPiP()
            segmenter.reset()
            isRunning = false
            isPaused = false
            refreshControlStripUI()
            toggleButton.setTitle("Bắt Đầu Live (PiP)", for: .normal)
            toggleButton.backgroundColor = UIColor(red: 33/255, green: 150/255, blue: 243/255, alpha: 1.0)
            return
        }

        SpeechManager.shared.requestPermissions { [weak self] granted in
            guard let self = self else { return }
            guard granted else {
                let alert = UIAlertController(title: "Cần cấp quyền", message: "Hãy bật Microphone & Nhận dạng giọng nói trong Cài đặt iPhone.", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Mở Cài đặt", style: .default) { _ in
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                })
                alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
                self.present(alert, animated: true)
                return
            }
            do {
                try SpeechManager.shared.startListening()
                PiPManager.shared.startPiP()
                self.isRunning = true
                self.updateRouteIndicator()
                self.toggleButton.setTitle("Dừng Live Caption", for: .normal)
                self.toggleButton.backgroundColor = UIColor(red: 255/255, green: 82/255, blue: 82/255, alpha: 1.0)
            } catch {
                self.pttBannerLabel.isHidden = false
                self.pttBannerLabel.text = "Lỗi thu âm: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Push-to-Speak (Hold OR Tap Hands-Free!)

    @objc private func onPttTouchDown() {
        guard isRunning else {
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "Hãy bấm 'Bắt Đầu Live (PiP)' trước khi nói Việt→Anh!"
            return
        }
        if isPttHandsFree {
            finishVietnamesePttCapture()
            return
        }
        pttDownTime = Date()
        pttButton.setTitle("🔴 Đang nghe...", for: .normal)
        pttButton.backgroundColor = UIColor(red: 214/255, green: 48/255, blue: 49/255, alpha: 1.0)
        PiPManager.shared.contentVC.updateVietnamesePttState(isListening: true, spokenText: nil, translatedTarget: nil)
        SpeechManager.shared.startVietnamesePtt()
    }

    private func togglePiPVietnamesePtt() {
        guard isRunning else {
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "Hãy bấm 'Bắt Đầu Live (PiP)' trước khi Nói Việt!"
            return
        }
        if isPttHandsFree {
            finishVietnamesePttCapture()
        } else {
            isPttHandsFree = true
            pttButton.setTitle("⏹ Bấm để dịch", for: .normal)
            pttButton.backgroundColor = UIColor(red: 214/255, green: 48/255, blue: 49/255, alpha: 1.0)
            PiPManager.shared.contentVC.updateVietnamesePttState(isListening: true, spokenText: nil, translatedTarget: nil)
            SpeechManager.shared.startVietnamesePtt()
        }
    }

    @objc private func onPttTouchUp() {
        guard isRunning else { return }
        if isPttHandsFree {
            isPttHandsFree = false
            return
        }
        let held = Date().timeIntervalSince(pttDownTime ?? Date())
        if held < 0.4 {
            // Quick tap -> enter hands-free listening until user taps again
            isPttHandsFree = true
            pttButton.setTitle("⏹ Bấm để dịch", for: .normal)
            return
        }
        finishVietnamesePttCapture()
    }

    private func finishVietnamesePttCapture() {
        isPttHandsFree = false
        let lang = SpeechManager.shared.sourceLanguage
        pttButton.setTitle(lang.pttButtonTitle, for: .normal)
        pttButton.backgroundColor = UIColor(white: 0.22, alpha: 1.0)

        let viSpoken = SpeechManager.shared.finishVietnamesePtt()
        guard !viSpoken.isEmpty else {
            PiPManager.shared.contentVC.updateVietnamesePttState(isListening: false, spokenText: nil, translatedTarget: nil)
            return
        }

        pttBannerLabel.isHidden = false
        pttBannerLabel.text = "⚡ Đang dịch: \"\(viSpoken)\"..."
        TranslationManager.shared.translateViToTarget(vietnameseText: viSpoken) { [weak self] targetText in
            self?.pttBannerLabel.text = "💬 Đọc (\(lang.shortBadge)): \(targetText)"
            PiPManager.shared.contentVC.updateVietnamesePttState(isListening: false, spokenText: nil, translatedTarget: targetText)
        }
    }
}
