import UIKit
import AVFoundation

final class QuickComposeViewController: UIViewController, UITextViewDelegate {

    var onInsertToTranscript: ((_ english: String, _ vietnamese: String, _ phonetic: String) -> Void)?
    var onOpenPronunciation: ((_ english: String) -> Void)?

    private enum Theme {
        static func rgb(_ r: Int, _ g: Int, _ b: Int) -> UIColor {
            UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1.0)
        }
        static func dyn(_ light: UIColor, _ dark: UIColor) -> UIColor {
            UIColor { $0.userInterfaceStyle == .dark ? dark : light }
        }
        static let bgPrimary = dyn(rgb(244, 246, 250), rgb(15, 23, 42))
        static let surface = dyn(rgb(255, 255, 255), rgb(30, 41, 59))
        static let elevated = dyn(rgb(234, 240, 248), rgb(39, 53, 73))
        static let border = dyn(rgb(213, 220, 232), rgb(51, 65, 85))
        static let htBlue = rgb(29, 155, 240)
        static let greenLive = dyn(rgb(5, 150, 105), rgb(16, 185, 129))
        static let amber = dyn(rgb(180, 83, 9), rgb(251, 191, 36))
        static let coral = dyn(rgb(220, 38, 38), rgb(248, 113, 113))
        static let textMuted = dyn(rgb(100, 116, 139), rgb(148, 163, 184))
        static let textPrimary = dyn(rgb(15, 23, 42), rgb(248, 250, 252))
    }

    private let tts = AVSpeechSynthesizer()
    private let scrollView = UIScrollView()
    private let modeSegment = UISegmentedControl(items: ["🇻🇳 → 🇺🇸 Dịch Việt→Anh", "🇺🇸 → ✨ Sửa câu Anh"])
    private let helperLabel = UILabel()
    private let inputTextView = UITextView()
    private let placeholderLabel = UILabel()
    private let pasteBtn = UIButton(type: .system)
    private let clearBtn = UIButton(type: .system)
    private let actionBtn = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()

    private let resultCard = UIView()
    private let resultBadgeLabel = UILabel()
    private let resultEnglishLabel = UILabel()
    private let resultPhoneticLabel = UILabel()
    private let resultVietnameseLabel = UILabel()
    private let resultNoteLabel = UILabel()
    private let saveBtn = UIButton(type: .system)
    private let speakBtn = UIButton(type: .system)
    private let copyBtn = UIButton(type: .system)
    private let pronunBtn = UIButton(type: .system)
    private let insertBtn = UIButton(type: .system)
    private let toastLabel = UILabel()

    private var currentEnglish = ""
    private var currentVietnamese = ""
    private var currentPhonetic = ""

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.bgPrimary
        title = "⌨️ Dịch & Sửa câu nhanh"

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "Đóng",
            style: .plain,
            target: self,
            action: #selector(onCloseTapped)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "📚 Đã lưu",
            style: .plain,
            target: self,
            action: #selector(onOpenSavedTapped)
        )

        setupUI()
        updateModeUI()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
    }

    private func setupUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.keyboardDismissMode = .interactive
        view.addSubview(scrollView)

        let contentStack = UIStackView()
        contentStack.axis = .vertical
        contentStack.spacing = 12
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 14),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24)
        ])

        modeSegment.selectedSegmentIndex = 0
        modeSegment.addTarget(self, action: #selector(onModeChanged), for: .valueChanged)
        contentStack.addArrangedSubview(modeSegment)

        helperLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        helperLabel.textColor = Theme.textMuted
        helperLabel.numberOfLines = 0
        contentStack.addArrangedSubview(helperLabel)

        let inputBox = UIView()
        inputBox.backgroundColor = Theme.surface
        inputBox.layer.cornerRadius = 12
        inputBox.layer.borderWidth = 1
        inputBox.layer.borderColor = Theme.border.cgColor

        inputTextView.backgroundColor = .clear
        inputTextView.textColor = Theme.textPrimary
        inputTextView.font = UIFont.systemFont(ofSize: 15.5, weight: .medium)
        inputTextView.delegate = self
        inputTextView.returnKeyType = .default
        inputTextView.translatesAutoresizingMaskIntoConstraints = false
        inputBox.addSubview(inputTextView)

        placeholderLabel.font = UIFont.systemFont(ofSize: 15, weight: .regular)
        placeholderLabel.textColor = Theme.textMuted
        placeholderLabel.numberOfLines = 0
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        inputBox.addSubview(placeholderLabel)

        configureChipButton(pasteBtn, title: "📋 Dán", tint: Theme.htBlue, bg: Theme.elevated)
        pasteBtn.addTarget(self, action: #selector(onPasteTapped), for: .touchUpInside)

        configureChipButton(clearBtn, title: "✕ Xóa", tint: Theme.textMuted, bg: Theme.elevated)
        clearBtn.addTarget(self, action: #selector(onClearTapped), for: .touchUpInside)

        let inputTools = UIStackView(arrangedSubviews: [pasteBtn, clearBtn, UIView()])
        inputTools.axis = .horizontal
        inputTools.spacing = 8
        inputTools.translatesAutoresizingMaskIntoConstraints = false
        inputBox.addSubview(inputTools)

        NSLayoutConstraint.activate([
            inputTextView.topAnchor.constraint(equalTo: inputBox.topAnchor, constant: 10),
            inputTextView.leadingAnchor.constraint(equalTo: inputBox.leadingAnchor, constant: 10),
            inputTextView.trailingAnchor.constraint(equalTo: inputBox.trailingAnchor, constant: -10),
            inputTextView.heightAnchor.constraint(greaterThanOrEqualToConstant: 86),

            placeholderLabel.topAnchor.constraint(equalTo: inputTextView.topAnchor, constant: 8),
            placeholderLabel.leadingAnchor.constraint(equalTo: inputTextView.leadingAnchor, constant: 5),
            placeholderLabel.trailingAnchor.constraint(equalTo: inputTextView.trailingAnchor, constant: -5),

            inputTools.topAnchor.constraint(equalTo: inputTextView.bottomAnchor, constant: 6),
            inputTools.leadingAnchor.constraint(equalTo: inputBox.leadingAnchor, constant: 10),
            inputTools.trailingAnchor.constraint(equalTo: inputBox.trailingAnchor, constant: -10),
            inputTools.bottomAnchor.constraint(equalTo: inputBox.bottomAnchor, constant: -10)
        ])
        contentStack.addArrangedSubview(inputBox)

        actionBtn.setTitleColor(.white, for: .normal)
        actionBtn.backgroundColor = Theme.htBlue
        actionBtn.layer.cornerRadius = 11
        actionBtn.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        actionBtn.heightAnchor.constraint(equalToConstant: 44).isActive = true
        actionBtn.addTarget(self, action: #selector(onActionTapped), for: .touchUpInside)

        spinner.hidesWhenStopped = true
        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        actionBtn.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerYAnchor.constraint(equalTo: actionBtn.centerYAnchor),
            spinner.trailingAnchor.constraint(equalTo: actionBtn.trailingAnchor, constant: -16)
        ])
        contentStack.addArrangedSubview(actionBtn)

        statusLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        statusLabel.textColor = Theme.coral
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true
        contentStack.addArrangedSubview(statusLabel)

        buildResultCard()
        contentStack.addArrangedSubview(resultCard)

        toastLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        toastLabel.textColor = .white
        toastLabel.backgroundColor = Theme.greenLive.withAlphaComponent(0.95)
        toastLabel.textAlignment = .center
        toastLabel.layer.cornerRadius = 16
        toastLabel.clipsToBounds = true
        toastLabel.alpha = 0
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toastLabel)
        NSLayoutConstraint.activate([
            toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            toastLabel.heightAnchor.constraint(equalToConstant: 34)
        ])
    }

    private func buildResultCard() {
        resultCard.backgroundColor = Theme.surface
        resultCard.layer.cornerRadius = 14
        resultCard.layer.borderWidth = 1.2
        resultCard.layer.borderColor = Theme.greenLive.withAlphaComponent(0.55).cgColor
        resultCard.isHidden = true

        resultBadgeLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .bold)
        resultBadgeLabel.textColor = Theme.greenLive

        resultEnglishLabel.font = UIFont.systemFont(ofSize: 17.5, weight: .bold)
        resultEnglishLabel.textColor = Theme.textPrimary
        resultEnglishLabel.numberOfLines = 0

        resultPhoneticLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        resultPhoneticLabel.textColor = Theme.htBlue
        resultPhoneticLabel.numberOfLines = 0

        resultVietnameseLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        resultVietnameseLabel.textColor = Theme.amber
        resultVietnameseLabel.numberOfLines = 0

        resultNoteLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .regular)
        resultNoteLabel.textColor = Theme.textMuted
        resultNoteLabel.numberOfLines = 0

        configureChipButton(saveBtn, title: "🔖 Lưu để ôn", tint: Theme.amber, bg: Theme.elevated)
        saveBtn.addTarget(self, action: #selector(onSaveTapped), for: .touchUpInside)

        configureChipButton(speakBtn, title: "🔊 Nghe", tint: Theme.htBlue, bg: Theme.elevated)
        speakBtn.addTarget(self, action: #selector(onSpeakTapped), for: .touchUpInside)

        configureChipButton(copyBtn, title: "📋 Copy", tint: Theme.greenLive, bg: Theme.elevated)
        copyBtn.addTarget(self, action: #selector(onCopyTapped), for: .touchUpInside)

        let row1 = UIStackView(arrangedSubviews: [saveBtn, speakBtn, copyBtn])
        row1.axis = .horizontal
        row1.spacing = 8
        row1.distribution = .fillEqually

        configureChipButton(pronunBtn, title: "🎯 Luyện đọc câu này", tint: Theme.textPrimary, bg: Theme.elevated)
        pronunBtn.addTarget(self, action: #selector(onPronunTapped), for: .touchUpInside)

        configureChipButton(insertBtn, title: "💬 Đưa vào Transcript", tint: Theme.textPrimary, bg: Theme.elevated)
        insertBtn.addTarget(self, action: #selector(onInsertTapped), for: .touchUpInside)

        let row2 = UIStackView(arrangedSubviews: [pronunBtn, insertBtn])
        row2.axis = .horizontal
        row2.spacing = 8
        row2.distribution = .fillEqually

        let stack = UIStackView(arrangedSubviews: [
            resultBadgeLabel,
            resultEnglishLabel,
            resultPhoneticLabel,
            resultVietnameseLabel,
            resultNoteLabel,
            row1,
            row2
        ])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        resultCard.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: resultCard.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: resultCard.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: resultCard.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: resultCard.bottomAnchor, constant: -14)
        ])
    }

    private func configureChipButton(_ btn: UIButton, title: String, tint: UIColor, bg: UIColor) {
        btn.setTitle(title, for: .normal)
        btn.setTitleColor(tint, for: .normal)
        btn.backgroundColor = bg
        btn.layer.cornerRadius = 9
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
        btn.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
    }

    private func updateModeUI() {
        let isCorrection = modeSegment.selectedSegmentIndex == 1
        if isCorrection {
            helperLabel.text = "Gõ câu tiếng Anh của bạn — app sẽ sửa tự nhiên để giao tiếp, hiện nghĩa tiếng Việt, giải thích chỗ sửa và tự động Copy sẵn."
            placeholderLabel.text = "Ví dụ: I very like this movie, how about you think?"
            actionBtn.setTitle("✨ Sửa câu & Tự động Copy", for: .normal)
            actionBtn.backgroundColor = Theme.greenLive
        } else {
            helperLabel.text = "Gõ câu tiếng Việt — app dịch sang tiếng Anh tự nhiên, tự động Copy sẵn để bạn dán ngay và có thể lưu để ôn tập."
            placeholderLabel.text = "Ví dụ: Hôm nay bạn có rảnh nói chuyện một chút không?"
            actionBtn.setTitle("🚀 Dịch sang Tiếng Anh & Tự Copy", for: .normal)
            actionBtn.backgroundColor = Theme.htBlue
        }
        placeholderLabel.isHidden = !inputTextView.text.isEmpty
    }

    func textViewDidChange(_ textView: UITextView) {
        placeholderLabel.isHidden = !textView.text.isEmpty
    }

    @objc private func onModeChanged() {
        statusLabel.isHidden = true
        updateModeUI()
    }

    @objc private func onPasteTapped() {
        if let clip = UIPasteboard.general.string, !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            inputTextView.text = clip
            placeholderLabel.isHidden = true
        } else {
            showToast("Clipboard đang trống", isWarning: true)
        }
    }

    @objc private func onClearTapped() {
        inputTextView.text = ""
        placeholderLabel.isHidden = false
        statusLabel.isHidden = true
        resultCard.isHidden = true
    }

    @objc private func onActionTapped() {
        let raw = inputTextView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            statusLabel.text = "⚠ Hãy nhập nội dung trước."
            statusLabel.isHidden = false
            return
        }
        view.endEditing(true)
        statusLabel.isHidden = true
        setLoading(true)

        if modeSegment.selectedSegmentIndex == 0 {
            let geminiKey = UserDefaults.standard.string(forKey: "gemini_api_key")
            TranslationManager.shared.translateViToTargetWithPhonetic(
                vietnameseText: raw,
                geminiApiKey: geminiKey,
                onPolish: { [weak self] polishedEn, polishedPh in
                    self?.applyTranslationResult(en: polishedEn, vi: raw, phonetic: polishedPh, note: "")
                },
                completion: { [weak self] en, ph in
                    self?.setLoading(false)
                    guard !en.isEmpty else {
                        self?.statusLabel.text = "⚠ Không dịch được lúc này. Hãy kiểm tra mạng."
                        self?.statusLabel.isHidden = false
                        return
                    }
                    self?.applyTranslationResult(en: en, vi: raw, phonetic: ph, note: "")
                }
            )
        } else {
            let geminiKey = UserDefaults.standard.string(forKey: "gemini_api_key")
            TranslationManager.shared.correctConversationalEnglish(raw, geminiApiKey: geminiKey) { [weak self] result in
                guard let self = self else { return }
                self.setLoading(false)
                guard let res = result else {
                    self.statusLabel.text = "⚠ Không chỉnh sửa được lúc này. Hãy kiểm tra mạng."
                    self.statusLabel.isHidden = false
                    return
                }
                self.applyTranslationResult(
                    en: res.correctedEnglish,
                    vi: res.vietnameseMeaning,
                    phonetic: PhoneticHelper.shared.pronounceEnglishSentence(res.correctedEnglish),
                    note: res.explanationVi,
                    isCorrection: true
                )
            }
        }
    }

    private func applyTranslationResult(en: String, vi: String, phonetic: String, note: String, isCorrection: Bool = false) {
        currentEnglish = en
        currentVietnamese = vi
        currentPhonetic = phonetic

        UIPasteboard.general.string = en
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        resultBadgeLabel.text = isCorrection
            ? "✓ ĐÃ SỬA & TỰ ĐỘNG COPY CÂU TIẾNG ANH"
            : "✓ ĐÃ DỊCH & TỰ ĐỘNG COPY CÂU TIẾNG ANH"
        resultEnglishLabel.text = "🇺🇸 \(en)"
        resultPhoneticLabel.text = phonetic.isEmpty ? "" : "🗣 \(phonetic)"
        resultPhoneticLabel.isHidden = phonetic.isEmpty
        resultVietnameseLabel.text = vi.isEmpty ? "" : "🇻🇳 \(vi)"
        resultVietnameseLabel.isHidden = vi.isEmpty
        resultNoteLabel.text = note.isEmpty ? "" : "💡 \(note)"
        resultNoteLabel.isHidden = note.isEmpty

        refreshSaveButtonState()
        resultCard.isHidden = false
        showToast("✓ Đã tự động Copy câu Tiếng Anh")
    }

    private func refreshSaveButtonState() {
        let saved = SavedSentenceStore.shared.contains(english: currentEnglish)
        saveBtn.setTitle(saved ? "★ Đã lưu câu" : "🔖 Lưu để ôn", for: .normal)
    }

    private func setLoading(_ loading: Bool) {
        actionBtn.isEnabled = !loading
        actionBtn.alpha = loading ? 0.65 : 1.0
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    @objc private func onSaveTapped() {
        guard !currentEnglish.isEmpty else { return }
        if SavedSentenceStore.shared.contains(english: currentEnglish) {
            SavedSentenceStore.shared.delete(english: currentEnglish)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            refreshSaveButtonState()
            showToast("🗑 Đã bỏ lưu câu")
            return
        }
        SavedSentenceStore.shared.save(english: currentEnglish, vietnamese: currentVietnamese)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        refreshSaveButtonState()
        showToast("✓ Đã lưu câu vào danh sách ôn tập")
    }

    @objc private func onSpeakTapped() {
        guard !currentEnglish.isEmpty else { return }
        if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
        SpeechManager.shared.prepareAudioSessionForSamplePlayback()
        let utter = AVSpeechUtterance(string: currentEnglish)
        utter.voice = AVSpeechSynthesisVoice(language: "en-US")
        utter.rate = 0.46
        utter.volume = 1.0
        tts.speak(utter)
    }

    @objc private func onCopyTapped() {
        guard !currentEnglish.isEmpty else { return }
        UIPasteboard.general.string = currentEnglish
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast("✓ Đã Copy câu Tiếng Anh")
    }

    @objc private func onPronunTapped() {
        guard !currentEnglish.isEmpty else { return }
        let en = currentEnglish
        dismiss(animated: true) { [weak self] in
            self?.onOpenPronunciation?(en)
        }
    }

    @objc private func onInsertTapped() {
        guard !currentEnglish.isEmpty else { return }
        let en = currentEnglish
        let vi = currentVietnamese
        let ph = currentPhonetic
        dismiss(animated: true) { [weak self] in
            self?.onInsertToTranscript?(en, vi, ph)
        }
    }

    @objc private func onOpenSavedTapped() {
        let vc = SavedSentencesViewController()
        vc.onSelectSentence = { [weak self] item in
            self?.dismiss(animated: true) { [weak self] in
                self?.onOpenPronunciation?(item.english)
            }
        }
        navigationController?.pushViewController(vc, animated: true)
    }

    @objc private func onCloseTapped() {
        dismiss(animated: true)
    }

    private func showToast(_ message: String, isWarning: Bool = false) {
        toastLabel.text = "  \(message)  "
        toastLabel.backgroundColor = isWarning
            ? Theme.coral.withAlphaComponent(0.95)
            : Theme.greenLive.withAlphaComponent(0.95)
        toastLabel.alpha = 1.0
        UIView.animate(withDuration: 0.35, delay: 1.5, options: [.curveEaseOut]) { [weak self] in
            self?.toastLabel.alpha = 0
        }
    }
}
