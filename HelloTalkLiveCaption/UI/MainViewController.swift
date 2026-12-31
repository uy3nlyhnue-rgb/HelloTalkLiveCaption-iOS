import UIKit
import AVFoundation
import ReplayKit

final class MainViewController: UIViewController {

    private struct HTTheme {
        static func rgb(_ r: Int, _ g: Int, _ b: Int) -> UIColor {
            UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1.0)
        }
        static func dyn(_ light: UIColor, _ dark: UIColor) -> UIColor {
            UIColor { $0.userInterfaceStyle == .dark ? dark : light }
        }
        // Adaptive light / dark palette (follows iOS appearance unless overridden in Settings)
        static let bgPrimary = dyn(rgb(244, 246, 250), rgb(15, 23, 42))
        static let surface = dyn(rgb(255, 255, 255), rgb(30, 41, 59))
        static let elevated = dyn(rgb(234, 240, 248), rgb(39, 53, 73))
        static let border = dyn(rgb(213, 220, 232), rgb(51, 65, 85))
        static let htBlue = rgb(29, 155, 240)                                  // HelloTalk Blue
        static let skyCyan = dyn(rgb(2, 132, 199), rgb(56, 189, 248))
        static let greenLive = dyn(rgb(5, 150, 105), rgb(16, 185, 129))
        static let amber = dyn(rgb(180, 83, 9), rgb(251, 191, 36))
        static let coral = dyn(rgb(220, 38, 38), rgb(248, 113, 113))
        static let textMuted = dyn(rgb(100, 116, 139), rgb(148, 163, 184))
        static let textPrimary = dyn(rgb(15, 23, 42), rgb(248, 250, 252))
        static let bubbleMine = dyn(rgb(224, 242, 254), rgb(18, 48, 74))
    }

    private struct TranscriptTurn {
        let id = UUID()
        var english: String
        var vietnamese: String
        let accentColor: UIColor
        let speakerTag: String
        var sourceBadge: String = "🇺🇸 EN"
        var isDraft: Bool = true
        var copyableEnglish: String?
    }

    private final class TranscriptCardView: UIView {
        let turnId: UUID
        private let speakerTag: String
        private let copyButton: UIButton
        private let practiceButton: UIButton
        private let saveButton: UIButton
        private var currentEnglishText: String
        private var currentVietnameseText: String
        private var copyableText: String?
        private var onCopiedEnglish: ((String) -> Void)?
        private var onPracticeEnglish: ((String) -> Void)?
        private var onSaveSentence: ((_ english: String, _ vietnamese: String) -> Void)?
        private let enTextView: UITextView?
        private let viLabel: UILabel?
        private let viFont: UIFont
        private let viColor: UIColor

        private static let pipGold = UIColor(red: 251 / 255.0, green: 191 / 255.0, blue: 36 / 255.0, alpha: 1.0)
        private static let pipMuted = UIColor(white: 0.62, alpha: 1.0)
        private static let pipPillBg = UIColor.white.withAlphaComponent(0.10)
        private static let pipDivider = UIColor.white.withAlphaComponent(0.10)

        init(
            turn: TranscriptTurn,
            displayMode: CaptionDisplayMode,
            sourceBadge: String,
            onWordTapTarget: Any?,
            onWordTapAction: Selector,
            onCopiedEnglish: ((String) -> Void)? = nil,
            onPracticeEnglish: ((String) -> Void)? = nil,
            onSaveSentence: ((_ english: String, _ vietnamese: String) -> Void)? = nil
        ) {
            self.turnId = turn.id
            self.speakerTag = turn.speakerTag
            self.currentEnglishText = turn.english
            self.currentVietnameseText = turn.vietnamese
            self.copyableText = turn.copyableEnglish
            self.onCopiedEnglish = onCopiedEnglish
            self.onPracticeEnglish = onPracticeEnglish
            self.onSaveSentence = onSaveSentence
            self.viFont = UIFont.systemFont(ofSize: displayMode == .vietnameseOnly ? 16 : 14.5, weight: .medium)
            self.viColor = Self.pipGold

            var createdViLabel: UILabel?
            var createdEnTextView: UITextView?
            let col = UIStackView()
            col.axis = .vertical
            col.spacing = 3
            col.translatesAutoresizingMaskIntoConstraints = false

            let copyBtn = UIButton(type: .system)
            copyBtn.setTitle("📋 Copy", for: .normal)
            copyBtn.setTitleColor(HTTheme.skyCyan, for: .normal)
            copyBtn.titleLabel?.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
            copyBtn.backgroundColor = Self.pipPillBg
            copyBtn.layer.cornerRadius = 7
            copyBtn.contentEdgeInsets = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)
            copyBtn.isHidden = (turn.copyableEnglish?.isEmpty ?? true)
            self.copyButton = copyBtn

            let practiceBtn = UIButton(type: .system)
            practiceBtn.setTitle("🎯 Đọc", for: .normal)
            practiceBtn.setTitleColor(Self.pipGold, for: .normal)
            practiceBtn.titleLabel?.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
            practiceBtn.backgroundColor = Self.pipPillBg
            practiceBtn.layer.cornerRadius = 7
            practiceBtn.contentEdgeInsets = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)
            practiceBtn.isHidden = turn.english.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            practiceBtn.setContentHuggingPriority(.required, for: .horizontal)
            practiceBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
            copyBtn.setContentHuggingPriority(.required, for: .horizontal)
            copyBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
            self.practiceButton = practiceBtn

            let saveBtn = UIButton(type: .system)
            saveBtn.titleLabel?.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
            saveBtn.backgroundColor = Self.pipPillBg
            saveBtn.layer.cornerRadius = 7
            saveBtn.contentEdgeInsets = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)
            saveBtn.isHidden = turn.english.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            saveBtn.setContentHuggingPriority(.required, for: .horizontal)
            saveBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
            self.saveButton = saveBtn

            let cardParagraph = PiPCaptionContentViewController.makeCaptionParagraphStyle(lineSpacing: 2.0)

            let showSourceLine = (displayMode != .vietnameseOnly) || turn.speakerTag.hasPrefix("Bạn")
            if showSourceLine {
                let enTv = UITextView()
                enTv.backgroundColor = .clear
                enTv.isEditable = false
                enTv.isScrollEnabled = false
                enTv.textContainerInset = .zero
                enTv.textContainer.lineFragmentPadding = 0
                enTv.textContainer.lineBreakMode = .byWordWrapping
                enTv.attributedText = NSAttributedString(
                    string: PiPCaptionContentViewController.normalizeWrappableText(turn.english),
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                        .foregroundColor: UIColor.white,
                        .paragraphStyle: cardParagraph
                    ]
                )
                enTv.addGestureRecognizer(UITapGestureRecognizer(target: onWordTapTarget, action: onWordTapAction))
                createdEnTextView = enTv
                col.addArrangedSubview(enTv)
            }

            if displayMode != .originalOnly || turn.speakerTag.hasPrefix("Bạn") {
                let viLbl = UILabel()
                viLbl.numberOfLines = 0
                viLbl.lineBreakMode = .byWordWrapping
                if #available(iOS 14.0, *) {
                    viLbl.lineBreakStrategy = []
                }
                viLbl.heightAnchor.constraint(greaterThanOrEqualToConstant: 20).isActive = true
                createdViLabel = viLbl
                col.addArrangedSubview(viLbl)
            }

            self.enTextView = createdEnTextView
            self.viLabel = createdViLabel
            super.init(frame: .zero)
            copyBtn.addTarget(self, action: #selector(onCopyEnglishTapped), for: .touchUpInside)
            practiceBtn.addTarget(self, action: #selector(onPracticeEnglishTapped), for: .touchUpInside)
            saveBtn.addTarget(self, action: #selector(onSaveSentenceTapped), for: .touchUpInside)
            refreshSaveButtonState()

            // Compact PiP-style row: black background, white English + gold Vietnamese, compact action pills on top-right
            backgroundColor = .black

            let actionsStack = UIStackView(arrangedSubviews: [saveBtn, practiceBtn, copyBtn])
            actionsStack.axis = .vertical
            actionsStack.alignment = .trailing
            actionsStack.spacing = 4
            actionsStack.translatesAutoresizingMaskIntoConstraints = false

            let rowStack = UIStackView(arrangedSubviews: [col, actionsStack])
            rowStack.axis = .horizontal
            rowStack.alignment = .top
            rowStack.spacing = 8
            rowStack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(rowStack)

            let divider = UIView()
            divider.backgroundColor = Self.pipDivider
            divider.translatesAutoresizingMaskIntoConstraints = false
            addSubview(divider)

            NSLayoutConstraint.activate([
                rowStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
                rowStack.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -8),
                rowStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                rowStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),

                divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                divider.bottomAnchor.constraint(equalTo: bottomAnchor),
                divider.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale)
            ])
            updateVietnamese(turn.vietnamese, isDraft: turn.isDraft)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func onCopyEnglishTapped() {
            guard let text = copyableText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            UIPasteboard.general.string = text
            copyButton.setTitle("✓ Đã copy", for: .normal)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                self?.copyButton.setTitle("📋 Copy", for: .normal)
            }
            onCopiedEnglish?(text)
        }

        @objc private func onPracticeEnglishTapped() {
            let text = currentEnglishText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            onPracticeEnglish?(text)
        }

        @objc private func onSaveSentenceTapped() {
            let en = currentEnglishText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !en.isEmpty else { return }
            let cleanVi = Self.cleanVietnameseForStorage(currentVietnameseText)
            onSaveSentence?(en, cleanVi)
            refreshSaveButtonState()
        }

        private func refreshSaveButtonState() {
            let en = currentEnglishText.trimmingCharacters(in: .whitespacesAndNewlines)
            let isSaved = !en.isEmpty && SavedSentenceStore.shared.contains(english: en)
            saveButton.setTitle(isSaved ? "★ Đã lưu" : "⭐ Lưu", for: .normal)
            saveButton.setTitleColor(isSaved ? HTTheme.greenLive : HTTheme.skyCyan, for: .normal)
        }

        private static func cleanVietnameseForStorage(_ raw: String) -> String {
            var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if s == "..." || s == "đang dịch..." { return "" }
            for prefix in ["🇻🇳 ", "✏️ ", "🗣 "] {
                if s.hasPrefix(prefix) {
                    s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            return s
        }

        func updateSourceAndTranslation(sourceText: String, vietnamese: String, sourceBadge: String, copyableEnglish: String? = nil, isDraft: Bool = false) {
            currentEnglishText = sourceText
            practiceButton.isHidden = sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            saveButton.isHidden = sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            refreshSaveButtonState()
            if let ce = copyableEnglish {
                copyableText = ce
                copyButton.isHidden = ce.isEmpty
            }
            if let enTv = enTextView {
                let cardParagraph = PiPCaptionContentViewController.makeCaptionParagraphStyle(lineSpacing: 2.0)
                enTv.attributedText = NSAttributedString(
                    string: PiPCaptionContentViewController.normalizeWrappableText(sourceText),
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 15, weight: .semibold),
                        .foregroundColor: UIColor.white,
                        .paragraphStyle: cardParagraph
                    ]
                )
            }
            updateVietnamese(vietnamese, isDraft: isDraft)
        }

        func updateVietnamese(_ text: String, isDraft: Bool = false) {
            currentVietnameseText = text
            guard let viLbl = viLabel else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let isPending = trimmed.isEmpty || trimmed == "..."
            let alreadyTagged = trimmed.hasPrefix("🗣 ") || trimmed.hasPrefix("🇻🇳 ")
            let body = PiPCaptionContentViewController.normalizeWrappableText(trimmed)
            let display = isPending
                ? "🇻🇳 Đang dịch..."
                : (alreadyTagged ? "\(isDraft ? "✎ " : "")\(body)" : "🇻🇳 \(isDraft ? "✎ " : "")\(body)")
            let color = isPending ? Self.pipMuted : viColor
            let style = PiPCaptionContentViewController.makeCaptionParagraphStyle(lineSpacing: 2.0)
            viLbl.attributedText = NSAttributedString(
                string: display,
                attributes: [
                    .font: viFont,
                    .foregroundColor: color,
                    .paragraphStyle: style
                ]
            )
        }
    }

    private let ttsSynth = AVSpeechSynthesizer()
    private let segmenter = SmartSentenceSegmenter()

    private var isRunning = false
    private var isPaused = false
    private var wasBroadcastRunningWhenResignedActive = false
    private var broadcastStoppedWhileInactive = false
    private var lastBroadcastAutoPromptTime: CFAbsoluteTime = 0
    private var displayMode: CaptionDisplayMode = .bilingual
    private var isFilterFillers = true
    private var isAutoSpeakPtt = false
    private var isPipCenterVietnamesePtt = true
    private var isShowPipQuickReply = true
    private var isAutoCopyViToEn = false
    private var isAutoMuteRoomOnViPtt = true
    private var activeViPttTurnId: UUID?
    private var activeEnTurnId: UUID?
    private var enDraftGeneration: Int = 0
    private var partialTranslationSeq: Int = 0
    private var appliedPartialSeq: Int = 0
    private var didAutoStartOnLaunch = false
    private var latestViPttSpokenText = ""
    private var themeIndex = 0
    private var fontSizePt: CGFloat = 17
    private var pipSizePreset = 1
    private var pipCustomWidth: CGFloat = 440
    private var pipCustomHeight: CGFloat = 192
    private var pipOpacity: CGFloat = 0.84

    private var speakerParity = false
    private var pendingTurnBreak = false

    private var currentActiveEn = ""
    private var activeSelfSpeechTurnId: UUID?
    private var lastSelfPartialText = ""
    private var lastSelfPartialVi = ""
    private var lastSelfPartialTranslateTime: CFAbsoluteTime = 0
    private var currentActiveVi = ""
    private var lastCommittedEn: String?
    private var lastCommittedVi: String?
    private var historyTurns: [TranscriptTurn] = []
    private var cardViewsByTurnId: [UUID: TranscriptCardView] = [:]
    private var isTranscriptPinnedToTop = true
    private var isProgrammaticTranscriptScroll = false
    private let topSnapThreshold: CGFloat = 28
    private var lastTranscriptScrollBoundsSize: CGSize = .zero

    var isTranscriptAutoScrollPaused: Bool { !isTranscriptPinnedToTop }
    var isScrollToLatestVisible: Bool { !scrollToLatestButton.isHidden }
    var transcriptContentOffsetY: CGFloat { transcriptScroll.contentOffset.y }
    var transcriptMaxOffsetY: CGFloat {
        max(0, transcriptScroll.contentSize.height - transcriptScroll.bounds.height + transcriptScroll.adjustedContentInset.bottom)
    }

    private var selectedWord = ""
    private var selectedWordVi = ""
    private var selectedWordPhonetic = ""
    private var pttDownTime: Date?
    private var isPttHandsFree = false

    // MARK: - HelloTalk Voice Room Header

    private let headerStack: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 6
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let ccBadgeLabel: UILabel = {
        let l = UILabel()
        l.text = "CC"
        l.textColor = .white
        l.backgroundColor = HTTheme.htBlue
        l.font = UIFont.systemFont(ofSize: 11, weight: .heavy)
        l.textAlignment = .center
        l.layer.cornerRadius = 6
        l.clipsToBounds = true
        l.translatesAutoresizingMaskIntoConstraints = false
        l.widthAnchor.constraint(equalToConstant: 28).isActive = true
        l.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return l
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.text = "Live Caption"
        l.textColor = HTTheme.textPrimary
        l.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        return l
    }()

    private let langButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("🇺🇸 EN ▾", for: .normal)
        b.setTitleColor(HTTheme.textPrimary, for: .normal)
        b.backgroundColor = HTTheme.surface
        b.layer.cornerRadius = 8
        b.layer.borderWidth = 1
        b.layer.borderColor = HTTheme.border.cgColor
        b.contentEdgeInsets = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        return b
    }()

    private let textTranslateButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("⌨️", for: .normal)
        b.tintColor = HTTheme.skyCyan
        b.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        return b
    }()

    private let vocabButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("📚 Từ", for: .normal)
        b.setTitleColor(HTTheme.skyCyan, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        return b
    }()

    private let pronunPracticeButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("🎯", for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        return b
    }()

    private let apiKeyButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("🔑 Dán API Key", for: .normal)
        b.setTitleColor(HTTheme.amber, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        return b
    }()

    private let helpButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("❓ Hướng dẫn", for: .normal)
        b.setTitleColor(HTTheme.skyCyan, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        return b
    }()

    /// Hidden 1x1 host view so AVPictureInPictureController stays active without taking visible space.
    private let pipSampleHostView: UIView = {
        let v = UIView()
        v.backgroundColor = .black
        v.alpha = 0.01
        v.isUserInteractionEnabled = false
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    // Audio Source Bar (Mic iPhone A2DP / Mic Bluetooth / Broadcast Nội Bộ + Picker)
    private let audioModeSegment: UISegmentedControl = {
        let sc = UISegmentedControl(items: AudioInputMode.allCases.map { $0.title })
        sc.selectedSegmentIndex = 0
        sc.backgroundColor = HTTheme.surface
        sc.selectedSegmentTintColor = HTTheme.htBlue
        sc.setTitleTextAttributes([.foregroundColor: HTTheme.textMuted, .font: UIFont.systemFont(ofSize: 11, weight: .medium)], for: .normal)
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
        l.text = "📡 Thu âm nội bộ mọi app (YouTube, TikTok, Zoom, HelloTalk...):"
        l.textColor = HTTheme.amber
        l.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        l.numberOfLines = 2
        return l
    }()

    private let broadcastBtnWrapper: UIView = {
        let v = UIView()
        v.backgroundColor = HTTheme.htBlue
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
        picker.showsMicrophoneButton = true
        picker.tintColor = .white
        picker.alpha = 0.05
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
        l.textColor = HTTheme.textMuted
        l.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        return l
    }()

    private let selfMicStatusLabel: UILabel = {
        let l = UILabel()
        l.text = ""
        l.textColor = HTTheme.textMuted
        l.font = UIFont.systemFont(ofSize: 10.5, weight: .medium)
        l.numberOfLines = 1
        l.isHidden = true
        return l
    }()

    private let signalProgress: UIProgressView = {
        let p = UIProgressView(progressViewStyle: .default)
        p.progressTintColor = HTTheme.greenLive
        p.trackTintColor = HTTheme.surface
        p.progress = 0
        return p
    }()

    private let btnRefreshMic: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("↻ Mic", for: .normal)
        b.setTitleColor(HTTheme.skyCyan, for: .normal)
        b.backgroundColor = HTTheme.surface
        b.layer.cornerRadius = 7
        b.contentEdgeInsets = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        return b
    }()

    // HelloTalk Caption Mode & Toolbar
    private let displayModeSegment: UISegmentedControl = {
        let sc = UISegmentedControl(items: CaptionDisplayMode.allCases.map { $0.title })
        sc.selectedSegmentIndex = 0
        sc.backgroundColor = HTTheme.surface
        sc.selectedSegmentTintColor = HTTheme.elevated
        sc.setTitleTextAttributes([.foregroundColor: HTTheme.textMuted, .font: UIFont.systemFont(ofSize: 11, weight: .medium)], for: .normal)
        sc.setTitleTextAttributes([.foregroundColor: HTTheme.skyCyan, .font: UIFont.systemFont(ofSize: 11, weight: .bold)], for: .selected)
        return sc
    }()

    private let controlStrip: UIStackView = {
        let s = UIStackView()
        s.axis = .vertical
        s.spacing = 6
        s.distribution = .fillEqually
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let controlsStack: UIStackView = {
        let s = UIStackView()
        s.axis = .vertical
        s.spacing = 6
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let settingsButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("⚙️", for: .normal)
        b.tintColor = HTTheme.textPrimary
        b.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .semibold)
        return b
    }()

    private lazy var btnTheme = makeChipBtn("🎨 Màu PiP", color: HTTheme.textPrimary)
    private lazy var btnFilter = makeChipBtn("🧹 Lọc", color: HTTheme.skyCyan)
    private lazy var btnHdAudio = makeChipBtn("🎧 HD", color: HTTheme.greenLive)
    private lazy var btnAutoSpeak = makeChipBtn("🔊 Mẫu", color: HTTheme.textMuted)
    private let pipQuickReplyRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let pipQuickReplyLabel: UILabel = {
        let l = UILabel()
        l.text = "💡 Hiện gợi ý trả lời ở đáy PiP"
        l.textColor = HTTheme.textPrimary
        l.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        return l
    }()

    private let pipQuickReplySwitch: UISwitch = {
        let sw = UISwitch()
        sw.isOn = true
        sw.onTintColor = HTTheme.htBlue
        return sw
    }()

    private let autoCopySwitch: UISwitch = {
        let sw = UISwitch()
        sw.isOn = false
        sw.onTintColor = HTTheme.greenLive
        return sw
    }()

    private let autoCopyRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let autoCopyLabel: UILabel = {
        let l = UILabel()
        l.text = "📋 Tự copy tiếng Anh khi nói Việt"
        l.textColor = HTTheme.textPrimary
        l.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        return l
    }()

    private let hdAudioLabel: UILabel = {
        let l = UILabel()
        l.text = "Ưu tiên âm thanh Bluetooth HD (tắt Micro ReplayKit):"
        l.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        l.textColor = HTTheme.textPrimary
        l.numberOfLines = 0
        return l
    }()

    private let hdAudioSwitch: UISwitch = {
        let sw = UISwitch()
        sw.isOn = !SelfSpeechMonitor.isEnabled
        sw.onTintColor = HTTheme.greenLive
        return sw
    }()

    private let hdAudioRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        return s
    }()

    private let autoMuteRoomSwitch: UISwitch = {
        let sw = UISwitch()
        sw.isOn = true
        sw.onTintColor = HTTheme.greenLive
        return sw
    }()

    private let autoMuteRoomRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let autoMuteRoomLabel: UILabel = {
        let l = UILabel()
        l.text = "🔇 Tự ngắt mic phòng khi Nói Việt"
        l.textColor = HTTheme.textPrimary
        l.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        return l
    }()

    private lazy var btnPipAction = makeChipBtn("PiP:🎙Việt", color: HTTheme.greenLive)
    private lazy var btnPause = makeChipBtn("⏸ Dừng", color: HTTheme.textPrimary)
    private lazy var btnCopyAll = makeChipBtn("📋 Chép", color: HTTheme.textPrimary)
    private lazy var btnClear = makeChipBtn("🗑 Xóa", color: HTTheme.coral)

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
        l.text = "Chữ: 17pt"
        l.textColor = HTTheme.textMuted
        l.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        return l
    }()

    private let fontSlider: UISlider = {
        let sl = UISlider()
        sl.minimumValue = 14
        sl.maximumValue = 28
        sl.value = 17
        sl.tintColor = HTTheme.htBlue
        return sl
    }()

    private var historyFontSizePt: CGFloat = 15

    private let historyFontSliderRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let historyFontLabel: UILabel = {
        let l = UILabel()
        l.text = "Dòng dưới: 15pt"
        l.textColor = HTTheme.textMuted
        l.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        return l
    }()

    private let historyFontSlider: UISlider = {
        let sl = UISlider()
        sl.minimumValue = 11
        sl.maximumValue = 26
        sl.value = 15
        sl.tintColor = HTTheme.amber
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
        let sc = UISegmentedControl(items: ["Nhỏ", "Vừa", "Lớn", "Tùy ý"])
        sc.selectedSegmentIndex = 1
        sc.backgroundColor = HTTheme.surface
        sc.selectedSegmentTintColor = HTTheme.skyCyan
        sc.setTitleTextAttributes([.foregroundColor: HTTheme.textMuted, .font: UIFont.systemFont(ofSize: 10.5, weight: .medium)], for: .normal)
        sc.setTitleTextAttributes([.foregroundColor: HTTheme.bgPrimary, .font: UIFont.systemFont(ofSize: 10.5, weight: .bold)], for: .selected)
        return sc
    }()

    private let pipCustomSizeRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 6
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let pipWidthLabel: UILabel = {
        let l = UILabel()
        l.text = "Rộng: 440"
        l.textColor = HTTheme.textMuted
        l.font = UIFont.systemFont(ofSize: 10.5, weight: .medium)
        return l
    }()

    private let pipWidthSlider: UISlider = {
        let sl = UISlider()
        sl.minimumValue = Float(PiPCaptionContentViewController.minCustomWidth)
        sl.maximumValue = Float(PiPCaptionContentViewController.maxCustomWidth)
        sl.value = 440
        sl.tintColor = HTTheme.skyCyan
        return sl
    }()

    private let pipHeightLabel: UILabel = {
        let l = UILabel()
        l.text = "Cao: 192"
        l.textColor = HTTheme.textMuted
        l.font = UIFont.systemFont(ofSize: 10.5, weight: .medium)
        return l
    }()

    private let pipHeightSlider: UISlider = {
        let sl = UISlider()
        sl.minimumValue = Float(PiPCaptionContentViewController.minCustomHeight)
        sl.maximumValue = Float(PiPCaptionContentViewController.maxCustomHeight)
        sl.value = 192
        sl.tintColor = HTTheme.htBlue
        return sl
    }()

    private let opacityLabel: UILabel = {
        let l = UILabel()
        l.text = "Nền: 84%"
        l.textColor = HTTheme.textMuted
        l.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        return l
    }()

    private let pipOpacityRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let pipOpacityPresets: UISegmentedControl = {
        let sc = UISegmentedControl(items: ["Trong 0%", "Nhẹ 35%", "Vừa 65%", "Đậm 90%"])
        sc.selectedSegmentIndex = UISegmentedControl.noSegment
        sc.backgroundColor = HTTheme.surface
        sc.selectedSegmentTintColor = HTTheme.amber
        sc.setTitleTextAttributes([.foregroundColor: HTTheme.textMuted, .font: UIFont.systemFont(ofSize: 10.5, weight: .medium)], for: .normal)
        sc.setTitleTextAttributes([.foregroundColor: HTTheme.bgPrimary, .font: UIFont.systemFont(ofSize: 10.5, weight: .bold)], for: .selected)
        return sc
    }()

    private let opacitySlider: UISlider = {
        let sl = UISlider()
        sl.minimumValue = 0.0
        sl.maximumValue = 1.0
        sl.value = 0.72
        sl.tintColor = HTTheme.amber
        return sl
    }()

    private let scrollToLatestButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("⬆️ Mới nhất", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = HTTheme.htBlue.withAlphaComponent(0.96)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .bold)
        b.layer.cornerRadius = 14
        b.layer.shadowColor = UIColor.black.cgColor
        b.layer.shadowOpacity = 0.35
        b.layer.shadowRadius = 6
        b.layer.shadowOffset = CGSize(width: 0, height: 2)
        b.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        b.isHidden = true
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    // Tap-Word Lookup Tooltip Banner
    private let wordTooltipBar: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 6
        s.backgroundColor = HTTheme.elevated
        s.layer.cornerRadius = 10
        s.layer.borderWidth = 1
        s.layer.borderColor = HTTheme.htBlue.withAlphaComponent(0.4).cgColor
        s.isLayoutMarginsRelativeArrangement = true
        s.layoutMargins = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 8)
        s.isHidden = true
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let wordTooltipLabel: UILabel = {
        let l = UILabel()
        l.textColor = HTTheme.textPrimary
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

    private let btnCheckWordPronun: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("🎯", for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15)
        return b
    }()

    private let btnSaveWord: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("★ Lưu", for: .normal)
        b.setTitleColor(HTTheme.amber, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        return b
    }()

    private let btnCloseTooltip: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("✕", for: .normal)
        b.setTitleColor(HTTheme.textMuted, for: .normal)
        return b
    }()

    // Voice Room Bilingual Stream
    private let transcriptScroll: UIScrollView = {
        let sv = UIScrollView()
        sv.backgroundColor = .black
        sv.layer.cornerRadius = 14
        sv.layer.borderWidth = 1
        sv.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        sv.translatesAutoresizingMaskIntoConstraints = false
        return sv
    }()

    private let transcriptStack: UIStackView = {
        let s = UIStackView()
        s.axis = .vertical
        s.spacing = 0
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
        l.textColor = HTTheme.skyCyan
        l.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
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
        b.setTitle("CC Bật Live (PiP)", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        b.backgroundColor = HTTheme.htBlue
        b.layer.cornerRadius = 22
        return b
    }()

    private let pttButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("🎙 Việt→Anh", for: .normal)
        b.setTitleColor(HTTheme.textPrimary, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        b.backgroundColor = HTTheme.elevated
        b.layer.cornerRadius = 22
        b.layer.borderWidth = 1
        b.layer.borderColor = HTTheme.border.cgColor
        return b
    }()

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = HTTheme.bgPrimary
        loadPreferences()
        setupLayout()
        wireLogic()
        updateRouteIndicator()
        applyUIStyle(UserDefaults.standard.integer(forKey: "ui_style"))
        refreshThemeLayers()
    }

    // MARK: - Light / Dark Appearance

    private func applyUIStyle(_ index: Int) {
        let style: UIUserInterfaceStyle = index == 1 ? .light : (index == 2 ? .dark : .unspecified)
        overrideUserInterfaceStyle = style
        presentedViewController?.overrideUserInterfaceStyle = style
        refreshThemeLayers()
    }

    private func refreshThemeLayers() {
        let tc = traitCollection
        transcriptScroll.layer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        langButton.layer.borderColor = HTTheme.border.resolvedColor(with: tc).cgColor
        pttButton.layer.borderColor = HTTheme.border.resolvedColor(with: tc).cgColor
        wordTooltipBar.layer.borderColor = HTTheme.htBlue.withAlphaComponent(0.4).cgColor
        PiPManager.shared.contentVC.syncSystemAppearance(
            isLight: tc.userInterfaceStyle == .light,
            preferredDarkTheme: themeIndex % 4
        )
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        refreshThemeLayers()
    }

    // MARK: - Settings Bottom Sheet

    @objc private func onSettingsTapped() {
        let hasGemini = !(UserDefaults.standard.string(forKey: "gemini_api_key")?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        apiKeyButton.setTitle(hasGemini ? "🔑 API Key (Đã lưu)" : "🔑 Dán API Key", for: .normal)
        let linksRow = UIStackView(arrangedSubviews: [apiKeyButton, helpButton])
        linksRow.axis = .horizontal
        linksRow.spacing = 16
        linksRow.distribution = .fillEqually
        let items: [(title: String?, view: UIView)] = [
            ("Nguồn âm thanh", audioModeSegment),
            (nil, signalMeterRow),
            (nil, selfMicStatusLabel),
            (nil, broadcastRow),
            (nil, hdAudioRow),
            ("Kiểu hiển thị", displayModeSegment),
            ("Công cụ nhanh (nhấn giữ nút để xem hướng dẫn)", controlStrip),
            ("Cỡ chữ", fontSliderRow),
            (nil, historyFontSliderRow),
            ("Kích thước khung PiP", pipCustomizeRow),
            (nil, pipCustomSizeRow),
            ("Độ trong suốt nền PiP", pipOpacityRow),
            (nil, pipOpacityPresets),
            ("Gợi ý trả lời nhanh", pipQuickReplyRow),
            (nil, autoCopyRow),
            (nil, autoMuteRoomRow),
            (nil, quickReplyScroll),
            ("Khác (Gemini Key / Hướng dẫn)", linksRow)
        ]
        let sheet = SettingsSheetViewController(items: items, styleIndex: UserDefaults.standard.integer(forKey: "ui_style"))
        sheet.onStyleChanged = { [weak self] idx in
            UserDefaults.standard.set(idx, forKey: "ui_style")
            self?.applyUIStyle(idx)
        }
        sheet.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        if let sp = sheet.sheetPresentationController {
            sp.detents = [.medium(), .large()]
            sp.prefersGrabberVisible = true
        }
        present(sheet, animated: true)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didAutoStartOnLaunch else { return }
        didAutoStartOnLaunch = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.autoStartLiveAndBroadcastIfNeeded()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let currentSize = transcriptScroll.bounds.size
        guard currentSize.width > 0 && currentSize.height > 0 else { return }
        if lastTranscriptScrollBoundsSize != .zero && currentSize != lastTranscriptScrollBoundsSize {
            if isTranscriptPinnedToTop {
                scrollTranscriptToTop(animated: false)
            } else {
                let maxY = transcriptMaxOffsetY
                if transcriptScroll.contentOffset.y > maxY {
                    applyTranscriptContentOffset(CGPoint(x: 0, y: maxY), animated: false)
                }
            }
        }
        lastTranscriptScrollBoundsSize = currentSize
    }

    private func makeChipBtn(_ title: String, color: UIColor) -> UIButton {
        let b = UIButton(type: .system)
        b.setTitle(title, for: .normal)
        b.setTitleColor(color, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        b.titleLabel?.adjustsFontSizeToFitWidth = true
        b.titleLabel?.minimumScaleFactor = 0.78
        b.titleLabel?.numberOfLines = 1
        b.titleLabel?.textAlignment = .center
        b.backgroundColor = HTTheme.surface
        b.layer.cornerRadius = 8
        b.contentEdgeInsets = UIEdgeInsets(top: 6, left: 4, bottom: 6, right: 4)
        return b
    }

    private struct ButtonHelpInfo {
        let title: String
        let message: String
    }

    private var buttonHelpMap: [ObjectIdentifier: ButtonHelpInfo] = [:]

    private func attachLongPressHelp(to button: UIView, title: String, message: String) {
        buttonHelpMap[ObjectIdentifier(button)] = ButtonHelpInfo(title: title, message: message)
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleButtonLongPressHelp(_:)))
        lp.minimumPressDuration = 0.45
        lp.cancelsTouchesInView = true
        button.addGestureRecognizer(lp)
    }

    @objc private func handleButtonLongPressHelp(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              let view = gesture.view,
              let info = buttonHelpMap[ObjectIdentifier(view)] else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        var presenter: UIViewController = self
        while let next = presenter.presentedViewController {
            presenter = next
        }
        let alert = UIAlertController(title: info.title, message: info.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Đã hiểu", style: .default))
        presenter.present(alert, animated: true)
    }

    private func loadPreferences() {
        let ud = UserDefaults.standard
        let savedFont = ud.double(forKey: "pip_font_pt")
        if savedFont >= 14 && savedFont <= 28 { fontSizePt = CGFloat(savedFont) }
        fontSlider.value = Float(fontSizePt)
        fontLabel.text = "Chữ: \(Int(fontSizePt))pt"

        let savedHistFont = ud.double(forKey: "pip_history_font_pt")
        if savedHistFont >= 11 && savedHistFont <= 26 { historyFontSizePt = CGFloat(savedHistFont) }
        historyFontSlider.value = Float(historyFontSizePt)
        historyFontLabel.text = "Dòng dưới: \(Int(historyFontSizePt))pt"

        themeIndex = ud.integer(forKey: "pip_theme_idx")
        pipSizePreset = ud.object(forKey: "pip_size_preset") as? Int ?? 1
        pipSizePreset = min(max(pipSizePreset, 0), 3)
        pipSizeSegment.selectedSegmentIndex = pipSizePreset

        let defaultSize = PiPCaptionContentViewController.sizeForPreset(pipSizePreset == 3 ? 1 : pipSizePreset)
        let savedW = ud.object(forKey: "pip_custom_w") as? Double ?? Double(defaultSize.width)
        let savedH = ud.object(forKey: "pip_custom_h") as? Double ?? Double(defaultSize.height)
        let resolvedSize = (pipSizePreset == 3)
            ? PiPCaptionContentViewController.clampCustomSize(CGSize(width: savedW, height: savedH))
            : defaultSize
        pipCustomWidth = resolvedSize.width
        pipCustomHeight = resolvedSize.height
        pipWidthSlider.value = Float(pipCustomWidth)
        pipHeightSlider.value = Float(pipCustomHeight)
        pipWidthLabel.text = "Rộng:\(Int(pipCustomWidth))"
        pipHeightLabel.text = "Cao:\(Int(pipCustomHeight))"

        let savedOpacity = ud.object(forKey: "pip_opacity") as? Double ?? 0.72
        pipOpacity = PiPCaptionContentViewController.clampOpacity(CGFloat(savedOpacity))
        opacitySlider.value = Float(pipOpacity)
        opacityLabel.text = "Nền: \(Int(round(pipOpacity * 100)))%"

        if let rawMode = ud.object(forKey: "caption_display_mode") as? Int,
           let m = CaptionDisplayMode(rawValue: rawMode) {
            displayMode = m
        } else {
            let legacyVi = ud.object(forKey: "vi_visible") as? Bool ?? true
            displayMode = legacyVi ? .bilingual : .originalOnly
        }
        displayModeSegment.selectedSegmentIndex = displayMode.rawValue

        isFilterFillers = ud.object(forKey: "filter_fillers") as? Bool ?? true
        isAutoSpeakPtt = ud.bool(forKey: "auto_speak_ptt")
        isPipCenterVietnamesePtt = ud.object(forKey: "pip_center_vi_ptt") as? Bool ?? true
        isShowPipQuickReply = ud.object(forKey: "show_pip_quick_reply") as? Bool ?? true
        pipQuickReplySwitch.isOn = isShowPipQuickReply
        PiPManager.shared.contentVC.setQuickReplyVisible(isShowPipQuickReply)
        isAutoCopyViToEn = ud.bool(forKey: "auto_copy_vi_to_en")
        autoCopySwitch.isOn = isAutoCopyViToEn
        isAutoMuteRoomOnViPtt = ud.object(forKey: "auto_mute_room_on_vi_ptt") as? Bool ?? true
        autoMuteRoomSwitch.isOn = isAutoMuteRoomOnViPtt
        SpeechManager.shared.autoMuteRoomOnVietnamesePtt = isAutoMuteRoomOnViPtt

        let savedLang: SourceLanguage
        if !ud.bool(forKey: "did_migrate_auto_v1223") {
            ud.set(true, forKey: "did_migrate_auto_v1223")
            ud.set(SourceLanguage.auto.rawValue, forKey: "source_lang")
            savedLang = .auto
        } else if let raw = ud.object(forKey: "source_lang") as? Int, let parsed = SourceLanguage(rawValue: raw) {
            savedLang = parsed
        } else {
            savedLang = .auto
        }
        if let savedPoolRaws = ud.array(forKey: "auto_detect_pool") as? [Int] {
            let pool = savedPoolRaws.compactMap { SourceLanguage(rawValue: $0) }.filter { !$0.isAuto }
            if !pool.isEmpty {
                SpeechManager.shared.setAutoDetectPool(pool)
            }
        }
        SpeechManager.shared.setSourceLanguage(savedLang)
        TranslationManager.shared.setSourceLanguage(savedLang)
        langButton.setTitle("\(SpeechManager.shared.currentAutoBadge) ▾", for: .normal)
        pttButton.setTitle(savedLang.pttButtonTitle, for: .normal)
        PiPManager.shared.contentVC.setSourceBadge(SpeechManager.shared.currentAutoBadge)

        let savedMode = AudioInputMode(rawValue: ud.integer(forKey: "audio_input_mode")) ?? .speakerA2DP
        audioModeSegment.selectedSegmentIndex = savedMode.rawValue
        SpeechManager.shared.setInputMode(savedMode)
        broadcastRow.isHidden = (savedMode != .broadcastInternal)
        broadcastPicker.showsMicrophoneButton = SelfSpeechMonitor.isEnabled
        hdAudioSwitch.isOn = !SelfSpeechMonitor.isEnabled
        if !SelfSpeechMonitor.isEnabled {
            selfMicStatusLabel.isHidden = true
        }

        PiPManager.shared.contentVC.applyFontSize(fontSizePt)
        PiPManager.shared.contentVC.applyHistoryFontSize(historyFontSizePt)
        if pipSizePreset == 3 {
            PiPManager.shared.contentVC.applyCustomSize(CGSize(width: pipCustomWidth, height: pipCustomHeight))
        } else {
            PiPManager.shared.contentVC.applySizePreset(pipSizePreset)
        }
        PiPManager.shared.contentVC.applyOpacity(pipOpacity)
        PiPManager.shared.contentVC.applyTheme(themeIndex)
        PiPManager.shared.contentVC.setDisplayMode(displayMode)
        refreshControlStripUI()
    }

    private func setupLayout() {
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        wordTooltipLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        wordTooltipLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        [ccBadgeLabel, titleLabel, langButton, textTranslateButton, pronunPracticeButton, vocabButton, settingsButton].forEach {
            headerStack.addArrangedSubview($0)
        }

        if let extId = SpeechManager.shared.discoverBroadcastExtensionBundleId() {
            broadcastPicker.preferredExtension = extId
            broadcastHintLabel.text = "✓ B1: Bấm 'CC Bật Live (PiP)' → B2: Bấm 'Bật Truyền Phát'!"
        } else {
            broadcastHintLabel.text = "⚠ Không thấy Broadcast Extension (kiểm tra lại bản IPA)."
            broadcastHintLabel.textColor = HTTheme.coral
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
        broadcastBtnWrapper.heightAnchor.constraint(equalToConstant: 34).isActive = true

        signalMeterRow.addArrangedSubview(signalStatusLabel)
        signalMeterRow.addArrangedSubview(signalProgress)
        signalMeterRow.addArrangedSubview(btnRefreshMic)
        signalProgress.widthAnchor.constraint(equalToConstant: 80).isActive = true

        pipQuickReplyRow.addArrangedSubview(pipQuickReplyLabel)
        pipQuickReplyRow.addArrangedSubview(pipQuickReplySwitch)
        autoCopyRow.addArrangedSubview(autoCopyLabel)
        autoCopyRow.addArrangedSubview(autoCopySwitch)
        hdAudioRow.addArrangedSubview(hdAudioLabel)
        hdAudioRow.addArrangedSubview(hdAudioSwitch)
        autoMuteRoomRow.addArrangedSubview(autoMuteRoomLabel)
        autoMuteRoomRow.addArrangedSubview(autoMuteRoomSwitch)

        let quickRow1 = UIStackView(arrangedSubviews: [btnHdAudio, btnFilter, btnAutoSpeak, btnTheme])
        quickRow1.axis = .horizontal
        quickRow1.spacing = 6
        quickRow1.distribution = .fillEqually
        let quickRow2 = UIStackView(arrangedSubviews: [btnPipAction, btnPause, btnCopyAll, btnClear])
        quickRow2.axis = .horizontal
        quickRow2.spacing = 6
        quickRow2.distribution = .fillEqually
        controlStrip.addArrangedSubview(quickRow1)
        controlStrip.addArrangedSubview(quickRow2)
        quickRow1.heightAnchor.constraint(equalToConstant: 36).isActive = true
        quickRow2.heightAnchor.constraint(equalToConstant: 36).isActive = true

        fontSliderRow.addArrangedSubview(fontLabel)
        fontSliderRow.addArrangedSubview(fontSlider)
        historyFontSliderRow.addArrangedSubview(historyFontLabel)
        historyFontSliderRow.addArrangedSubview(historyFontSlider)
        historyFontLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        pipCustomizeRow.addArrangedSubview(pipSizeSegment)
        pipOpacityRow.addArrangedSubview(opacityLabel)
        pipOpacityRow.addArrangedSubview(opacitySlider)
        opacityLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        [pipWidthLabel, pipWidthSlider, pipHeightLabel, pipHeightSlider].forEach {
            pipCustomSizeRow.addArrangedSubview($0)
        }
        pipWidthLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        pipHeightLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        pipWidthSlider.widthAnchor.constraint(equalTo: pipHeightSlider.widthAnchor).isActive = true

        [wordTooltipLabel, btnSpeakWord, btnCheckWordPronun, btnSaveWord, btnCloseTooltip].forEach {
            wordTooltipBar.addArrangedSubview($0)
        }
        // Main screen keeps only the word lookup card in the dynamic stack (collapses when hidden).
        controlsStack.addArrangedSubview(wordTooltipBar)

        actionRow.addArrangedSubview(toggleButton)
        actionRow.addArrangedSubview(pttButton)

        [pipSampleHostView, headerStack, controlsStack, transcriptScroll, scrollToLatestButton, pttBannerLabel, actionRow].forEach {
            view.addSubview($0)
        }

        transcriptScroll.addSubview(transcriptStack)
        quickReplyScroll.addSubview(quickReplyStack)

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            pipSampleHostView.topAnchor.constraint(equalTo: g.topAnchor),
            pipSampleHostView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pipSampleHostView.widthAnchor.constraint(equalToConstant: 1),
            pipSampleHostView.heightAnchor.constraint(equalToConstant: 1),

            headerStack.topAnchor.constraint(equalTo: g.topAnchor, constant: 6),
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            controlsStack.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 8),
            controlsStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            controlsStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            audioModeSegment.heightAnchor.constraint(equalToConstant: 30),
            displayModeSegment.heightAnchor.constraint(equalToConstant: 28),
            controlStrip.heightAnchor.constraint(equalToConstant: 78),
            pipCustomizeRow.heightAnchor.constraint(equalToConstant: 28),
            pipCustomSizeRow.heightAnchor.constraint(equalToConstant: 26),
            pipOpacityRow.heightAnchor.constraint(equalToConstant: 30),
            pipOpacityPresets.heightAnchor.constraint(equalToConstant: 28),
            quickReplyScroll.heightAnchor.constraint(equalToConstant: 48),

            transcriptScroll.topAnchor.constraint(equalTo: controlsStack.bottomAnchor, constant: 6),
            transcriptScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            transcriptScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            transcriptScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 105),

            scrollToLatestButton.trailingAnchor.constraint(equalTo: transcriptScroll.trailingAnchor, constant: -10),
            scrollToLatestButton.topAnchor.constraint(equalTo: transcriptScroll.topAnchor, constant: 10),

            transcriptStack.topAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.topAnchor, constant: 8),
            transcriptStack.leadingAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.leadingAnchor, constant: 8),
            transcriptStack.trailingAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.trailingAnchor, constant: -8),
            transcriptStack.bottomAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.bottomAnchor, constant: -8),
            transcriptStack.widthAnchor.constraint(equalTo: transcriptScroll.frameLayoutGuide.widthAnchor, constant: -16),

            quickReplyStack.topAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.topAnchor),
            quickReplyStack.leadingAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.leadingAnchor),
            quickReplyStack.trailingAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.trailingAnchor),
            quickReplyStack.bottomAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.bottomAnchor),

            pttBannerLabel.topAnchor.constraint(equalTo: transcriptScroll.bottomAnchor, constant: 6),
            pttBannerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            pttBannerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            actionRow.topAnchor.constraint(equalTo: pttBannerLabel.bottomAnchor, constant: 6),
            actionRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            actionRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            actionRow.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8),
            actionRow.heightAnchor.constraint(equalToConstant: 50)
        ])
    }

    private func wireLogic() {
        PiPManager.shared.setupPiP(with: pipSampleHostView, previewImageView: nil)
        SpeechManager.shared.isPiPActiveProvider = { PiPManager.shared.isPiPActive }
        NotificationCenter.default.addObserver(
            forName: .htTriggerVietnamesePttFromIntent,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.togglePiPVietnamesePtt()
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            if self.isRunning,
               SpeechManager.shared.inputMode == .broadcastInternal,
               SpeechManager.shared.isBroadcastRunning {
                self.wasBroadcastRunningWhenResignedActive = true
            }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                guard let self = self else { return }
                let droppedWhileAway = self.broadcastStoppedWhileInactive || self.wasBroadcastRunningWhenResignedActive
                self.broadcastStoppedWhileInactive = false
                self.wasBroadcastRunningWhenResignedActive = false
                guard droppedWhileAway,
                      self.isRunning,
                      SpeechManager.shared.inputMode == .broadcastInternal,
                      !SpeechManager.shared.isBroadcastRunning else { return }
                let now = CFAbsoluteTimeGetCurrent()
                guard (now - self.lastBroadcastAutoPromptTime) > 3.0 else { return }
                self.lastBroadcastAutoPromptTime = now
                self.triggerBroadcastPickerIfNeeded()
            }
        }
        PiPManager.shared.onPiPPlayPauseToggled = { [weak self] playing in
            guard let self = self else { return }
            guard self.isRunning else {
                PiPManager.shared.contentVC.updateVietnamesePttState(
                    isListening: false,
                    spokenText: nil,
                    translatedTarget: "⚠ Bấm 'CC Bật Live (PiP)' trong app trước!",
                    phoneticGuide: "Chạm ⤢ góc trên để mở nhanh app"
                )
                PiPManager.shared.setPlayingState(true, updateBannerPaused: false)
                return
            }
            if self.isPipCenterVietnamesePtt {
                self.togglePiPVietnamesePtt()
                PiPManager.shared.setPlayingState(!self.isPttHandsFree, updateBannerPaused: false)
                return
            }
            self.isPaused = !playing
            SpeechManager.shared.setPaused(self.isPaused)
            PiPManager.shared.setPlayingState(playing)
            self.refreshControlStripUI()
        }
        PiPManager.shared.onPiPSkipToggled = { [weak self] _ in
            guard let self = self else { return }
            guard SpeechManager.shared.inputMode == .broadcastInternal else { return }
            self.switchBroadcastToSpeakerA2DP()
        }
        PiPManager.shared.onPiPError = { [weak self] err in
            DispatchQueue.main.async {
                self?.pttBannerLabel.isHidden = false
                self?.pttBannerLabel.text = "⚠️ Lỗi PiP: \(err)"
            }
        }

        langButton.addTarget(self, action: #selector(onLangTapped), for: .touchUpInside)
        textTranslateButton.addTarget(self, action: #selector(onQuickTextTranslateTapped), for: .touchUpInside)
        vocabButton.addTarget(self, action: #selector(onVocabTapped), for: .touchUpInside)
        pronunPracticeButton.addTarget(self, action: #selector(onPronunPracticeHeaderTapped), for: .touchUpInside)
        apiKeyButton.addTarget(self, action: #selector(onApiKeyTapped), for: .touchUpInside)
        settingsButton.addTarget(self, action: #selector(onSettingsTapped), for: .touchUpInside)
        helpButton.addTarget(self, action: #selector(onHelpTapped), for: .touchUpInside)
        btnRefreshMic.addTarget(self, action: #selector(onRefreshMicTapped), for: .touchUpInside)
        audioModeSegment.addTarget(self, action: #selector(onAudioModeChanged), for: .valueChanged)
        displayModeSegment.addTarget(self, action: #selector(onDisplayModeChanged), for: .valueChanged)
        fontSlider.addTarget(self, action: #selector(onFontChanged), for: .valueChanged)
        historyFontSlider.addTarget(self, action: #selector(onHistoryFontChanged), for: .valueChanged)
        pipSizeSegment.addTarget(self, action: #selector(onPipSizeChanged), for: .valueChanged)
        pipWidthSlider.addTarget(self, action: #selector(onPipCustomSizeChanged), for: .valueChanged)
        pipHeightSlider.addTarget(self, action: #selector(onPipCustomSizeChanged), for: .valueChanged)
        opacitySlider.addTarget(self, action: #selector(onOpacityChanged), for: .valueChanged)
        pipOpacityPresets.addTarget(self, action: #selector(onOpacityPresetChanged), for: .valueChanged)

        btnTheme.addTarget(self, action: #selector(onThemeTapped), for: .touchUpInside)
        btnFilter.addTarget(self, action: #selector(onFilterTapped), for: .touchUpInside)
        btnHdAudio.addTarget(self, action: #selector(onHdAudioQuickToggleTapped), for: .touchUpInside)
        btnAutoSpeak.addTarget(self, action: #selector(onAutoSpeakTapped), for: .touchUpInside)
        hdAudioSwitch.addTarget(self, action: #selector(onHdAudioSwitchChanged), for: .valueChanged)
        btnPipAction.addTarget(self, action: #selector(onPipActionToggleTapped), for: .touchUpInside)
        pipQuickReplySwitch.addTarget(self, action: #selector(onPipQuickReplySwitchChanged), for: .valueChanged)
        autoCopySwitch.addTarget(self, action: #selector(onAutoCopySwitchChanged), for: .valueChanged)
        autoMuteRoomSwitch.addTarget(self, action: #selector(onAutoMuteRoomSwitchChanged), for: .valueChanged)
        btnPause.addTarget(self, action: #selector(onPauseTapped), for: .touchUpInside)
        btnCopyAll.addTarget(self, action: #selector(onCopyAllTapped), for: .touchUpInside)
        btnClear.addTarget(self, action: #selector(onClearTapped), for: .touchUpInside)

        // Long-press tooltips on all tool & feature buttons
        attachLongPressHelp(to: langButton, title: "Ngôn ngữ nghe", message: "Tác dụng: Chọn ngôn ngữ cần nghe để dịch sang tiếng Việt.\nCách dùng: Chạm để chọn tự động nhận diện (Auto) hoặc ngôn ngữ cụ thể (EN, ZH, JA, KO...).")
        attachLongPressHelp(to: textTranslateButton, title: "Dịch & Sửa câu nhanh", message: "Tác dụng: Gõ tiếng Việt dịch sang tiếng Anh tự nhiên, hoặc sửa câu tiếng Anh cho đúng giao tiếp.\nCách dùng: Chạm để mở, gõ câu rồi bấm dịch (app tự copy sẵn kết quả).")
        attachLongPressHelp(to: pronunPracticeButton, title: "Luyện phát âm tiếng Anh", message: "Tác dụng: Nghe mẫu chậm, đọc thử và chấm điểm phát âm từng từ.\nCách dùng: Chạm để mở khung luyện đọc, bấm nghe mẫu hoặc bấm mic để đọc.")
        attachLongPressHelp(to: vocabButton, title: "Sổ từ & Câu đã lưu", message: "Tác dụng: Xem lại từ vựng/câu đã lưu và làm bài tập ôn tập.\nCách dùng: Chạm để mở danh sách; trong bài nói bấm ⭐ để lưu/bỏ lưu.")
        attachLongPressHelp(to: settingsButton, title: "Cài đặt", message: "Tác dụng: Chỉnh nguồn âm thanh, giao diện PiP, công cụ nhanh, cỡ chữ và API Key.\nCách dùng: Chạm để mở bảng cài đặt.")
        attachLongPressHelp(to: toggleButton, title: "Bật / Dừng Live Caption", message: "Tác dụng: Bắt đầu hoặc dừng thu âm và hiển thị phụ đề nổi PiP.\nCách dùng: Chạm để bật/tắt; ở chế độ Nội Bộ Mọi App nhớ bấm thêm 'Bật Truyền Phát'.")
        attachLongPressHelp(to: btnHdAudio, title: "🎧 HD / 🎙️ Mic tôi", message: "Tác dụng: Chuyển giữa ưu tiên âm thanh Bluetooth HD tối đa (A2DP) và thu cả giọng bạn nói qua ReplayKit.\nCách dùng: Chọn '🎧 HD' khi nghe nhạc/phòng nói để trong nhất (tắt & bật lại Truyền phát); chọn '🎙️ Mic tôi' khi muốn app dịch cả lời bạn nói.")
        attachLongPressHelp(to: btnFilter, title: "🧹 Lọc từ đệm", message: "Tác dụng: Bật/tắt tự động lọc các từ ngập ngừng (uh, um, ah...).\nCách dùng: Chạm để bật (màu xanh) hoặc tắt (màu xám).")
        attachLongPressHelp(to: btnAutoSpeak, title: "🔊 Đọc mẫu tự động", message: "Tác dụng: Tự động đọc to câu tiếng Anh sau khi bạn nói Việt→Anh (chỉ khi tắt Live).\nCách dùng: Chạm để bật/tắt.")
        attachLongPressHelp(to: btnTheme, title: "🎨 Màu nền PiP", message: "Tác dụng: Đổi kiểu màu cho khung phụ đề nổi PiP.\nCách dùng: Chạm nhiều lần để chuyển lần lượt giữa các bộ màu.")
        attachLongPressHelp(to: btnPipAction, title: "Nút giữa trên PiP", message: "Tác dụng: Chọn chức năng cho nút giữa của khung PiP.\nCách dùng: Chạm để chuyển giữa '🎙 Việt' (nói Việt→Anh) và '⏸ Dừng' (tạm dừng nghe).")
        attachLongPressHelp(to: btnPause, title: "⏸ Tạm dừng / ▶ Tiếp tục", message: "Tác dụng: Tạm dừng hoặc tiếp tục nhận phụ đề khi đang bật Live.\nCách dùng: Chạm để tạm dừng/tiếp tục mà không cần tắt hẳn Truyền phát.")
        attachLongPressHelp(to: btnCopyAll, title: "📋 Sao chép hội thoại", message: "Tác dụng: Copy toàn bộ lịch sử hội thoại Anh + Việt vào bộ nhớ tạm.\nCách dùng: Chạm để sao chép rồi dán vào ghi chú/tin nhắn.")
        attachLongPressHelp(to: btnClear, title: "🗑 Xóa hội thoại", message: "Tác dụng: Xóa toàn bộ danh sách hội thoại đang hiển thị trên màn hình.\nCách dùng: Chạm để làm trống (không xóa các câu bạn đã lưu).")

        btnSpeakWord.addTarget(self, action: #selector(onSpeakWordTapped), for: .touchUpInside)
        btnCheckWordPronun.addTarget(self, action: #selector(onCheckWordPronunTapped), for: .touchUpInside)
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
        SpeechManager.shared.onBeforeTaskRenewal = { [weak self] in
            guard let self = self else { return }
            self.segmenter.commitPendingBeforeTaskRenewal(filterFillers: self.isFilterFillers)
        }
        SpeechManager.shared.onDetectedLanguageChanged = { [weak self] detectedLang in
            guard let self = self else { return }
            let badge = SpeechManager.shared.currentAutoBadge
            self.langButton.setTitle("\(badge) ▾", for: .normal)
            PiPManager.shared.contentVC.setSourceBadge(badge)
            PiPManager.shared.contentVC.showLanguageDetectedBanner(
                badge: SpeechManager.shared.extraDetectedBadge ?? detectedLang.shortBadge,
                nameVi: detectedLang.displayNameVi
            )
            if self.isRunning {
                self.pttBannerLabel.isHidden = false
                self.pttBannerLabel.text = "🌐 Tự nhận dạng: \(badge) (\(detectedLang.displayNameVi)) → Tiếng Việt"
            }
        }
        SpeechManager.shared.onRecognitionConfidence = { conf in
            PiPManager.shared.contentVC.setRecognitionConfidence(conf)
        }
        SelfSpeechMonitor.shared.onPartial = { [weak self] spoken in
            self?.handleSelfSpeechPartial(spoken: spoken)
        }
        SelfSpeechMonitor.shared.onFinal = { [weak self] spoken, segments in
            self?.handleSelfSpeechFinal(spoken: spoken, segments: segments)
        }
        SelfSpeechMonitor.shared.onStatusChanged = { [weak self] status in
            guard let self = self else { return }
            self.selfMicStatusLabel.text = status
            self.selfMicStatusLabel.isHidden = status.isEmpty
            if status.hasPrefix("⚠") {
                self.selfMicStatusLabel.textColor = HTTheme.coral
            } else if status.hasPrefix("✓") {
                self.selfMicStatusLabel.textColor = HTTheme.greenLive
            } else {
                self.selfMicStatusLabel.textColor = HTTheme.textMuted
            }
        }
        transcriptScroll.delegate = self
        scrollToLatestButton.addTarget(self, action: #selector(onScrollToLatestTapped), for: .touchUpInside)
        SpeechManager.shared.onSpeakerTurnPause = { [weak self] in
            self?.pendingTurnBreak = true
        }
        SpeechManager.shared.onRouteChanged = { [weak self] _ in
            self?.updateRouteIndicator()
        }
        SpeechManager.shared.onBroadcastStateChanged = { [weak self] active in
            guard let self = self else { return }
            self.updateRouteIndicator()
            if active {
                self.broadcastStoppedWhileInactive = false
                self.wasBroadcastRunningWhenResignedActive = false
                SelfSpeechMonitor.shared.start()
            } else {
                if self.isRunning,
                   SpeechManager.shared.inputMode == .broadcastInternal,
                   (UIApplication.shared.applicationState != .active || self.wasBroadcastRunningWhenResignedActive) {
                    self.broadcastStoppedWhileInactive = true
                }
                SelfSpeechMonitor.shared.stop()
            }
            if active {
                self.signalStatusLabel.text = "📡 Đã bật Truyền Phát! Đang tự chạy Live (PiP)..."
                self.signalStatusLabel.textColor = HTTheme.greenLive

                // Ensure input mode switches to Broadcast automatically whenever Start Broadcast is triggered
                if SpeechManager.shared.inputMode != .broadcastInternal {
                    UserDefaults.standard.set(AudioInputMode.broadcastInternal.rawValue, forKey: "audio_input_mode")
                    self.audioModeSegment.selectedSegmentIndex = AudioInputMode.broadcastInternal.rawValue
                    self.broadcastRow.isHidden = false
                    SpeechManager.shared.setInputMode(.broadcastInternal)
                    self.updateRouteIndicator()
                }

                if !self.isRunning {
                    self.onToggleLiveTapped()
                }
                // Retry PiP start after Apple's system Broadcast modal finishes dismissing (~1.2s)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) { [weak self] in
                    guard let self = self, self.isRunning else { return }
                    PiPManager.shared.startPiP()
                }
            }
        }
        SpeechManager.shared.onBroadcastDiagnostic = { [weak self] msg in
            guard let self = self else { return }
            self.signalStatusLabel.text = msg
            self.signalStatusLabel.textColor = msg.hasPrefix("⚠") ? HTTheme.coral : HTTheme.greenLive
            self.pttBannerLabel.isHidden = false
            self.pttBannerLabel.text = msg
            let concise = msg.count > 34 ? String(msg.prefix(32)) + "…" : msg
            PiPManager.shared.contentVC.updateRouteBadge(concise)
        }
        SpeechManager.shared.onBroadcastSilenceChanged = { [weak self] isSilent, msg in
            guard let self = self else { return }
            if isSilent, let msg = msg {
                self.signalStatusLabel.text = msg
                self.signalStatusLabel.textColor = HTTheme.coral
                PiPManager.shared.contentVC.setBroadcastAlert(msg)
                PiPManager.shared.setLinearPlayback(false)
            } else {
                PiPManager.shared.contentVC.setBroadcastAlert(nil)
                PiPManager.shared.setLinearPlayback(true)
                self.updateRouteIndicator()
            }
        }
        SpeechManager.shared.onVietnamesePttPartial = { [weak self] viText in
            guard let self = self else { return }
            self.latestViPttSpokenText = viText
            self.pttBannerLabel.isHidden = false
            self.pttBannerLabel.text = "🎙 Đang nghe: \"\(viText)\""
            PiPManager.shared.contentVC.updateVietnamesePttState(isListening: true, spokenText: viText, translatedTarget: nil)

            let trimmed = viText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if self.activeViPttTurnId == nil {
                self.activeViPttTurnId = self.appendTranscriptTurn(
                    english: "Đang dịch sang tiếng Anh...",
                    vietnamese: trimmed,
                    accentColor: HTTheme.greenLive,
                    speakerTag: "Bạn nói (Việt→Anh)",
                    sourceBadge: "🇻🇳⇄🇺🇸 EN"
                )
            } else if let tid = self.activeViPttTurnId {
                self.updateTranscriptTurnSourceAndTranslation(
                    turnId: tid,
                    sourceText: self.historyTurns.first(where: { $0.id == tid })?.english ?? "Đang dịch sang tiếng Anh...",
                    vietnamese: trimmed,
                    sourceBadge: "🇻🇳⇄🇺🇸 EN",
                    isDraft: true
                )
            }

            TranslationManager.shared.translateViToTargetDebounced(vietnameseText: trimmed) { [weak self] liveEn, livePh in
                guard let self = self, SpeechManager.shared.isVietnamesePttActive else { return }
                if let tid = self.activeViPttTurnId {
                    let sub = livePh.isEmpty ? trimmed : "🗣 \(livePh) • 🇻🇳 \(trimmed)"
                    self.updateTranscriptTurnSourceAndTranslation(
                        turnId: tid,
                        sourceText: liveEn,
                        vietnamese: sub,
                        sourceBadge: "🇻🇳⇄🇺🇸 EN",
                        copyableEnglish: liveEn,
                        isDraft: true
                    )
                }
                PiPManager.shared.contentVC.updateVietnamesePttState(
                    isListening: true,
                    spokenText: "\(trimmed) → \(liveEn)",
                    translatedTarget: nil
                )
            }
        }
        SpeechManager.shared.onVietnamesePttAutoFinish = { [weak self] in
            guard let self = self, self.isPttHandsFree else { return }
            self.finishVietnamesePttCapture()
        }
        SpeechManager.shared.onVietnamesePttError = { [weak self] errMsg in
            guard let self = self else { return }
            self.isPttHandsFree = false
            self.pttButton.setTitle(SpeechManager.shared.sourceLanguage.pttButtonTitle, for: .normal)
            self.pttButton.backgroundColor = HTTheme.elevated
            self.pttBannerLabel.isHidden = false
            self.pttBannerLabel.text = "⚠ \(errMsg)"
            PiPManager.shared.contentVC.updateVietnamesePttState(
                isListening: false,
                spokenText: nil,
                translatedTarget: "⚠ \(errMsg)",
                phoneticGuide: "Chạm ⤢ góc PiP để nói nhanh hoặc bật Loa ngoài"
            )
            PiPManager.shared.setPlayingState(true, updateBannerPaused: false)
        }
        SpeechManager.shared.onVietnamesePttRoomIsolationFallback = { [weak self] note in
            guard let self = self else { return }
            self.pttBannerLabel.isHidden = false
            self.pttBannerLabel.text = note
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
                self.signalStatusLabel.text = "📡 Thu nội bộ (\(packetCount) gói)"
                self.signalStatusLabel.textColor = HTTheme.greenLive
            } else {
                self.signalStatusLabel.text = level > 0.05 ? "🎤 Tín hiệu đang vào" : "🎤 Đang lắng nghe..."
                self.signalStatusLabel.textColor = HTTheme.skyCyan
            }
        }

        segmenter.onActiveClauseChanged = { [weak self] activeEn in
            guard let self = self else { return }
            let trimmed = activeEn.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                self.currentActiveEn = ""
                self.currentActiveVi = ""
                self.clearActiveEnDraftTurn()
                PiPManager.shared.contentVC.updateActiveCaption(english: "", vietnamese: "")
                return
            }

            self.currentActiveEn = activeEn
            let pendingVi: String
            if !self.currentActiveVi.isEmpty {
                pendingVi = self.currentActiveVi
            } else if self.displayMode != .originalOnly {
                pendingVi = SpeechManager.shared.sourceLanguage.isAuto
                    ? "⏳ (từ \(SpeechManager.shared.effectiveSourceLanguage.displayNameVi)) Đang dịch..."
                    : "⏳ Đang dịch..."
            } else {
                pendingVi = ""
            }

            if let tid = self.activeEnTurnId, self.historyTurns.contains(where: { $0.id == tid }) {
                self.updateTranscriptTurnSourceAndTranslation(
                    turnId: tid,
                    sourceText: activeEn,
                    vietnamese: pendingVi,
                    sourceBadge: SpeechManager.shared.currentAutoBadge,
                    isDraft: true
                )
            } else {
                self.enDraftGeneration += 1
                if self.pendingTurnBreak && !self.historyTurns.isEmpty { self.speakerParity.toggle() }
                self.pendingTurnBreak = false
                let accent = self.speakerParity ? HTTheme.amber : HTTheme.htBlue
                let speaker = self.speakerParity ? "Người nói B" : "Người nói A"
                self.activeEnTurnId = self.appendTranscriptTurn(
                    english: activeEn,
                    vietnamese: pendingVi,
                    accentColor: accent,
                    speakerTag: speaker,
                    isDraft: true,
                    animatedScroll: false
                )
            }

            PiPManager.shared.contentVC.updateActiveCaption(english: activeEn, vietnamese: pendingVi)

            if self.displayMode != .originalOnly {
                let expectedTurnId = self.activeEnTurnId
                let expectedGen = self.enDraftGeneration
                self.partialTranslationSeq += 1
                let expectedSeq = self.partialTranslationSeq
                TranslationManager.shared.translatePartialDebounced(text: activeEn) { [weak self] vi in
                    guard let self = self,
                          self.enDraftGeneration == expectedGen,
                          let tid = expectedTurnId,
                          self.activeEnTurnId == tid,
                          expectedSeq >= self.appliedPartialSeq else { return }
                    self.appliedPartialSeq = expectedSeq
                    self.currentActiveVi = vi
                    let latestEn = self.currentActiveEn.isEmpty ? activeEn : self.currentActiveEn
                    PiPManager.shared.contentVC.updateActiveCaption(english: latestEn, vietnamese: vi)
                    self.updateTranscriptTurnSourceAndTranslation(
                        turnId: tid,
                        sourceText: latestEn,
                        vietnamese: vi,
                        sourceBadge: SpeechManager.shared.currentAutoBadge,
                        isDraft: true
                    )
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
        let pipHint = isPipCenterVietnamesePtt ? " • ▶NóiViệt" : ""
        let badge: String
        if mode == .broadcastInternal {
            badge = (SpeechManager.shared.isBroadcastRunning ? "📡 Nội bộ • 🎧 \(route)" : "📡 Chờ Truyền phát • 🎧 \(route)") + pipHint
        } else {
            badge = "🎤 \(mode.title) • 🎧 \(route)" + pipHint
        }
        PiPManager.shared.contentVC.updateRouteBadge(badge)
    }

    private func refreshControlStripUI() {
        let hdOn = !SelfSpeechMonitor.isEnabled
        btnHdAudio.setTitle(hdOn ? "🎧 HD" : "🎙️ Mic tôi", for: .normal)
        btnHdAudio.setTitleColor(hdOn ? HTTheme.greenLive : HTTheme.amber, for: .normal)
        btnFilter.setTitle(isFilterFillers ? "🧹 Lọc" : "🧹 Tắt", for: .normal)
        btnFilter.setTitleColor(isFilterFillers ? HTTheme.skyCyan : HTTheme.textMuted, for: .normal)
        btnAutoSpeak.setTitle(isAutoSpeakPtt ? "🔊 Mẫu" : "🔇 Mẫu", for: .normal)
        btnAutoSpeak.setTitleColor(isAutoSpeakPtt ? HTTheme.greenLive : HTTheme.textMuted, for: .normal)
        btnPipAction.setTitle(isPipCenterVietnamesePtt ? "PiP:🎙Việt" : "PiP:⏸Dừng", for: .normal)
        btnPipAction.setTitleColor(isPipCenterVietnamesePtt ? HTTheme.greenLive : HTTheme.amber, for: .normal)
        btnPause.setTitle(isPaused ? "▶ Tiếp" : "⏸ Dừng", for: .normal)
        btnPause.setTitleColor(isPaused ? HTTheme.greenLive : HTTheme.textPrimary, for: .normal)
    }

    // MARK: - Actions

    @objc private func onAudioModeChanged() {
        let mode = AudioInputMode(rawValue: audioModeSegment.selectedSegmentIndex) ?? .speakerA2DP
        UserDefaults.standard.set(mode.rawValue, forKey: "audio_input_mode")
        broadcastRow.isHidden = (mode != .broadcastInternal)
        if mode != .broadcastInternal {
            PiPManager.shared.contentVC.setBroadcastAlert(nil)
            PiPManager.shared.setLinearPlayback(true)
        }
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

    private func switchBroadcastToSpeakerA2DP() {
        let mode = AudioInputMode.speakerA2DP
        audioModeSegment.selectedSegmentIndex = mode.rawValue
        UserDefaults.standard.set(mode.rawValue, forKey: "audio_input_mode")
        broadcastRow.isHidden = true
        PiPManager.shared.contentVC.setBroadcastAlert(nil)
        PiPManager.shared.setLinearPlayback(true)
        SpeechManager.shared.setInputMode(mode)
        updateRouteIndicator()
        signalStatusLabel.text = "✓ Đã chuyển sang Mic iPhone (A2DP) — hãy bật Loa ngoài"
        signalStatusLabel.textColor = HTTheme.greenLive
    }

    @objc private func onDisplayModeChanged() {
        let mode = CaptionDisplayMode(rawValue: displayModeSegment.selectedSegmentIndex) ?? .bilingual
        displayMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "caption_display_mode")
        PiPManager.shared.contentVC.setDisplayMode(mode)
        rebuildTranscriptCards()
    }

    @objc private func onLangTapped() {
        let sheet = UIAlertController(
            title: "Ngôn ngữ người nói",
            message: "Chọn 'Tự nhận dạng (Auto)' để app tự bắt ngôn ngữ, hoặc chọn cố định 1 thứ tiếng:",
            preferredStyle: .actionSheet
        )
        let current = SpeechManager.shared.sourceLanguage
        for lang in SourceLanguage.pickerOrder {
            let mark = (lang == current) ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: "\(mark)\(lang.shortBadge) — \(lang.displayNameVi)", style: .default) { [weak self] _ in
                self?.applySourceLanguage(lang)
            })
        }
        sheet.addAction(UIAlertAction(title: "⚙ Nhóm ngôn ngữ ưu tiên cho Auto...", style: .default) { [weak self] _ in
            self?.showAutoPoolSelector()
        })
        sheet.addAction(UIAlertAction(title: "Đóng", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = langButton
            pop.sourceRect = langButton.bounds
        }
        present(sheet, animated: true)
    }

    private func showAutoPoolSelector() {
        var selected = Set(SpeechManager.shared.autoDetectPool)
        func presentPoolMenu() {
            let alert = UIAlertController(
                title: "⚙ Nhóm ngôn ngữ cho chế độ Auto",
                message: "Bấm để bật/tắt ngôn ngữ trong nhóm dò nhanh miễn phí (hoặc dán Gemini API Key để tự nghe cả 8+ tiếng):",
                preferredStyle: .actionSheet
            )
            for lang in SourceLanguage.concreteLanguages {
                let mark = selected.contains(lang) ? "✅ " : "⬜ "
                alert.addAction(UIAlertAction(title: "\(mark)\(lang.shortBadge) \(lang.displayNameVi)", style: .default) { _ in
                    if selected.contains(lang), selected.count > 1 {
                        selected.remove(lang)
                    } else {
                        selected.insert(lang)
                    }
                    let ordered = SourceLanguage.concreteLanguages.filter { selected.contains($0) }
                    UserDefaults.standard.set(ordered.map { $0.rawValue }, forKey: "auto_detect_pool")
                    SpeechManager.shared.setAutoDetectPool(ordered)
                    presentPoolMenu()
                })
            }
            alert.addAction(UIAlertAction(title: "Xong", style: .cancel))
            if let pop = alert.popoverPresentationController {
                pop.sourceView = langButton
                pop.sourceRect = langButton.bounds
            }
            present(alert, animated: true)
        }
        presentPoolMenu()
    }

    private func applySourceLanguage(_ lang: SourceLanguage) {
        UserDefaults.standard.set(lang.rawValue, forKey: "source_lang")
        SpeechManager.shared.setSourceLanguage(lang)
        TranslationManager.shared.setSourceLanguage(lang)
        let badge = SpeechManager.shared.currentAutoBadge
        langButton.setTitle("\(badge) ▾", for: .normal)
        pttButton.setTitle(lang.pttButtonTitle, for: .normal)
        PiPManager.shared.contentVC.setSourceBadge(badge)
        updateRouteIndicator()
        pttBannerLabel.isHidden = false
        pttBannerLabel.text = lang.isAuto
            ? "🌐 Đã bật Tự nhận dạng (Auto) → Tiếng Việt (Nói Việt vẫn dịch sang Anh)"
            : "🌐 Đã chuyển sang dịch \(lang.displayNameVi) → Tiếng Việt"
    }

    @objc private func onQuickTextTranslateTapped() {
        let vc = QuickComposeViewController()
        vc.onInsertToTranscript = { [weak self] english, vietnamese, phonetic in
            guard let self = self else { return }
            let targetLang = SpeechManager.shared.sourceLanguage.pttTargetLanguage
            self.presentTranslatedReply(english, phonetic: phonetic, language: targetLang, viSpoken: vietnamese)
        }
        vc.onOpenPronunciation = { [weak self] english in
            self?.presentPronunciationSheet(target: english)
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.large(), .medium()]
            sheet.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }

    @objc private func onRefreshMicTapped() {
        guard isRunning else {
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "Hãy bấm 'CC Bật Live (PiP)' trước khi làm mới Mic!"
            return
        }
        SpeechManager.shared.restartRecognitionStream()
    }

    @objc private func onHelpTapped() {
        showBluetoothChecklist()
    }

    private func showBluetoothChecklist() {
        let msg = """
        Dùng phụ đề trực tiếp (PiP) trên MỌI ỨNG DỤNG (YouTube, TikTok, Safari, Facebook, Zoom, Discord, HelloTalk...):

        1️⃣ Mọi app video / họp / học ngoại ngữ (kể cả khi đeo tai nghe Bluetooth):
           • Mở ⚙️ Cài đặt → chọn 'Nội Bộ Mọi App' → bấm 'CC Bật Live (PiP)' → '📡 Bật Truyền Phát' → chuyển sang app bạn muốn xem/nghe.
        2️⃣ App chặn ghi âm DRM (Netflix, Apple TV+) hoặc khi mở loa ngoài:
           • Chọn 'Mic iPhone (A2DP)' để thu tiếng trực tiếp từ loa.
        3️⃣ Nói Việt → Anh + xem phiên âm NGAY TRÊN KHUNG PIP ở bất kỳ app nào:
           • Bấm nút giữa ▶ trên khung PiP (khi bật chip 'PiP:🎙Việt') → nói Tiếng Việt → ngừng 1.8s (hoặc bấm ▶ lần nữa).
           • Có thể chụm/phóng 2 ngón trực tiếp trên khung PiP để phóng to/thu nhỏ.
        """
        let alert = UIAlertController(title: "🎧 Hướng dẫn dùng cho Mọi App", message: msg, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Đã hiểu", style: .default))
        topPresenter().present(alert, animated: true)
    }

    @objc private func onThemeTapped() {
        themeIndex = (themeIndex + 1) % 5
        UserDefaults.standard.set(themeIndex, forKey: "pip_theme_idx")
        PiPManager.shared.contentVC.applyTheme(themeIndex)
    }

    @objc private func onFilterTapped() {
        isFilterFillers.toggle()
        UserDefaults.standard.set(isFilterFillers, forKey: "filter_fillers")
        refreshControlStripUI()
    }

    @objc private func onAutoSpeakTapped() {
        isAutoSpeakPtt.toggle()
        UserDefaults.standard.set(isAutoSpeakPtt, forKey: "auto_speak_ptt")
        refreshControlStripUI()
        pttBannerLabel.isHidden = false
        pttBannerLabel.text = isAutoSpeakPtt
            ? "🔊 Đã BẬT tự đọc mẫu tiếng nước ngoài vào tai nghe khi nói Việt→Anh"
            : "🔇 Đã TẮT tự đọc mẫu (chỉ hiện chữ & phiên âm)"
    }

    @objc private func onPipActionToggleTapped() {
        isPipCenterVietnamesePtt.toggle()
        UserDefaults.standard.set(isPipCenterVietnamesePtt, forKey: "pip_center_vi_ptt")
        refreshControlStripUI()
        updateRouteIndicator()
        pttBannerLabel.isHidden = false
        pttBannerLabel.text = isPipCenterVietnamesePtt
            ? "🎙 Bấm nút giữa ▶ trên PiP = Nói Việt→Anh + Hiện phát âm (dùng cho mọi app!)"
            : "⏸ Bấm nút giữa ▶ trên PiP = Tạm dừng / Tiếp tục phụ đề"
    }

    @objc private func onPipQuickReplySwitchChanged() {
        isShowPipQuickReply = pipQuickReplySwitch.isOn
        UserDefaults.standard.set(isShowPipQuickReply, forKey: "show_pip_quick_reply")
        PiPManager.shared.contentVC.setQuickReplyVisible(isShowPipQuickReply)
    }

    @objc private func onAutoCopySwitchChanged() {
        isAutoCopyViToEn = autoCopySwitch.isOn
        UserDefaults.standard.set(isAutoCopyViToEn, forKey: "auto_copy_vi_to_en")
    }

    @objc private func onHdAudioQuickToggleTapped() {
        applyHdAudioPriority(!SelfSpeechMonitor.isEnabled ? false : true)
    }

    @objc private func onHdAudioSwitchChanged() {
        applyHdAudioPriority(hdAudioSwitch.isOn)
    }

    private func applyHdAudioPriority(_ hdPriority: Bool) {
        let enableSelfMic = !hdPriority
        UserDefaults.standard.set(enableSelfMic, forKey: SelfSpeechMonitor.enabledKey)
        hdAudioSwitch.isOn = hdPriority
        broadcastPicker.showsMicrophoneButton = enableSelfMic
        if enableSelfMic {
            if isRunning && SpeechManager.shared.inputMode == .broadcastInternal {
                SelfSpeechMonitor.shared.start()
            }
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "🎙️ Đã bật Thu giọng tôi — bật Micro trong cửa sổ Truyền phát (lưu ý iOS có thể hạ Bluetooth về HFP)."
        } else {
            SelfSpeechMonitor.shared.stop()
            selfMicStatusLabel.isHidden = true
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "🎧 Đã bật Ưu tiên Âm thanh HD — tắt & bật lại Truyền phát (Micro OFF) để tai nghe Bluetooth trong veo tối đa."
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        refreshControlStripUI()
    }

    @objc private func onAutoMuteRoomSwitchChanged() {
        isAutoMuteRoomOnViPtt = autoMuteRoomSwitch.isOn
        UserDefaults.standard.set(isAutoMuteRoomOnViPtt, forKey: "auto_mute_room_on_vi_ptt")
        SpeechManager.shared.autoMuteRoomOnVietnamesePtt = isAutoMuteRoomOnViPtt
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
        isTranscriptPinnedToTop = true
        scrollToLatestButton.isHidden = true
        rebuildTranscriptCards()
        PiPManager.shared.contentVC.resetDisplay()
        TranslationManager.shared.resetConversationMemory()
        wordTooltipBar.isHidden = true
    }

    @objc private func onVocabTapped() {
        let vc = UINavigationController(rootViewController: VocabularyViewController())
        vc.navigationBar.barStyle = .black
        vc.navigationBar.tintColor = .white
        present(vc, animated: true)
    }

    // MARK: - Word Tap Lookup (Transcript Cards)

    private func speakWordSlowly(_ word: String, languageHint: SourceLanguage? = nil) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if ttsSynth.isSpeaking {
            ttsSynth.stopSpeaking(at: .immediate)
        }
        let detected = languageHint
            ?? (SpeechManager.shared.sourceLanguage.isAuto
                ? (AutoLanguageDetector.detectScriptSignal(in: clean)?.language ?? SpeechManager.shared.effectiveSourceLanguage)
                : SpeechManager.shared.sourceLanguage)
        let utter = AVSpeechUtterance(string: clean)
        utter.voice = AVSpeechSynthesisVoice(language: detected.speechLocaleId)
        utter.rate = 0.45
        utter.volume = 1.0
        SpeechManager.shared.prepareAudioSessionForSamplePlayback()
        ttsSynth.speak(utter)
    }

    func onWordTapped(_ rawWord: String) {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'-"))
        let cleaned = rawWord.unicodeScalars.filter { allowed.contains($0) }.map(String.init).joined()
        let activeLang = SpeechManager.shared.effectiveSourceLanguage
        let scriptLang = AutoLanguageDetector.detectScriptSignal(in: cleaned)?.language
        let lang = scriptLang ?? activeLang
        let minLen = (lang == .english || lang == .french || lang == .german || lang == .spanish) ? 2 : 1
        guard cleaned.count >= minLen else { return }

        let instantPhonetic = (lang == .english)
            ? PhoneticHelper.shared.formatPronunciation(targetText: cleaned, language: lang, remoteTransliteration: nil)
            : ""

        selectedWord = cleaned
        selectedWordVi = "..."
        selectedWordPhonetic = instantPhonetic
        wordTooltipBar.isHidden = false
        wordTooltipLabel.text = instantPhonetic.isEmpty
            ? "📖 \(cleaned)\n🇻🇳 đang dịch..."
            : "📖 \(cleaned) • 🗣 \(instantPhonetic)\n🇻🇳 đang dịch..."

        PiPManager.shared.contentVC.updateWordLookupState(
            word: cleaned,
            phonetic: instantPhonetic,
            meaning: "đang dịch..."
        )
        speakWordSlowly(cleaned, languageHint: lang)

        TranslationManager.shared.translateWordWithPhonetic(word: cleaned, hintLanguage: SpeechManager.shared.sourceLanguage.isAuto ? scriptLang : lang) { [weak self] vi, phonetic in
            guard let self = self, self.selectedWord == cleaned else { return }
            self.selectedWordVi = vi
            self.selectedWordPhonetic = phonetic
            self.wordTooltipLabel.text = phonetic.isEmpty
                ? "📖 \(cleaned)\n🇻🇳 \(vi)"
                : "📖 \(cleaned) • 🗣 \(phonetic)\n🇻🇳 \(vi)"
            PiPManager.shared.contentVC.updateWordLookupState(
                word: cleaned,
                phonetic: phonetic,
                meaning: vi
            )
        }
    }

    @objc private func onSpeakWordTapped() {
        speakWordSlowly(selectedWord)
    }

    @objc private func onCheckWordPronunTapped() {
        let target = selectedWord.trimmingCharacters(in: .whitespacesAndNewlines)
        presentPronunciationSheet(target: target)
    }

    @objc private func onPronunPracticeHeaderTapped() {
        let latestEn = historyTurns.last?.english ?? (currentActiveEn.isEmpty ? "How are you doing today?" : currentActiveEn)
        presentPronunciationSheet(target: latestEn)
    }

    private func presentPronunciationSheet(target: String) {
        let clean = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let sheet = PronunciationPracticeViewController(initialTarget: clean)
        sheet.overrideUserInterfaceStyle = overrideUserInterfaceStyle
        if let sp = sheet.sheetPresentationController {
            sp.detents = [.medium(), .large()]
            sp.prefersGrabberVisible = true
        }
        present(sheet, animated: true)
    }

    private func saveTranscriptSentence(english: String, vietnamese: String) {
        let cleanEn = english.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEn.isEmpty else { return }
        if SavedSentenceStore.shared.contains(english: cleanEn) {
            SavedSentenceStore.shared.delete(english: cleanEn)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "🗑 Đã bỏ lưu câu: \"\(cleanEn)\""
            return
        }
        SavedSentenceStore.shared.saveEnsuringVietnamese(english: cleanEn, vietnamese: vietnamese)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        pttBannerLabel.isHidden = false
        pttBannerLabel.text = "★ Đã lưu câu vào Sổ Câu: \"\(cleanEn)\""
    }

    @objc private func onSaveWordTapped() {
        guard !selectedWord.isEmpty else { return }
        let meaningToSave = selectedWordPhonetic.isEmpty
            ? selectedWordVi
            : "\(selectedWordVi) [\(selectedWordPhonetic)]"
        VocabularyStore.shared.save(english: selectedWord, vietnamese: meaningToSave)
        pttBannerLabel.isHidden = false
        pttBannerLabel.text = "★ Đã lưu vào Sổ Từ Vựng: \(selectedWord) -> \(meaningToSave)"
    }

    @objc private func onCloseTooltipTapped() {
        wordTooltipBar.isHidden = true
        PiPManager.shared.contentVC.updateWordLookupState(word: nil, phonetic: nil, meaning: nil)
    }

    // MARK: - HelloTalk Voice Room Transcript Cards

    private struct TranscriptAnchor {
        let card: TranscriptCardView
        let offsetFromViewportTop: CGFloat
    }

    private func commitFinalSentence(_ finalEn: String) {
        enDraftGeneration += 1
        let previewVi = (displayMode != .originalOnly) ? (currentActiveVi.isEmpty ? "..." : currentActiveVi) : ""
        let turnId: UUID
        if let tid = activeEnTurnId, historyTurns.contains(where: { $0.id == tid }) {
            activeEnTurnId = nil
            turnId = tid
            updateTranscriptTurnSourceAndTranslation(
                turnId: tid,
                sourceText: finalEn,
                vietnamese: previewVi,
                sourceBadge: SpeechManager.shared.currentAutoBadge,
                isDraft: false
            )
        } else {
            if pendingTurnBreak && !historyTurns.isEmpty { speakerParity.toggle() }
            pendingTurnBreak = false
            let accent = speakerParity ? HTTheme.amber : HTTheme.htBlue
            let speaker = speakerParity ? "Người nói B" : "Người nói A"
            turnId = appendTranscriptTurn(english: finalEn, vietnamese: previewVi, accentColor: accent, speakerTag: speaker)
        }

        PiPManager.shared.contentVC.pushCommittedSentence(
            english: finalEn,
            vietnamese: previewVi,
            previousEn: lastCommittedEn,
            previousVi: lastCommittedVi
        )
        lastCommittedEn = finalEn
        currentActiveEn = ""
        currentActiveVi = ""

        let geminiKey = UserDefaults.standard.string(forKey: "gemini_api_key")
        let recentCtx = historyTurns.dropLast().suffix(3).map { $0.english }
        QuickReplyGenerator.shared.generateReplies(
            for: finalEn,
            recentContext: recentCtx,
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

        if displayMode != .originalOnly {
            let idx = historyTurns.count - 1
            let prevCtx = idx > 0 ? historyTurns[idx - 1].english : nil
            TranslationManager.shared.translateFinal(
                text: finalEn,
                contextSentence: prevCtx,
                geminiApiKey: geminiKey,
                onDetectedLanguage: { detLang in
                    let wc = AutoLanguageDetector.wordCount(of: finalEn)
                    SpeechManager.shared.applyExternalDetectedLanguage(detLang, confidence: 0.85, phraseWordCount: wc)
                },
                onPolish: { [weak self] polishedVi in
                    guard let self = self else { return }
                    if self.lastCommittedEn == finalEn { self.lastCommittedVi = polishedVi }
                    self.updateTranscriptTurnTranslation(turnId: turnId, vietnamese: polishedVi)
                    PiPManager.shared.contentVC.updateCommittedTranslation(english: finalEn, vietnamese: polishedVi)
                },
                completion: { [weak self] vi in
                    guard let self = self else { return }
                    if self.lastCommittedEn == finalEn { self.lastCommittedVi = vi }
                    self.updateTranscriptTurnTranslation(turnId: turnId, vietnamese: vi)
                    PiPManager.shared.contentVC.updateCommittedTranslation(english: finalEn, vietnamese: vi)
                }
            )
        }

        // Tier-2 Audio Auto-ID: uses ultra-fast Groq Whisper (99+ languages) or Gemini Flash Audio when key is configured.
        let groqKey = UserDefaults.standard.string(forKey: "groq_api_key")
        let hasTier2Key = ((groqKey?.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0) > 15) ||
                          ((geminiKey?.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0) > 15)
        if SpeechManager.shared.sourceLanguage.isAuto,
           hasTier2Key,
           let wav = SpeechManager.shared.consumeUtteranceWavForAutoID() {
            TranslationManager.shared.recognizeAndTranslateAudioTier2(
                wavData: wav,
                poolLanguages: SpeechManager.shared.autoDetectPool,
                groqApiKey: groqKey,
                geminiApiKey: geminiKey
            ) { [weak self] result in
                guard let self = self, let res = result else { return }
                let wc = AutoLanguageDetector.wordCount(of: res.transcript)
                if let knownLang = res.language {
                    SpeechManager.shared.applyExternalDetectedLanguage(knownLang, confidence: 0.96, phraseWordCount: wc)
                } else {
                    SpeechManager.shared.applyExternalDynamicBadge(res.badge)
                }
                self.updateTranscriptTurnSourceAndTranslation(
                    turnId: turnId,
                    sourceText: res.transcript,
                    vietnamese: res.vietnamese,
                    sourceBadge: res.badge
                )
                PiPManager.shared.contentVC.updateCommittedSentenceAndTranslation(
                    oldOriginal: finalEn,
                    newOriginal: res.transcript,
                    newVietnamese: res.vietnamese
                )
                if self.lastCommittedEn == finalEn {
                    self.lastCommittedEn = res.transcript
                    self.lastCommittedVi = res.vietnamese
                }
            }
        }
    }

    @discardableResult
    private func clearActiveEnDraftTurn() {
        enDraftGeneration += 1
        guard let tid = activeEnTurnId else { return }
        activeEnTurnId = nil
        if let idx = historyTurns.firstIndex(where: { $0.id == tid && $0.isDraft }) {
            historyTurns.remove(at: idx)
            if let card = cardViewsByTurnId.removeValue(forKey: tid) {
                transcriptStack.removeArrangedSubview(card)
                card.removeFromSuperview()
            }
        }
    }

    func appendTranscriptTurn(
        english: String,
        vietnamese: String,
        accentColor: UIColor = HTTheme.htBlue,
        speakerTag: String = "Người nói A",
        sourceBadge: String? = nil,
        copyableEnglish: String? = nil,
        isDraft: Bool = false,
        animatedScroll: Bool = true
    ) -> UUID {
        let anchor = isTranscriptPinnedToTop ? nil : captureTranscriptAnchor()

        let badge = sourceBadge ?? SpeechManager.shared.currentAutoBadge
        var turn = TranscriptTurn(english: english, vietnamese: vietnamese, accentColor: accentColor, speakerTag: speakerTag)
        turn.sourceBadge = badge
        turn.copyableEnglish = copyableEnglish
        turn.isDraft = isDraft
        historyTurns.append(turn)

        var nextAnchor = anchor
        if historyTurns.count > 60 {
            let evicted = historyTurns.removeFirst()
            if let evictedCard = cardViewsByTurnId.removeValue(forKey: evicted.id) {
                if anchor?.card === evictedCard,
                   let fallbackCard = transcriptStack.arrangedSubviews.dropLast().last as? TranscriptCardView {
                    let frameInScroll = fallbackCard.convert(fallbackCard.bounds, to: transcriptScroll)
                    let viewportTop = transcriptScroll.contentOffset.y + transcriptScroll.adjustedContentInset.top
                    nextAnchor = TranscriptAnchor(card: fallbackCard, offsetFromViewportTop: frameInScroll.minY - viewportTop)
                }
                transcriptStack.removeArrangedSubview(evictedCard)
                evictedCard.removeFromSuperview()
            }
        }

        let card = TranscriptCardView(
            turn: turn,
            displayMode: displayMode,
            sourceBadge: turn.sourceBadge,
            onWordTapTarget: self,
            onWordTapAction: #selector(handleTranscriptWordTap(_:)),
            onCopiedEnglish: { [weak self] copied in
                self?.pttBannerLabel.isHidden = false
                self?.pttBannerLabel.text = "📋 Đã copy: \"\(copied)\""
            },
            onPracticeEnglish: { [weak self] sentence in
                self?.presentPronunciationSheet(target: sentence)
            },
            onSaveSentence: { [weak self] en, vi in
                self?.saveTranscriptSentence(english: en, vietnamese: vi)
            }
        )
        cardViewsByTurnId[turn.id] = card
        transcriptStack.insertArrangedSubview(card, at: 0)

        UIView.performWithoutAnimation {
            view.layoutIfNeeded()
            transcriptScroll.layoutIfNeeded()
        }

        if isTranscriptPinnedToTop {
            scrollTranscriptToTop(animated: animatedScroll)
            scrollToLatestButton.isHidden = true
        } else {
            restoreTranscriptAnchor(nextAnchor)
            scrollToLatestButton.isHidden = false
        }
        return turn.id
    }

    func updateTranscriptTurnTranslation(turnId: UUID, vietnamese: String) {
        guard let idx = historyTurns.firstIndex(where: { $0.id == turnId }) else { return }
        historyTurns[idx].vietnamese = vietnamese
        historyTurns[idx].isDraft = false
        guard let card = cardViewsByTurnId[turnId] else { return }

        let anchor = isTranscriptPinnedToTop ? nil : captureTranscriptAnchor()
        UIView.performWithoutAnimation {
            card.updateVietnamese(vietnamese)
            view.layoutIfNeeded()
            transcriptScroll.layoutIfNeeded()
        }

        if isTranscriptPinnedToTop {
            scrollTranscriptToTop(animated: false)
            scrollToLatestButton.isHidden = true
        } else {
            restoreTranscriptAnchor(anchor)
            scrollToLatestButton.isHidden = false
        }
    }

    func updateTranscriptTurnSourceAndTranslation(
        turnId: UUID,
        sourceText: String,
        vietnamese: String,
        sourceBadge: String,
        copyableEnglish: String? = nil,
        isDraft: Bool = false
    ) {
        guard let idx = historyTurns.firstIndex(where: { $0.id == turnId }) else { return }
        historyTurns[idx].english = sourceText
        historyTurns[idx].vietnamese = vietnamese
        historyTurns[idx].sourceBadge = sourceBadge
        historyTurns[idx].isDraft = isDraft
        if let ce = copyableEnglish {
            historyTurns[idx].copyableEnglish = ce
        }
        guard let card = cardViewsByTurnId[turnId] else { return }

        let anchor = isTranscriptPinnedToTop ? nil : captureTranscriptAnchor()
        UIView.performWithoutAnimation {
            card.updateSourceAndTranslation(
                sourceText: sourceText,
                vietnamese: vietnamese,
                sourceBadge: sourceBadge,
                copyableEnglish: copyableEnglish,
                isDraft: isDraft
            )
            view.layoutIfNeeded()
            transcriptScroll.layoutIfNeeded()
        }

        if isTranscriptPinnedToTop {
            scrollTranscriptToTop(animated: false)
            scrollToLatestButton.isHidden = true
        } else {
            restoreTranscriptAnchor(anchor)
            scrollToLatestButton.isHidden = false
        }
    }

    private func rebuildTranscriptCards() {
        let priorAnchor = isTranscriptPinnedToTop ? nil : captureTranscriptAnchor()
        let anchorTurnId = priorAnchor?.card.turnId
        let anchorOffsetY = priorAnchor?.offsetFromViewportTop ?? 0

        UIView.performWithoutAnimation {
            cardViewsByTurnId.removeAll()
            transcriptStack.arrangedSubviews.forEach {
                transcriptStack.removeArrangedSubview($0)
                $0.removeFromSuperview()
            }
            for turn in historyTurns.reversed() {
                let card = TranscriptCardView(
                    turn: turn,
                    displayMode: displayMode,
                    sourceBadge: turn.sourceBadge,
                    onWordTapTarget: self,
                    onWordTapAction: #selector(handleTranscriptWordTap(_:)),
                    onCopiedEnglish: { [weak self] copied in
                        self?.pttBannerLabel.isHidden = false
                        self?.pttBannerLabel.text = "📋 Đã copy: \"\(copied)\""
                    },
                    onPracticeEnglish: { [weak self] sentence in
                        self?.presentPronunciationSheet(target: sentence)
                    },
                    onSaveSentence: { [weak self] en, vi in
                        self?.saveTranscriptSentence(english: en, vietnamese: vi)
                    }
                )
                cardViewsByTurnId[turn.id] = card
                transcriptStack.addArrangedSubview(card)
            }
            view.layoutIfNeeded()
            transcriptScroll.layoutIfNeeded()
        }

        if isTranscriptPinnedToTop {
            scrollTranscriptToTop(animated: false)
            scrollToLatestButton.isHidden = true
        } else if let aid = anchorTurnId, let card = cardViewsByTurnId[aid] {
            restoreTranscriptAnchor(TranscriptAnchor(card: card, offsetFromViewportTop: anchorOffsetY))
            scrollToLatestButton.isHidden = false
        }
    }

    private func captureTranscriptAnchor() -> TranscriptAnchor? {
        let sv = transcriptScroll
        let viewportTop = sv.contentOffset.y + sv.adjustedContentInset.top
        for subview in transcriptStack.arrangedSubviews {
            guard let card = subview as? TranscriptCardView else { continue }
            let frameInScroll = card.convert(card.bounds, to: sv)
            if frameInScroll.maxY > viewportTop + 1 {
                return TranscriptAnchor(card: card, offsetFromViewportTop: frameInScroll.minY - viewportTop)
            }
        }
        return nil
    }

    private func restoreTranscriptAnchor(_ anchor: TranscriptAnchor?) {
        guard let anchor = anchor, anchor.card.superview != nil else { return }
        let sv = transcriptScroll
        let frameInScroll = anchor.card.convert(anchor.card.bounds, to: sv)
        let targetY = frameInScroll.minY - anchor.offsetFromViewportTop - sv.adjustedContentInset.top
        let clampedY = min(max(0, targetY), transcriptMaxOffsetY)
        applyTranscriptContentOffset(CGPoint(x: 0, y: clampedY), animated: false)
    }

    private func scrollTranscriptToTop(animated: Bool) {
        applyTranscriptContentOffset(CGPoint(x: 0, y: 0), animated: animated)
    }

    private func applyTranscriptContentOffset(_ offset: CGPoint, animated: Bool) {
        isProgrammaticTranscriptScroll = true
        transcriptScroll.setContentOffset(offset, animated: animated)
        if !animated {
            isProgrammaticTranscriptScroll = false
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.isProgrammaticTranscriptScroll = false
            }
        }
    }

    /// Simulates user scrolling transcript programmatically in unit tests using exact top-snap rules.
    func simulateUserScrollTranscript(toOffsetY y: CGFloat) {
        let clampedY = min(max(0, y), transcriptMaxOffsetY)
        transcriptScroll.setContentOffset(CGPoint(x: 0, y: clampedY), animated: false)
        if transcriptMaxOffsetY <= topSnapThreshold || clampedY <= topSnapThreshold {
            isTranscriptPinnedToTop = true
            scrollToLatestButton.isHidden = true
        } else {
            isTranscriptPinnedToTop = false
            scrollToLatestButton.isHidden = false
        }
    }

    @objc func onScrollToLatestTapped() {
        isTranscriptPinnedToTop = true
        scrollToLatestButton.isHidden = true
        scrollTranscriptToTop(animated: true)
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
            btn.backgroundColor = HTTheme.surface
            btn.layer.cornerRadius = 10
            btn.layer.borderWidth = 1
            btn.layer.borderColor = HTTheme.border.cgColor
            btn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
            btn.setTitle("🔊 \(reply.english)\n\(reply.vietnamese)", for: .normal)
            btn.setTitleColor(HTTheme.amber, for: .normal)
            btn.titleLabel?.numberOfLines = 2
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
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
        utter.volume = 1.0
        SpeechManager.shared.prepareAudioSessionForSamplePlayback()
        ttsSynth.speak(utter)
    }

    @objc private func onFontChanged() {
        fontSizePt = CGFloat(round(fontSlider.value))
        fontLabel.text = "Chữ: \(Int(fontSizePt))pt"
        UserDefaults.standard.set(Double(fontSizePt), forKey: "pip_font_pt")
        PiPManager.shared.contentVC.applyFontSize(fontSizePt)
    }

    @objc private func onHistoryFontChanged() {
        historyFontSizePt = CGFloat(round(historyFontSlider.value))
        historyFontLabel.text = "Dòng dưới: \(Int(historyFontSizePt))pt"
        UserDefaults.standard.set(Double(historyFontSizePt), forKey: "pip_history_font_pt")
        PiPManager.shared.contentVC.applyHistoryFontSize(historyFontSizePt)
    }

    @objc private func onPipSizeChanged() {
        pipSizePreset = pipSizeSegment.selectedSegmentIndex
        UserDefaults.standard.set(pipSizePreset, forKey: "pip_size_preset")
        if pipSizePreset == 3 {
            let custom = PiPCaptionContentViewController.clampCustomSize(CGSize(width: pipCustomWidth, height: pipCustomHeight))
            PiPManager.shared.contentVC.applyCustomSize(custom)
        } else {
            let presetSize = PiPCaptionContentViewController.sizeForPreset(pipSizePreset)
            pipCustomWidth = presetSize.width
            pipCustomHeight = presetSize.height
            pipWidthSlider.value = Float(pipCustomWidth)
            pipHeightSlider.value = Float(pipCustomHeight)
            pipWidthLabel.text = "Rộng:\(Int(pipCustomWidth))"
            pipHeightLabel.text = "Cao:\(Int(pipCustomHeight))"
            PiPManager.shared.contentVC.applySizePreset(pipSizePreset)
        }
    }

    @objc private func onPipCustomSizeChanged() {
        let raw = CGSize(width: CGFloat(pipWidthSlider.value), height: CGFloat(pipHeightSlider.value))
        let clamped = PiPCaptionContentViewController.clampCustomSize(raw)
        pipCustomWidth = clamped.width
        pipCustomHeight = clamped.height
        pipWidthLabel.text = "Rộng:\(Int(pipCustomWidth))"
        pipHeightLabel.text = "Cao:\(Int(pipCustomHeight))"
        pipSizePreset = 3
        pipSizeSegment.selectedSegmentIndex = 3
        let ud = UserDefaults.standard
        ud.set(3, forKey: "pip_size_preset")
        ud.set(Double(pipCustomWidth), forKey: "pip_custom_w")
        ud.set(Double(pipCustomHeight), forKey: "pip_custom_h")
        PiPManager.shared.contentVC.applyCustomSize(clamped)
    }

    @objc private func onOpacityChanged() {
        pipOpacity = PiPCaptionContentViewController.clampOpacity(CGFloat(opacitySlider.value))
        opacityLabel.text = "Nền: \(Int(round(pipOpacity * 100)))%"
        pipOpacityPresets.selectedSegmentIndex = UISegmentedControl.noSegment
        UserDefaults.standard.set(Double(pipOpacity), forKey: "pip_opacity")
        PiPManager.shared.contentVC.applyOpacity(pipOpacity)
    }

    @objc private func onOpacityPresetChanged() {
        let presets: [CGFloat] = [0.0, 0.35, 0.65, 0.90]
        let idx = pipOpacityPresets.selectedSegmentIndex
        guard idx >= 0 && idx < presets.count else { return }
        pipOpacity = presets[idx]
        opacitySlider.value = Float(pipOpacity)
        opacityLabel.text = "Nền: \(Int(round(pipOpacity * 100)))%"
        UserDefaults.standard.set(Double(pipOpacity), forKey: "pip_opacity")
        PiPManager.shared.contentVC.applyOpacity(pipOpacity)
    }

    private func topPresenter() -> UIViewController {
        var vc: UIViewController = self
        while let next = vc.presentedViewController, !next.isBeingDismissed {
            vc = next
        }
        return vc
    }

    @objc private func onApiKeyTapped() {
        let alert = UIAlertController(
            title: "API Key AI (Tùy chọn miễn phí)",
            message: "Ô 1: Gemini Key (tinh chỉnh ngữ cảnh + nghe audio).\nÔ 2: Groq Key (Whisper siêu nhanh ~0.4s tự nhận 99+ thứ tiếng).",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "Gemini Key (AIza...)"
            tf.text = UserDefaults.standard.string(forKey: "gemini_api_key")
            tf.clearButtonMode = .whileEditing
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
        }
        alert.addTextField { tf in
            tf.placeholder = "Groq Whisper Key (gsk_...)"
            tf.text = UserDefaults.standard.string(forKey: "groq_api_key")
            tf.clearButtonMode = .whileEditing
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Lưu", style: .default) { [weak self] _ in
            let gemini = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let groq = (alert.textFields?.count ?? 0) > 1
                ? (alert.textFields?[1].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
                : ""
            UserDefaults.standard.set(gemini, forKey: "gemini_api_key")
            UserDefaults.standard.set(groq, forKey: "groq_api_key")
            self?.apiKeyButton.setTitle(gemini.isEmpty ? "🔑 Dán API Key" : "🔑 API Key (Đã lưu)", for: .normal)
        })
        alert.addAction(UIAlertAction(title: "Hủy", style: .cancel))
        topPresenter().present(alert, animated: true)
    }

    private func autoStartLiveAndBroadcastIfNeeded() {
        if !isRunning {
            startLiveSession { [weak self] started in
                guard started else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    self?.triggerBroadcastPickerIfNeeded()
                }
            }
        } else {
            triggerBroadcastPickerIfNeeded()
        }
    }

    private func triggerBroadcastPickerIfNeeded() {
        guard SpeechManager.shared.inputMode == .broadcastInternal,
              !SpeechManager.shared.isBroadcastRunning else { return }
        for subview in broadcastPicker.subviews {
            if let btn = subview as? UIButton {
                btn.sendActions(for: .touchUpInside)
                break
            }
        }
    }

    /// Live partial English spoken by the user (ReplayKit .audioMic):
    /// immediately shows EN + live VI translation on both PiP and Transcript.
    private func handleSelfSpeechPartial(spoken: String) {
        let clean = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if clean != lastSelfPartialText {
            lastSelfPartialText = clean
        }
        let turnId: UUID
        if let existing = activeSelfSpeechTurnId {
            turnId = existing
            updateTranscriptTurnSourceAndTranslation(
                turnId: existing,
                sourceText: clean,
                vietnamese: lastSelfPartialVi.isEmpty ? "⏳ Đang dịch..." : "🇻🇳 \(lastSelfPartialVi)",
                sourceBadge: "🇺🇸 EN",
                copyableEnglish: clean
            )
        } else {
            turnId = appendTranscriptTurn(
                english: clean,
                vietnamese: "⏳ Đang dịch...",
                accentColor: HTTheme.greenLive,
                speakerTag: "🗣️ Bạn"
            )
            activeSelfSpeechTurnId = turnId
        }
        PiPManager.shared.contentVC.updateSelfSpeechCheck(
            spoken: clean,
            unclearWords: [],
            suggestion: nil,
            isLive: true,
            translation: lastSelfPartialVi
        )

        let now = CFAbsoluteTimeGetCurrent()
        guard (now - lastSelfPartialTranslateTime) >= 0.35 else { return }
        lastSelfPartialTranslateTime = now
        let requestedText = clean
        TranslationManager.shared.translateEnglishToVietnamese(requestedText) { [weak self] vi in
            guard let self = self,
                  self.activeSelfSpeechTurnId == turnId,
                  let vi = vi?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !vi.isEmpty else { return }
            self.lastSelfPartialVi = vi
            PiPManager.shared.contentVC.updateSelfSpeechCheck(
                spoken: self.lastSelfPartialText,
                unclearWords: [],
                suggestion: nil,
                isLive: true,
                translation: vi
            )
            self.updateTranscriptTurnSourceAndTranslation(
                turnId: turnId,
                sourceText: self.lastSelfPartialText,
                vietnamese: "🇻🇳 \(vi)",
                sourceBadge: "🇺🇸 EN",
                copyableEnglish: self.lastSelfPartialText
            )
        }
    }

    /// User's own sentence spoken in the voice room (ReplayKit Micro ON):
    /// translates immediately to Vietnamese + flags unclear words + suggests a better sentence.
    private func handleSelfSpeechFinal(spoken: String, segments: [PronunciationEvaluator.SpokenWordSegment]) {
        let unclear = SelfSpeechMonitor.unclearWords(in: segments)
        let note = unclear.isEmpty
            ? "✅ Phát âm rõ"
            : "⚠️ Máy nghe chưa rõ: " + unclear.joined(separator: ", ")
        let cachedVi = lastSelfPartialVi
        let turnId: UUID
        if let existing = activeSelfSpeechTurnId {
            turnId = existing
            let initialLines = cachedVi.isEmpty ? [note] : ["🇻🇳 \(cachedVi)", note]
            updateTranscriptTurnSourceAndTranslation(
                turnId: existing,
                sourceText: spoken,
                vietnamese: initialLines.joined(separator: "\n"),
                sourceBadge: "🇺🇸 EN",
                copyableEnglish: spoken
            )
        } else {
            let initialLines = cachedVi.isEmpty ? [note] : ["🇻🇳 \(cachedVi)", note]
            turnId = appendTranscriptTurn(
                english: spoken,
                vietnamese: initialLines.joined(separator: "\n"),
                accentColor: HTTheme.greenLive,
                speakerTag: "🗣️ Bạn"
            )
        }
        activeSelfSpeechTurnId = nil
        lastSelfPartialText = ""
        lastSelfPartialVi = ""
        lastSelfPartialTranslateTime = 0

        PiPManager.shared.contentVC.updateSelfSpeechCheck(
            spoken: spoken,
            unclearWords: unclear,
            suggestion: nil,
            isLive: false,
            translation: cachedVi
        )

        var latestSuggestion: String?
        var latestVi = cachedVi

        TranslationManager.shared.translateEnglishToVietnamese(spoken) { [weak self] vi in
            guard let self = self,
                  let vi = vi?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !vi.isEmpty else { return }
            if latestVi.isEmpty { latestVi = vi }
            PiPManager.shared.contentVC.updateSelfSpeechCheck(
                spoken: spoken,
                unclearWords: unclear,
                suggestion: latestSuggestion,
                isLive: false,
                translation: latestVi
            )
            var lines = ["🇻🇳 \(latestVi)", note]
            if let s = latestSuggestion, !s.isEmpty { lines.append("✅ Nên nói: \(s)") }
            self.updateTranscriptTurnSourceAndTranslation(
                turnId: turnId,
                sourceText: spoken,
                vietnamese: lines.joined(separator: "\n"),
                sourceBadge: "🇺🇸 EN",
                copyableEnglish: latestSuggestion ?? spoken
            )
        }

        guard AutoLanguageDetector.wordCount(of: spoken) >= 2 else { return }
        TranslationManager.shared.correctConversationalEnglish(spoken) { [weak self] result in
            guard let self = self, let res = result else { return }
            let fixed = res.correctedEnglish.trimmingCharacters(in: .whitespacesAndNewlines)
            let changed = res.hasChanges && !fixed.isEmpty &&
                fixed.lowercased().trimmingCharacters(in: .punctuationCharacters) !=
                spoken.lowercased().trimmingCharacters(in: .punctuationCharacters)
            latestSuggestion = changed ? fixed : nil
            if !res.vietnameseMeaning.isEmpty {
                latestVi = res.vietnameseMeaning
            }
            PiPManager.shared.contentVC.updateSelfSpeechCheck(
                spoken: spoken,
                unclearWords: unclear,
                suggestion: latestSuggestion,
                isLive: false,
                translation: latestVi
            )
            var lines: [String] = []
            if !latestVi.isEmpty { lines.append("🇻🇳 \(latestVi)") }
            lines.append(note)
            if changed { lines.append("✅ Nên nói: \(fixed)") }
            self.updateTranscriptTurnSourceAndTranslation(
                turnId: turnId,
                sourceText: spoken,
                vietnamese: lines.joined(separator: "\n"),
                sourceBadge: "🇺🇸 EN",
                copyableEnglish: changed ? fixed : spoken
            )
        }
    }

    @objc private func onToggleLiveTapped() {
        if isRunning {
            SelfSpeechMonitor.shared.stop()
            activeSelfSpeechTurnId = nil
            lastSelfPartialText = ""
            lastSelfPartialVi = ""
            lastSelfPartialTranslateTime = 0
            SpeechManager.shared.stopListening()
            PiPManager.shared.stopPiP()
            segmenter.reset()
            clearActiveEnDraftTurn()
            currentActiveEn = ""
            currentActiveVi = ""
            isRunning = false
            isPaused = false
            wasBroadcastRunningWhenResignedActive = false
            broadcastStoppedWhileInactive = false
            refreshControlStripUI()
            toggleButton.setTitle("CC Bật Live (PiP)", for: .normal)
            toggleButton.backgroundColor = HTTheme.htBlue
            return
        }

        startLiveSession()
    }

    private func startLiveSession(completion: ((Bool) -> Void)? = nil) {
        SpeechManager.shared.requestPermissions { [weak self] granted in
            guard let self = self else {
                completion?(false)
                return
            }
            guard granted else {
                let alert = UIAlertController(title: "Cần cấp quyền", message: "Hãy bật Microphone & Nhận dạng giọng nói trong Cài đặt iPhone.", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "Mở Cài đặt", style: .default) { _ in
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                })
                alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
                self.present(alert, animated: true)
                completion?(false)
                return
            }
            do {
                try SpeechManager.shared.startListening()
            if SpeechManager.shared.inputMode == .broadcastInternal && SpeechManager.shared.isBroadcastRunning {
                SelfSpeechMonitor.shared.start()
            }
                self.isRunning = true
                PiPManager.shared.setPlayingState(true, updateBannerPaused: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    PiPManager.shared.startPiP()
                }
                self.updateRouteIndicator()
                self.toggleButton.setTitle("CC Dừng Live", for: .normal)
                self.toggleButton.backgroundColor = HTTheme.coral
                completion?(true)
            } catch {
                self.pttBannerLabel.isHidden = false
                self.pttBannerLabel.text = "Lỗi thu âm: \(error.localizedDescription)"
                completion?(false)
            }
        }
    }

    // MARK: - Push-to-Speak (Hold OR Tap Hands-Free!)

    @objc private func onPttTouchDown() {
        if isPttHandsFree {
            finishVietnamesePttCapture()
            return
        }
        let beginCapture: () -> Void = { [weak self] in
            guard let self = self else { return }
            if self.ttsSynth.isSpeaking {
                self.ttsSynth.stopSpeaking(at: .immediate)
            }
            self.pttDownTime = Date()
            self.latestViPttSpokenText = ""
            self.activeViPttTurnId = nil
            self.pttButton.setTitle("🔴 Đang nghe...", for: .normal)
            self.pttButton.backgroundColor = HTTheme.coral
            self.pttBannerLabel.isHidden = false
            self.pttBannerLabel.text = "🔇 Đang nghe Nói Việt (nói xong thả tay hoặc chạm lại)..."
            PiPManager.shared.contentVC.updateVietnamesePttState(isListening: true, spokenText: nil, translatedTarget: nil)
            SpeechManager.shared.startVietnamesePtt()
            if SpeechManager.shared.isVietnamesePttExclusiveActive {
                self.pttBannerLabel.text = "🔇 Đã tạm ngắt mic phòng • Đang nghe Nói Việt..."
            }
        }
        if SpeechManager.shared.hasSpeechAndMicPermission {
            beginCapture()
        } else {
            SpeechManager.shared.requestPermissions { [weak self] granted in
                if granted {
                    beginCapture()
                } else {
                    self?.pttBannerLabel.isHidden = false
                    self?.pttBannerLabel.text = "⚠ Hãy cấp quyền Mic & Speech trong Cài đặt iPhone."
                }
            }
        }
    }

    private func togglePiPVietnamesePtt() {
        if isPttHandsFree {
            finishVietnamesePttCapture()
        } else {
            let beginHandsFree: () -> Void = { [weak self] in
                guard let self = self else { return }
                if self.ttsSynth.isSpeaking {
                    self.ttsSynth.stopSpeaking(at: .immediate)
                }
                self.isPttHandsFree = true
                self.latestViPttSpokenText = ""
                self.activeViPttTurnId = nil
                self.pttButton.setTitle("⏹ Bấm để dịch", for: .normal)
                self.pttButton.backgroundColor = HTTheme.coral
                self.pttBannerLabel.isHidden = false
                self.pttBannerLabel.text = "🔇 Đang nghe Nói Việt (tự dịch sau 1.8s im lặng)..."
                PiPManager.shared.contentVC.updateVietnamesePttState(isListening: true, spokenText: nil, translatedTarget: nil)
                SpeechManager.shared.startVietnamesePtt(autoFinishOnSilence: true)
                if SpeechManager.shared.isVietnamesePttExclusiveActive {
                    self.pttBannerLabel.text = "🔇 Đã tạm ngắt mic phòng • Đang nghe Nói Việt (tự dịch sau 1.8s)..."
                }
            }
            if SpeechManager.shared.hasSpeechAndMicPermission {
                beginHandsFree()
            } else {
                SpeechManager.shared.requestPermissions { [weak self] granted in
                    if granted { beginHandsFree() }
                }
            }
        }
    }

    @objc private func onPttTouchUp() {
        guard SpeechManager.shared.isVietnamesePttActive else { return }
        if isPttHandsFree {
            isPttHandsFree = false
            return
        }
        let held = Date().timeIntervalSince(pttDownTime ?? Date())
        if held < 0.4 {
            isPttHandsFree = true
            pttButton.setTitle("⏹ Bấm để dịch", for: .normal)
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "🎙 Đang nghe Tiếng Việt (tự dịch sau 1.8s im lặng hoặc bấm lại để dịch)..."
            SpeechManager.shared.armVietnamesePttSilenceAutoFinish()
            return
        }
        finishVietnamesePttCapture()
    }

    private func finishVietnamesePttCapture() {
        isPttHandsFree = false
        let targetLang = SpeechManager.shared.sourceLanguage.pttTargetLanguage
        pttButton.setTitle(SpeechManager.shared.sourceLanguage.pttButtonTitle, for: .normal)
        pttButton.backgroundColor = HTTheme.elevated

        let viSpoken = SpeechManager.shared.finishVietnamesePtt()
        PiPManager.shared.setPlayingState(true, updateBannerPaused: false)
        let pendingCardId = activeViPttTurnId
        activeViPttTurnId = nil

        guard !viSpoken.isEmpty else {
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "⚠ Chưa thu được câu Tiếng Việt nào. Hãy chạm nút rồi nói rõ hơn."
            PiPManager.shared.contentVC.updateVietnamesePttState(isListening: false, spokenText: nil, translatedTarget: nil)
            return
        }

        pttBannerLabel.isHidden = false
        pttBannerLabel.text = "⚡ Đang hoàn tất dịch sang \(targetLang.displayNameVi): \"\(viSpoken)\"..."
        let geminiKey = UserDefaults.standard.string(forKey: "gemini_api_key")
        TranslationManager.shared.translateViToTargetWithPhonetic(
            vietnameseText: viSpoken,
            geminiApiKey: geminiKey,
            onPolish: { [weak self] polishedText, polishedPhonetic in
                self?.presentTranslatedReply(
                    polishedText,
                    phonetic: polishedPhonetic,
                    language: targetLang,
                    viSpoken: viSpoken,
                    turnId: pendingCardId
                )
            },
            completion: { [weak self] targetText, phonetic in
                self?.presentTranslatedReply(
                    targetText,
                    phonetic: phonetic,
                    language: targetLang,
                    viSpoken: viSpoken,
                    turnId: pendingCardId
                )
            }
        )
    }

    private func presentTranslatedReply(
        _ targetText: String,
        phonetic: String,
        language: SourceLanguage,
        viSpoken: String? = nil,
        turnId: UUID? = nil
    ) {
        pttBannerLabel.isHidden = false
        let subNote: String
        if let vi = viSpoken, !vi.isEmpty {
            subNote = phonetic.isEmpty ? "🇻🇳 \(vi)" : "🗣 \(phonetic)\n🇻🇳 \(vi)"
        } else {
            subNote = phonetic.isEmpty ? "" : "🗣 \(phonetic)"
        }
        pttBannerLabel.text = phonetic.isEmpty
            ? "💬 \(language.shortBadge): \(targetText)"
            : "💬 \(language.shortBadge): \(targetText)\n🗣 \(phonetic)"

        let badge = "🇻🇳⇄\(language.shortBadge)"
        if let tid = turnId, historyTurns.contains(where: { $0.id == tid }) {
            updateTranscriptTurnSourceAndTranslation(
                turnId: tid,
                sourceText: targetText,
                vietnamese: subNote,
                sourceBadge: badge,
                copyableEnglish: targetText,
                isDraft: false
            )
        } else {
            appendTranscriptTurn(
                english: targetText,
                vietnamese: subNote,
                accentColor: HTTheme.greenLive,
                speakerTag: "Bạn nói (Việt→Anh)",
                sourceBadge: badge,
                copyableEnglish: targetText
            )
        }

        if isAutoCopyViToEn {
            UIPasteboard.general.string = targetText
        }

        PiPManager.shared.contentVC.updateVietnamesePttState(
            isListening: false,
            spokenText: nil,
            translatedTarget: targetText,
            phoneticGuide: phonetic
        )
        // Only auto-speak out loud when Live Room capture is NOT active, preventing mic/room bleed
        if isAutoSpeakPtt && !isRunning {
            let utter = AVSpeechUtterance(string: targetText)
            utter.voice = AVSpeechSynthesisVoice(language: language.speechLocaleId)
            utter.rate = 0.48
            utter.volume = 1.0
            SpeechManager.shared.prepareAudioSessionForSamplePlayback()
            ttsSynth.speak(utter)
        }
    }
}

extension MainViewController: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === transcriptScroll, !isProgrammaticTranscriptScroll else { return }
        let maxY = transcriptMaxOffsetY
        if maxY <= topSnapThreshold || scrollView.contentOffset.y <= topSnapThreshold {
            isTranscriptPinnedToTop = true
            scrollToLatestButton.isHidden = true
        } else if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating {
            isTranscriptPinnedToTop = false
            scrollToLatestButton.isHidden = false
        }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === transcriptScroll else { return }
        isProgrammaticTranscriptScroll = false
    }
}

// MARK: - Settings Bottom Sheet (all secondary controls live here to keep the main screen clean)

extension MainViewController {
    fileprivate final class SettingsSheetViewController: UIViewController {
        private let items: [(title: String?, view: UIView)]
        private let styleSegment = UISegmentedControl(items: ["Tự động", "Sáng", "Tối"])
        var onStyleChanged: ((Int) -> Void)?

        init(items: [(title: String?, view: UIView)], styleIndex: Int) {
            self.items = items
            super.init(nibName: nil, bundle: nil)
            styleSegment.selectedSegmentIndex = min(max(styleIndex, 0), 2)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func makeCaption(_ text: String) -> UILabel {
            let l = UILabel()
            l.text = text.uppercased()
            l.textColor = HTTheme.textMuted
            l.font = UIFont.systemFont(ofSize: 11, weight: .bold)
            return l
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = HTTheme.bgPrimary

            let scroll = UIScrollView()
            scroll.alwaysBounceVertical = true
            scroll.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(scroll)

            let stack = UIStackView()
            stack.axis = .vertical
            stack.spacing = 8
            stack.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(stack)

            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: view.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 22),
                stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
                stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
                stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32)
            ])

            let title = UILabel()
            title.text = "Cài đặt"
            title.textColor = HTTheme.textPrimary
            title.font = UIFont.systemFont(ofSize: 22, weight: .bold)
            stack.addArrangedSubview(title)

            stack.addArrangedSubview(makeCaption("Giao diện"))
            styleSegment.addTarget(self, action: #selector(styleChanged), for: .valueChanged)
            stack.addArrangedSubview(styleSegment)

            for item in items {
                if let t = item.title {
                    stack.setCustomSpacing(14, after: stack.arrangedSubviews.last ?? title)
                    stack.addArrangedSubview(makeCaption(t))
                }
                stack.addArrangedSubview(item.view)
            }
        }

        @objc private func styleChanged() {
            onStyleChanged?(styleSegment.selectedSegmentIndex)
        }
    }

    fileprivate final class PronunciationPracticeViewController: UIViewController, UITextFieldDelegate, UITextViewDelegate {
        private let initialTarget: String
        private let tts = AVSpeechSynthesizer()
        private let scrollView = UIScrollView()
        private let savedListBtn = UIButton(type: .system)
        private let viToggleBtn = UIButton(type: .system)
        private let viCardBody = UIStackView()
        private let viInputField = UITextField()
        private let viTranslateBtn = UIButton(type: .system)
        private let viSpinner = UIActivityIndicatorView(style: .medium)
        private let viStatusLabel = UILabel()
        private let viResultCard = UIView()
        private let viResultEnLabel = UILabel()
        private let viUseBtn = UIButton(type: .system)
        private let viSaveBtn = UIButton(type: .system)

        private let targetField = UITextView()
        private let targetPlaceholderLabel = UILabel()
        private let saveSentenceBtn = UIButton(type: .system)
        private let targetMeaningLabel = UILabel()
        private let phoneticHintLabel = UILabel()
        private let sampleBtn = UIButton(type: .system)
        private let micBtn = UIButton(type: .system)
        private let heardLabel = UILabel()
        private let scoreBadgeLabel = UILabel()
        private let wordsResultView = UITextView()
        private let summaryLabel = UILabel()
        private let toastLabel = UILabel()

        private var currentVietnameseMeaning = ""
        private var lastTranslatedVi = ""
        private var lastTranslatedEn = ""
        private var isViCardExpanded = true
        private var isRecording = false

        init(initialTarget: String) {
            self.initialTarget = initialTarget
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if isRecording {
                _ = SpeechManager.shared.finishEnglishPronunciationCheck()
                isRecording = false
            }
            if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = HTTheme.bgPrimary

            let titleLbl = UILabel()
            titleLbl.text = "🎯 Phát âm Tiếng Anh"
            titleLbl.textColor = HTTheme.textPrimary
            titleLbl.font = UIFont.systemFont(ofSize: 18, weight: .bold)

            savedListBtn.setTitleColor(HTTheme.amber, for: .normal)
            savedListBtn.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
            savedListBtn.backgroundColor = HTTheme.surface
            savedListBtn.layer.cornerRadius = 15
            savedListBtn.layer.borderWidth = 1
            savedListBtn.layer.borderColor = HTTheme.amber.withAlphaComponent(0.45).cgColor
            savedListBtn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 11, bottom: 6, right: 11)
            savedListBtn.setContentHuggingPriority(.required, for: .horizontal)
            savedListBtn.addTarget(self, action: #selector(onSavedListTapped), for: .touchUpInside)

            let headerRow = UIStackView(arrangedSubviews: [titleLbl, savedListBtn])
            headerRow.axis = .horizontal
            headerRow.alignment = .center
            headerRow.spacing = 8

            let subLbl = UILabel()
            subLbl.text = "Đọc câu mẫu, dịch Việt → Anh hoặc để trống đọc tự do:"
            subLbl.textColor = HTTheme.textMuted
            subLbl.font = UIFont.systemFont(ofSize: 12, weight: .medium)
            subLbl.numberOfLines = 0

            let viCard = buildViToEnCard()

            targetField.text = initialTarget
            targetField.textColor = HTTheme.textPrimary
            targetField.backgroundColor = HTTheme.surface
            targetField.layer.cornerRadius = 10
            targetField.layer.borderWidth = 1
            targetField.layer.borderColor = HTTheme.border.cgColor
            targetField.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            targetField.isScrollEnabled = false
            targetField.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
            targetField.textContainer.lineFragmentPadding = 2
            targetField.textContainer.lineBreakMode = .byWordWrapping
            targetField.returnKeyType = .done
            targetField.delegate = self
            targetField.heightAnchor.constraint(greaterThanOrEqualToConstant: 42).isActive = true

            targetPlaceholderLabel.text = "Nhập câu Tiếng Anh muốn luyện (hoặc để trống đọc tự do)..."
            targetPlaceholderLabel.textColor = HTTheme.textMuted.withAlphaComponent(0.75)
            targetPlaceholderLabel.font = UIFont.systemFont(ofSize: 14, weight: .medium)
            targetPlaceholderLabel.numberOfLines = 0
            targetPlaceholderLabel.isUserInteractionEnabled = false
            targetPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
            targetField.addSubview(targetPlaceholderLabel)
            NSLayoutConstraint.activate([
                targetPlaceholderLabel.topAnchor.constraint(equalTo: targetField.topAnchor, constant: 10),
                targetPlaceholderLabel.leadingAnchor.constraint(equalTo: targetField.leadingAnchor, constant: 10),
                targetPlaceholderLabel.trailingAnchor.constraint(equalTo: targetField.frameLayoutGuide.trailingAnchor, constant: -10)
            ])

            saveSentenceBtn.backgroundColor = HTTheme.surface
            saveSentenceBtn.layer.cornerRadius = 10
            saveSentenceBtn.layer.borderWidth = 1
            saveSentenceBtn.layer.borderColor = HTTheme.border.cgColor
            saveSentenceBtn.widthAnchor.constraint(equalToConstant: 44).isActive = true
            saveSentenceBtn.heightAnchor.constraint(equalToConstant: 42).isActive = true
            saveSentenceBtn.addTarget(self, action: #selector(onSaveCurrentSentenceTapped), for: .touchUpInside)

            let targetRow = UIStackView(arrangedSubviews: [targetField, saveSentenceBtn])
            targetRow.axis = .horizontal
            targetRow.alignment = .top
            targetRow.spacing = 8

            targetMeaningLabel.textColor = HTTheme.skyCyan
            targetMeaningLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
            targetMeaningLabel.numberOfLines = 0
            targetMeaningLabel.isHidden = true

            phoneticHintLabel.textColor = HTTheme.amber
            phoneticHintLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
            phoneticHintLabel.numberOfLines = 0

            sampleBtn.setTitle("🔊 Nghe đọc mẫu chậm (0.45x)", for: .normal)
            sampleBtn.setTitleColor(HTTheme.skyCyan, for: .normal)
            sampleBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .bold)
            sampleBtn.backgroundColor = HTTheme.surface
            sampleBtn.layer.cornerRadius = 10
            sampleBtn.heightAnchor.constraint(equalToConstant: 36).isActive = true
            sampleBtn.addTarget(self, action: #selector(onSampleTapped), for: .touchUpInside)

            micBtn.setTitle("🎙 Bấm để đọc Tiếng Anh", for: .normal)
            micBtn.setTitleColor(.white, for: .normal)
            micBtn.titleLabel?.font = UIFont.systemFont(ofSize: 15.5, weight: .bold)
            micBtn.backgroundColor = HTTheme.htBlue
            micBtn.layer.cornerRadius = 22
            micBtn.heightAnchor.constraint(equalToConstant: 48).isActive = true
            micBtn.addTarget(self, action: #selector(onMicTapped), for: .touchUpInside)

            heardLabel.text = "Máy nghe được: (bấm nút mic ở trên rồi đọc)"
            heardLabel.textColor = HTTheme.textMuted
            heardLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
            heardLabel.numberOfLines = 0

            scoreBadgeLabel.textColor = HTTheme.greenLive
            scoreBadgeLabel.font = UIFont.systemFont(ofSize: 22, weight: .heavy)
            scoreBadgeLabel.isHidden = true

            wordsResultView.backgroundColor = HTTheme.surface
            wordsResultView.layer.cornerRadius = 12
            wordsResultView.layer.borderWidth = 1
            wordsResultView.layer.borderColor = HTTheme.border.cgColor
            wordsResultView.isEditable = false
            wordsResultView.isScrollEnabled = true
            wordsResultView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
            wordsResultView.heightAnchor.constraint(greaterThanOrEqualToConstant: 88).isActive = true

            summaryLabel.textColor = HTTheme.textPrimary
            summaryLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
            summaryLabel.numberOfLines = 0

            let stack = UIStackView(arrangedSubviews: [
                headerRow, subLbl, viCard, targetRow, targetMeaningLabel,
                phoneticHintLabel, sampleBtn, micBtn, heardLabel,
                scoreBadgeLabel, wordsResultView, summaryLabel
            ])
            stack.axis = .vertical
            stack.spacing = 10
            stack.translatesAutoresizingMaskIntoConstraints = false

            scrollView.keyboardDismissMode = .interactive
            scrollView.translatesAutoresizingMaskIntoConstraints = false
            scrollView.addSubview(stack)
            view.addSubview(scrollView)

            toastLabel.backgroundColor = UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.95)
            toastLabel.textColor = .white
            toastLabel.font = UIFont.systemFont(ofSize: 13, weight: .bold)
            toastLabel.textAlignment = .center
            toastLabel.layer.cornerRadius = 16
            toastLabel.clipsToBounds = true
            toastLabel.alpha = 0
            toastLabel.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(toastLabel)

            let g = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                scrollView.topAnchor.constraint(equalTo: g.topAnchor),
                scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scrollView.bottomAnchor.constraint(equalTo: g.bottomAnchor),

                stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 14),
                stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
                stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -20),

                toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                toastLabel.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -16),
                toastLabel.heightAnchor.constraint(equalToConstant: 32),
                toastLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 170)
            ])

            if let saved = SavedSentenceStore.shared.find(english: initialTarget) {
                currentVietnameseMeaning = saved.vietnamese
            }
            refreshTargetState()
            refreshSavedCount()
            wireSpeechCallbacks()
        }

        private func buildViToEnCard() -> UIView {
            let card = UIView()
            card.backgroundColor = HTTheme.surface
            card.layer.cornerRadius = 12
            card.layer.borderWidth = 1
            card.layer.borderColor = HTTheme.border.cgColor

            viToggleBtn.setTitle("🇻🇳 → 🇺🇸 Dịch nhanh Việt sang Anh  ▾", for: .normal)
            viToggleBtn.setTitleColor(HTTheme.skyCyan, for: .normal)
            viToggleBtn.contentHorizontalAlignment = .leading
            viToggleBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
            viToggleBtn.addTarget(self, action: #selector(onToggleViCardTapped), for: .touchUpInside)

            viInputField.placeholder = "Gõ câu tiếng Việt muốn nói..."
            viInputField.textColor = HTTheme.textPrimary
            viInputField.backgroundColor = HTTheme.bgPrimary
            viInputField.layer.cornerRadius = 8
            viInputField.layer.borderWidth = 1
            viInputField.layer.borderColor = HTTheme.border.cgColor
            viInputField.font = UIFont.systemFont(ofSize: 14, weight: .medium)
            viInputField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
            viInputField.leftViewMode = .always
            viInputField.clearButtonMode = .always
            viInputField.returnKeyType = .done
            viInputField.delegate = self
            viInputField.heightAnchor.constraint(equalToConstant: 38).isActive = true

            viTranslateBtn.setTitle("Dịch sang tiếng Anh", for: .normal)
            viTranslateBtn.setTitleColor(.white, for: .normal)
            viTranslateBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
            viTranslateBtn.backgroundColor = HTTheme.htBlue
            viTranslateBtn.layer.cornerRadius = 8
            viTranslateBtn.heightAnchor.constraint(equalToConstant: 36).isActive = true
            viTranslateBtn.addTarget(self, action: #selector(onTranslateViTapped), for: .touchUpInside)

            viSpinner.color = HTTheme.skyCyan
            viSpinner.hidesWhenStopped = true

            let translateRow = UIStackView(arrangedSubviews: [viTranslateBtn, viSpinner])
            translateRow.axis = .horizontal
            translateRow.spacing = 8
            translateRow.alignment = .center

            viStatusLabel.textColor = HTTheme.coral
            viStatusLabel.font = UIFont.systemFont(ofSize: 12, weight: .medium)
            viStatusLabel.numberOfLines = 0
            viStatusLabel.isHidden = true

            viResultCard.backgroundColor = HTTheme.bgPrimary
            viResultCard.layer.cornerRadius = 8
            viResultCard.layer.borderWidth = 1
            viResultCard.layer.borderColor = HTTheme.htBlue.withAlphaComponent(0.5).cgColor
            viResultCard.isHidden = true

            viResultEnLabel.textColor = HTTheme.textPrimary
            viResultEnLabel.font = UIFont.systemFont(ofSize: 14.5, weight: .bold)
            viResultEnLabel.numberOfLines = 0

            viUseBtn.setTitle("🎯 Đưa vào luyện", for: .normal)
            viUseBtn.setTitleColor(HTTheme.greenLive, for: .normal)
            viUseBtn.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
            viUseBtn.backgroundColor = HTTheme.surface
            viUseBtn.layer.cornerRadius = 8
            viUseBtn.heightAnchor.constraint(equalToConstant: 32).isActive = true
            viUseBtn.addTarget(self, action: #selector(onUseTranslatedTapped), for: .touchUpInside)

            viSaveBtn.setTitle("⭐ Lưu câu", for: .normal)
            viSaveBtn.setTitleColor(HTTheme.amber, for: .normal)
            viSaveBtn.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
            viSaveBtn.backgroundColor = HTTheme.surface
            viSaveBtn.layer.cornerRadius = 8
            viSaveBtn.heightAnchor.constraint(equalToConstant: 32).isActive = true
            viSaveBtn.addTarget(self, action: #selector(onSaveTranslatedTapped), for: .touchUpInside)

            let resActions = UIStackView(arrangedSubviews: [viUseBtn, viSaveBtn])
            resActions.axis = .horizontal
            resActions.spacing = 8
            resActions.distribution = .fillEqually

            let resStack = UIStackView(arrangedSubviews: [viResultEnLabel, resActions])
            resStack.axis = .vertical
            resStack.spacing = 8
            resStack.translatesAutoresizingMaskIntoConstraints = false
            viResultCard.addSubview(resStack)
            NSLayoutConstraint.activate([
                resStack.topAnchor.constraint(equalTo: viResultCard.topAnchor, constant: 10),
                resStack.leadingAnchor.constraint(equalTo: viResultCard.leadingAnchor, constant: 10),
                resStack.trailingAnchor.constraint(equalTo: viResultCard.trailingAnchor, constant: -10),
                resStack.bottomAnchor.constraint(equalTo: viResultCard.bottomAnchor, constant: -10)
            ])

            viCardBody.axis = .vertical
            viCardBody.spacing = 8
            viCardBody.addArrangedSubview(viInputField)
            viCardBody.addArrangedSubview(translateRow)
            viCardBody.addArrangedSubview(viStatusLabel)
            viCardBody.addArrangedSubview(viResultCard)

            let cardStack = UIStackView(arrangedSubviews: [viToggleBtn, viCardBody])
            cardStack.axis = .vertical
            cardStack.spacing = 8
            cardStack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(cardStack)
            NSLayoutConstraint.activate([
                cardStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
                cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
                cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
                cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10)
            ])
            return card
        }

        private func refreshTargetState() {
            let txt = (targetField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            targetPlaceholderLabel.isHidden = !txt.isEmpty
            if txt.isEmpty {
                phoneticHintLabel.text = "🗣 Chế độ tự do: nói câu bất kỳ để xem máy nghe ra đúng không."
                sampleBtn.isEnabled = false
                sampleBtn.alpha = 0.5
                saveSentenceBtn.isEnabled = false
                saveSentenceBtn.alpha = 0.5
                saveSentenceBtn.setImage(UIImage(systemName: "bookmark"), for: .normal)
                saveSentenceBtn.tintColor = HTTheme.textMuted
                targetMeaningLabel.isHidden = true
            } else {
                let phon = PhoneticHelper.shared.pronounceEnglishSentence(txt)
                phoneticHintLabel.text = phon.isEmpty ? "" : "🗣 Đọc: \(phon)"
                sampleBtn.isEnabled = true
                sampleBtn.alpha = 1.0
                saveSentenceBtn.isEnabled = true
                saveSentenceBtn.alpha = 1.0
                let isSaved = SavedSentenceStore.shared.contains(english: txt)
                saveSentenceBtn.setImage(UIImage(systemName: isSaved ? "bookmark.fill" : "bookmark"), for: .normal)
                saveSentenceBtn.tintColor = isSaved ? HTTheme.amber : HTTheme.textPrimary
                if !currentVietnameseMeaning.isEmpty {
                    targetMeaningLabel.text = "🇻🇳 Nghĩa: \(currentVietnameseMeaning)"
                    targetMeaningLabel.isHidden = false
                } else {
                    targetMeaningLabel.isHidden = true
                }
            }
            if !lastTranslatedEn.isEmpty {
                let viSaved = SavedSentenceStore.shared.contains(english: lastTranslatedEn)
                viSaveBtn.setTitle(viSaved ? "★ Đã lưu" : "⭐ Lưu câu", for: .normal)
                viSaveBtn.setTitleColor(viSaved ? HTTheme.greenLive : HTTheme.amber, for: .normal)
            }
        }

        private func refreshSavedCount() {
            let count = SavedSentenceStore.shared.loadAll().count
            savedListBtn.setTitle("📚 Câu đã lưu (\(count))", for: .normal)
        }

        private func showToast(_ message: String, isWarning: Bool = false) {
            toastLabel.text = "  \(message)  "
            toastLabel.backgroundColor = isWarning
                ? HTTheme.coral.withAlphaComponent(0.95)
                : UIColor(red: 16/255, green: 185/255, blue: 129/255, alpha: 0.95)
            toastLabel.alpha = 1.0
            UIView.animate(withDuration: 0.35, delay: 1.5, options: [.curveEaseOut]) { [weak self] in
                self?.toastLabel.alpha = 0
            }
        }

        private func saveSentenceWithFeedback(english: String, vietnamese: String) {
            let cleanEn = english.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanEn.isEmpty else {
                showToast("⚠ Hãy nhập câu tiếng Anh trước", isWarning: true)
                return
            }
            if SavedSentenceStore.shared.contains(english: cleanEn) {
                SavedSentenceStore.shared.delete(english: cleanEn)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                refreshTargetState()
                refreshSavedCount()
                showToast("🗑 Đã bỏ lưu mẫu câu")
                return
            }
            SavedSentenceStore.shared.saveEnsuringVietnamese(english: cleanEn, vietnamese: vietnamese) { [weak self] updated in
                guard let self = self else { return }
                let activeTarget = (self.targetField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if SavedSentenceStore.normalizeKey(activeTarget) == SavedSentenceStore.normalizeKey(updated.english) {
                    self.currentVietnameseMeaning = updated.vietnamese
                    self.refreshTargetState()
                }
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            refreshTargetState()
            refreshSavedCount()
            showToast("✓ Đã lưu mẫu câu")
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            if textField === viInputField {
                onTranslateViTapped()
            } else {
                textField.resignFirstResponder()
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            if textView === targetField {
                onTargetChanged()
            }
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if textView === targetField && text == "\n" {
                textView.resignFirstResponder()
                return false
            }
            return true
        }

        private func wireSpeechCallbacks() {
            SpeechManager.shared.onEnglishCheckPartial = { [weak self] text, _ in
                self?.heardLabel.text = "🎙 Máy đang nghe: \"\(text)\""
            }
            SpeechManager.shared.onEnglishCheckAutoFinish = { [weak self] text, segs in
                self?.finishWith(text: text, segments: segs)
            }
            SpeechManager.shared.onEnglishCheckError = { [weak self] err in
                guard let self = self else { return }
                self.isRecording = false
                self.micBtn.setTitle("🎙 Bấm để đọc Tiếng Anh", for: .normal)
                self.micBtn.backgroundColor = HTTheme.htBlue
                self.summaryLabel.text = "⚠ \(err)"
                self.summaryLabel.textColor = HTTheme.coral
            }
        }

        @objc private func onToggleViCardTapped() {
            isViCardExpanded.toggle()
            viCardBody.isHidden = !isViCardExpanded
            viToggleBtn.setTitle(
                isViCardExpanded
                    ? "🇻🇳 → 🇺🇸 Dịch nhanh Việt sang Anh  ▾"
                    : "🇻🇳 → 🇺🇸 Dịch nhanh Việt sang Anh  ▸",
                for: .normal
            )
        }

        @objc private func onTranslateViTapped() {
            let viText = (viInputField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !viText.isEmpty else {
                viStatusLabel.text = "⚠ Hãy nhập câu tiếng Việt trước khi dịch."
                viStatusLabel.isHidden = false
                return
            }
            view.endEditing(true)
            viStatusLabel.isHidden = true
            viTranslateBtn.isEnabled = false
            viTranslateBtn.alpha = 0.65
            viSpinner.startAnimating()

            TranslationManager.shared.translateVietnameseToEnglish(viText) { [weak self] translated in
                guard let self = self else { return }
                self.viSpinner.stopAnimating()
                self.viTranslateBtn.isEnabled = true
                self.viTranslateBtn.alpha = 1.0
                guard let en = translated, !en.isEmpty else {
                    self.viStatusLabel.text = "⚠ Không dịch được lúc này (kiểm tra mạng hoặc thử lại sau)."
                    self.viStatusLabel.isHidden = false
                    return
                }
                self.lastTranslatedVi = viText
                self.lastTranslatedEn = en
                self.viResultEnLabel.text = "🇺🇸 \(en)"
                self.viResultCard.isHidden = false
                self.refreshTargetState()
                UIPasteboard.general.string = en
                self.showToast("✓ Đã dịch & tự động Copy")
            }
        }

        @objc private func onUseTranslatedTapped() {
            guard !lastTranslatedEn.isEmpty else { return }
            targetField.text = lastTranslatedEn
            currentVietnameseMeaning = lastTranslatedVi
            refreshTargetState()
            view.endEditing(true)
            showToast("✓ Đã đưa câu vào khung luyện")
        }

        @objc private func onSaveTranslatedTapped() {
            saveSentenceWithFeedback(english: lastTranslatedEn, vietnamese: lastTranslatedVi)
        }

        @objc private func onSaveCurrentSentenceTapped() {
            let en = (targetField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            saveSentenceWithFeedback(english: en, vietnamese: currentVietnameseMeaning)
        }

        @objc private func onSavedListTapped() {
            let vc = SavedSentencesViewController()
            vc.onSelectSentence = { [weak self] item in
                guard let self = self else { return }
                self.targetField.text = item.english
                self.currentVietnameseMeaning = item.vietnamese
                self.refreshTargetState()
                self.refreshSavedCount()
                self.showToast("✓ Đã nạp mẫu câu")
            }
            vc.onListChanged = { [weak self] in
                self?.refreshTargetState()
                self?.refreshSavedCount()
            }
            let nav = UINavigationController(rootViewController: vc)
            nav.modalPresentationStyle = .pageSheet
            present(nav, animated: true)
        }

        @objc private func onTargetChanged() {
            let txt = (targetField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let saved = SavedSentenceStore.shared.find(english: txt) {
                currentVietnameseMeaning = saved.vietnamese
            } else if txt.caseInsensitiveCompare(lastTranslatedEn) != .orderedSame {
                currentVietnameseMeaning = ""
            }
            refreshTargetState()
        }

        @objc private func onSampleTapped() {
            let txt = (targetField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !txt.isEmpty else { return }
            if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
            SpeechManager.shared.prepareAudioSessionForSamplePlayback()
            let utter = AVSpeechUtterance(string: txt)
            utter.voice = AVSpeechSynthesisVoice(language: "en-US")
            utter.rate = 0.45
            utter.volume = 1.0
            tts.speak(utter)
        }

        @objc private func onMicTapped() {
            view.endEditing(true)
            if isRecording {
                let res = SpeechManager.shared.finishEnglishPronunciationCheck()
                finishWith(text: res.text, segments: res.segments)
                return
            }
            let startNow: () -> Void = { [weak self] in
                guard let self = self else { return }
                if self.tts.isSpeaking { self.tts.stopSpeaking(at: .immediate) }
                self.isRecording = true
                self.micBtn.setTitle("⏹ Đang nghe... (bấm để chấm ngay)", for: .normal)
                self.micBtn.backgroundColor = HTTheme.coral
                self.heardLabel.text = "🎙 Hãy đọc to, rõ câu Tiếng Anh..."
                self.scoreBadgeLabel.isHidden = true
                self.summaryLabel.text = ""
                SpeechManager.shared.startEnglishPronunciationCheck()
            }
            if SpeechManager.shared.hasSpeechAndMicPermission {
                startNow()
            } else {
                SpeechManager.shared.requestPermissions { [weak self] granted in
                    if granted {
                        startNow()
                    } else {
                        self?.summaryLabel.text = "⚠ Hãy cấp quyền Microphone & Speech trong Cài đặt iPhone."
                        self?.summaryLabel.textColor = HTTheme.coral
                    }
                }
            }
        }

        private func finishWith(text: String, segments: [PronunciationEvaluator.SpokenWordSegment]) {
            isRecording = false
            micBtn.setTitle("🎙 Đọc lại lần nữa", for: .normal)
            micBtn.backgroundColor = HTTheme.htBlue
            heardLabel.text = text.isEmpty ? "Máy nghe được: (im lặng)" : "Máy nghe được: \"\(text)\""

            let target = (targetField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !target.isEmpty && SavedSentenceStore.shared.contains(english: target) {
                SavedSentenceStore.shared.incrementPracticeCount(english: target)
            }
            let report = PronunciationEvaluator.evaluate(target: target, heardText: text, segments: segments)

            scoreBadgeLabel.isHidden = false
            scoreBadgeLabel.text = "Điểm phát âm: \(report.scorePercent)%"
            scoreBadgeLabel.textColor = report.scorePercent >= 85 ? HTTheme.greenLive : (report.scorePercent >= 60 ? HTTheme.amber : HTTheme.coral)

            let attr = NSMutableAttributedString()
            for (idx, w) in report.wordAssessments.enumerated() {
                if idx > 0 { attr.append(NSAttributedString(string: "   ")) }
                let color: UIColor
                let prefix: String
                switch w.grade {
                case .perfect:
                    color = HTTheme.greenLive
                    prefix = "✅"
                case .almost:
                    color = HTTheme.amber
                    prefix = "🟡"
                case .wrong:
                    color = HTTheme.coral
                    prefix = "❌"
                }
                let itemStr = w.tip.map { "\(prefix)\(w.targetWord) (\($0))" } ?? "\(prefix)\(w.targetWord)"
                attr.append(NSAttributedString(
                    string: itemStr,
                    attributes: [
                        .font: UIFont.systemFont(ofSize: 14, weight: .semibold),
                        .foregroundColor: color
                    ]
                ))
            }
            wordsResultView.attributedText = attr
            summaryLabel.text = report.summaryVi
            summaryLabel.textColor = HTTheme.textPrimary
        }
    }
}