import UIKit
import AVFoundation

final class ReviewQuizViewController: UIViewController {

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
    private var questions: [ReviewQuestion] = []
    private var currentIndex = 0
    private var correctCount = 0
    private var hasAnsweredCurrent = false
    private var isRecordingPronun = false

    // Word builder state
    private var selectedTokenIndices: [Int] = []
    private var builderTokenButtons: [UIButton] = []

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let progressLabel = UILabel()
    private let progressBar = UIProgressView(progressViewStyle: .default)
    private let cardView = UIView()
    private let kindBadgeLabel = UILabel()
    private let promptMainLabel = UILabel()
    private let promptSubLabel = UILabel()
    private let speakBtn = UIButton(type: .system)
    private let interactiveArea = UIStackView()
    private let feedbackLabel = UILabel()
    private let nextBtn = UIButton(type: .system)

    // Pronunciation controls
    private let micBtn = UIButton(type: .system)
    private let heardLabel = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.bgPrimary
        title = "📝 Ôn tập Từ & Câu"

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "Đóng",
            style: .plain,
            target: self,
            action: #selector(onCloseTapped)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "🔄 Đổi bài",
            style: .plain,
            target: self,
            action: #selector(onRestartTapped)
        )

        setupLayout()
        loadNewDeck()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopMicIfNeeded()
        if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
    }

    private func stopMicIfNeeded() {
        if isRecordingPronun {
            _ = SpeechManager.shared.finishEnglishPronunciationCheck()
            isRecordingPronun = false
        }
    }

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 16),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24)
        ])

        progressLabel.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        progressLabel.textColor = Theme.textMuted
        contentStack.addArrangedSubview(progressLabel)

        progressBar.progressTintColor = Theme.htBlue
        progressBar.trackTintColor = Theme.elevated
        progressBar.layer.cornerRadius = 3
        progressBar.clipsToBounds = true
        contentStack.addArrangedSubview(progressBar)

        cardView.backgroundColor = Theme.surface
        cardView.layer.cornerRadius = 16
        cardView.layer.borderWidth = 1
        cardView.layer.borderColor = Theme.border.cgColor

        let cardStack = UIStackView()
        cardStack.axis = .vertical
        cardStack.spacing = 12
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(cardStack)
        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 16),
            cardStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 16),
            cardStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -16),
            cardStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -16)
        ])

        kindBadgeLabel.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        kindBadgeLabel.textColor = Theme.htBlue
        cardStack.addArrangedSubview(kindBadgeLabel)

        promptMainLabel.font = UIFont.systemFont(ofSize: 19, weight: .bold)
        promptMainLabel.textColor = Theme.textPrimary
        promptMainLabel.numberOfLines = 0
        cardStack.addArrangedSubview(promptMainLabel)

        promptSubLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        promptSubLabel.textColor = Theme.amber
        promptSubLabel.numberOfLines = 0
        cardStack.addArrangedSubview(promptSubLabel)

        speakBtn.setTitle("🔊 Nghe phát âm mẫu", for: .normal)
        speakBtn.setTitleColor(Theme.htBlue, for: .normal)
        speakBtn.backgroundColor = Theme.elevated
        speakBtn.layer.cornerRadius = 10
        speakBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        speakBtn.contentEdgeInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        speakBtn.addTarget(self, action: #selector(onSpeakTapped), for: .touchUpInside)
        let speakRow = UIStackView(arrangedSubviews: [speakBtn, UIView()])
        speakRow.axis = .horizontal
        cardStack.addArrangedSubview(speakRow)

        interactiveArea.axis = .vertical
        interactiveArea.spacing = 10
        cardStack.addArrangedSubview(interactiveArea)

        feedbackLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        feedbackLabel.numberOfLines = 0
        feedbackLabel.isHidden = true
        cardStack.addArrangedSubview(feedbackLabel)

        contentStack.addArrangedSubview(cardView)

        nextBtn.setTitle("Câu tiếp theo →", for: .normal)
        nextBtn.setTitleColor(.white, for: .normal)
        nextBtn.backgroundColor = Theme.htBlue
        nextBtn.layer.cornerRadius = 12
        nextBtn.titleLabel?.font = UIFont.systemFont(ofSize: 15.5, weight: .bold)
        nextBtn.heightAnchor.constraint(equalToConstant: 46).isActive = true
        nextBtn.isHidden = true
        nextBtn.addTarget(self, action: #selector(onNextTapped), for: .touchUpInside)
        contentStack.addArrangedSubview(nextBtn)
    }

    private func loadNewDeck() {
        stopMicIfNeeded()
        let sentences = SavedSentenceStore.shared.loadAll()
        let vocab = VocabularyStore.shared.loadAll()
        questions = ReviewQuizEngine.buildDeck(sentences: sentences, vocab: vocab, maxCount: 10)
        currentIndex = 0
        correctCount = 0
        renderCurrentState()
    }

    private func renderCurrentState() {
        interactiveArea.arrangedSubviews.forEach {
            interactiveArea.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        feedbackLabel.isHidden = true
        nextBtn.isHidden = true
        hasAnsweredCurrent = false
        selectedTokenIndices.removeAll()
        builderTokenButtons.removeAll()

        guard !questions.isEmpty else {
            progressLabel.text = "Chưa có dữ liệu ôn tập"
            progressBar.progress = 0
            kindBadgeLabel.text = "📚 KHO TỪ & CÂU ĐANG TRỐNG"
            promptMainLabel.text = "Bạn chưa lưu từ hoặc câu nào để tạo bài tập."
            promptSubLabel.text = "Hãy chạm vào từ ở phụ đề, hoặc lưu câu ở mục ⌨️ Dịch nhanh / 🎯 Phát âm rồi quay lại ôn tập nhé!"
            speakBtn.isHidden = true
            return
        }

        guard currentIndex < questions.count else {
            renderCompletion()
            return
        }

        speakBtn.isHidden = false
        let q = questions[currentIndex]
        progressLabel.text = "Câu \(currentIndex + 1) / \(questions.count)  •  Đúng: \(correctCount)"
        progressBar.setProgress(Float(currentIndex) / Float(questions.count), animated: true)

        switch q.kind {
        case .multipleChoice:
            kindBadgeLabel.text = "1️⃣ TRẮC NGHIỆM CHỌN NGHĨA"
            promptMainLabel.text = q.entry.english
            let phon = PhoneticHelper.shared.pronounceEnglishSentence(q.entry.english)
            promptSubLabel.text = phon.isEmpty ? "Chọn nghĩa tiếng Việt đúng nhất:" : "🗣 \(phon)"
            promptSubLabel.textColor = Theme.htBlue
            renderMultipleChoice(q)

        case .wordBuilder:
            kindBadgeLabel.text = q.entry.isSentence ? "2️⃣ SẮP XẾP CÂU TIẾNG ANH" : "2️⃣ GHÉP TỪ TIẾNG ANH"
            promptMainLabel.text = "🇻🇳 \(q.entry.vietnamese)"
            promptSubLabel.text = "Chạm các mảnh bên dưới theo đúng thứ tự:"
            promptSubLabel.textColor = Theme.textMuted
            renderWordBuilder(q)

        case .pronunciation:
            kindBadgeLabel.text = "3️⃣ LUYỆN ĐỌC PHÁT ÂM"
            promptMainLabel.text = q.entry.english
            let phon = PhoneticHelper.shared.pronounceEnglishSentence(q.entry.english)
            var subParts: [String] = []
            if !q.entry.vietnamese.isEmpty { subParts.append("🇻🇳 \(q.entry.vietnamese)") }
            if !phon.isEmpty { subParts.append("🗣 \(phon)") }
            promptSubLabel.text = subParts.joined(separator: "\n")
            promptSubLabel.textColor = Theme.amber
            renderPronunciation(q)
        }
    }

    private func renderMultipleChoice(_ q: ReviewQuestion) {
        for (idx, choice) in q.choices.enumerated() {
            let btn = UIButton(type: .system)
            btn.tag = idx
            btn.setTitle(choice, for: .normal)
            btn.setTitleColor(Theme.textPrimary, for: .normal)
            btn.backgroundColor = Theme.elevated
            btn.layer.cornerRadius = 10
            btn.layer.borderWidth = 1
            btn.layer.borderColor = Theme.border.cgColor
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 14.5, weight: .semibold)
            btn.titleLabel?.numberOfLines = 0
            btn.contentHorizontalAlignment = .leading
            btn.contentEdgeInsets = UIEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
            btn.addTarget(self, action: #selector(onChoiceTapped(_:)), for: .touchUpInside)
            interactiveArea.addArrangedSubview(btn)
        }
    }

    @objc private func onChoiceTapped(_ sender: UIButton) {
        guard !hasAnsweredCurrent, currentIndex < questions.count else { return }
        hasAnsweredCurrent = true
        let q = questions[currentIndex]
        let isCorrect = sender.tag == q.correctChoiceIndex
        if isCorrect { correctCount += 1 }

        for case let btn as UIButton in interactiveArea.arrangedSubviews {
            btn.isEnabled = false
            if btn.tag == q.correctChoiceIndex {
                btn.backgroundColor = Theme.greenLive.withAlphaComponent(0.22)
                btn.layer.borderColor = Theme.greenLive.cgColor
            } else if btn.tag == sender.tag && !isCorrect {
                btn.backgroundColor = Theme.coral.withAlphaComponent(0.22)
                btn.layer.borderColor = Theme.coral.cgColor
            }
        }

        UIImpactFeedbackGenerator(style: isCorrect ? .light : .medium).impactOccurred()
        feedbackLabel.text = isCorrect ? "✓ Chính xác!" : "✕ Chưa đúng. Đáp án: \(q.choices[q.correctChoiceIndex])"
        feedbackLabel.textColor = isCorrect ? Theme.greenLive : Theme.coral
        feedbackLabel.isHidden = false
        nextBtn.isHidden = false
        if isCorrect && q.entry.isSentence {
            SavedSentenceStore.shared.incrementPracticeCount(english: q.entry.english)
        }
    }

    private func renderWordBuilder(_ q: ReviewQuestion) {
        let answerLabel = UILabel()
        answerLabel.tag = 9001
        answerLabel.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        answerLabel.textColor = Theme.textPrimary
        answerLabel.backgroundColor = Theme.bgPrimary
        answerLabel.layer.cornerRadius = 10
        answerLabel.layer.borderWidth = 1
        answerLabel.layer.borderColor = Theme.border.cgColor
        answerLabel.clipsToBounds = true
        answerLabel.numberOfLines = 0
        answerLabel.textAlignment = .center
        answerLabel.text = "  (Chạm các mảnh bên dưới để ghép)  "
        answerLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
        interactiveArea.addArrangedSubview(answerLabel)

        let chipGrid = UIStackView()
        chipGrid.axis = .vertical
        chipGrid.spacing = 8

        var rowStack = UIStackView()
        rowStack.axis = .horizontal
        rowStack.spacing = 8
        rowStack.distribution = .fillEqually
        var itemsInRow = 0
        let perRow = q.entry.isSentence ? 3 : 4

        for (idx, token) in q.shuffledTokens.enumerated() {
            let btn = UIButton(type: .system)
            btn.tag = idx
            btn.setTitle(token, for: .normal)
            btn.setTitleColor(Theme.textPrimary, for: .normal)
            btn.backgroundColor = Theme.elevated
            btn.layer.cornerRadius = 9
            btn.layer.borderWidth = 1
            btn.layer.borderColor = Theme.border.cgColor
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
            btn.titleLabel?.adjustsFontSizeToFitWidth = true
            btn.contentEdgeInsets = UIEdgeInsets(top: 9, left: 6, bottom: 9, right: 6)
            btn.addTarget(self, action: #selector(onTokenChipTapped(_:)), for: .touchUpInside)
            builderTokenButtons.append(btn)

            rowStack.addArrangedSubview(btn)
            itemsInRow += 1
            if itemsInRow >= perRow {
                chipGrid.addArrangedSubview(rowStack)
                rowStack = UIStackView()
                rowStack.axis = .horizontal
                rowStack.spacing = 8
                rowStack.distribution = .fillEqually
                itemsInRow = 0
            }
        }
        if itemsInRow > 0 {
            chipGrid.addArrangedSubview(rowStack)
        }
        interactiveArea.addArrangedSubview(chipGrid)

        let resetBtn = UIButton(type: .system)
        resetBtn.setTitle("↺ Chọn lại", for: .normal)
        resetBtn.setTitleColor(Theme.textMuted, for: .normal)
        resetBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        resetBtn.addTarget(self, action: #selector(onResetBuilderTapped), for: .touchUpInside)

        let checkBtn = UIButton(type: .system)
        checkBtn.setTitle("✓ Kiểm tra", for: .normal)
        checkBtn.setTitleColor(.white, for: .normal)
        checkBtn.backgroundColor = Theme.greenLive
        checkBtn.layer.cornerRadius = 9
        checkBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
        checkBtn.contentEdgeInsets = UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        checkBtn.addTarget(self, action: #selector(onCheckBuilderTapped), for: .touchUpInside)

        let controls = UIStackView(arrangedSubviews: [resetBtn, UIView(), checkBtn])
        controls.axis = .horizontal
        interactiveArea.addArrangedSubview(controls)
    }

    @objc private func onTokenChipTapped(_ sender: UIButton) {
        guard !hasAnsweredCurrent, currentIndex < questions.count else { return }
        let idx = sender.tag
        if let existing = selectedTokenIndices.firstIndex(of: idx) {
            selectedTokenIndices.remove(at: existing)
            sender.alpha = 1.0
            sender.backgroundColor = Theme.elevated
        } else {
            selectedTokenIndices.append(idx)
            sender.alpha = 0.45
            sender.backgroundColor = Theme.htBlue.withAlphaComponent(0.25)
        }
        updateBuilderAnswerPreview()
    }

    @objc private func onResetBuilderTapped() {
        guard !hasAnsweredCurrent else { return }
        selectedTokenIndices.removeAll()
        for btn in builderTokenButtons {
            btn.alpha = 1.0
            btn.backgroundColor = Theme.elevated
        }
        updateBuilderAnswerPreview()
    }

    private func updateBuilderAnswerPreview() {
        guard currentIndex < questions.count,
              let lbl = interactiveArea.viewWithTag(9001) as? UILabel else { return }
        let q = questions[currentIndex]
        if selectedTokenIndices.isEmpty {
            lbl.text = "  (Chạm các mảnh bên dưới để ghép)  "
        } else {
            let sep = q.entry.isSentence ? " " : ""
            lbl.text = selectedTokenIndices.map { q.shuffledTokens[$0] }.joined(separator: sep)
        }
    }

    @objc private func onCheckBuilderTapped() {
        guard !hasAnsweredCurrent, currentIndex < questions.count else { return }
        let q = questions[currentIndex]
        guard !selectedTokenIndices.isEmpty else { return }
        hasAnsweredCurrent = true

        let sep = q.entry.isSentence ? " " : ""
        let userAnswer = selectedTokenIndices.map { q.shuffledTokens[$0] }.joined(separator: sep)
        let expected = q.expectedTokens.joined(separator: sep)
        let isCorrect = userAnswer.caseInsensitiveCompare(expected) == .orderedSame
        if isCorrect {
            correctCount += 1
            if q.entry.isSentence {
                SavedSentenceStore.shared.incrementPracticeCount(english: q.entry.english)
            }
        }
        UIImpactFeedbackGenerator(style: isCorrect ? .light : .medium).impactOccurred()
        feedbackLabel.text = isCorrect ? "✓ Chính xác! \"\(q.entry.english)\"" : "✕ Đáp án đúng: \"\(q.entry.english)\""
        feedbackLabel.textColor = isCorrect ? Theme.greenLive : Theme.coral
        feedbackLabel.isHidden = false
        nextBtn.isHidden = false
    }

    private func renderPronunciation(_ q: ReviewQuestion) {
        heardLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        heardLabel.textColor = Theme.textMuted
        heardLabel.numberOfLines = 0
        heardLabel.text = "Nhấn Mic rồi đọc to câu/từ trên:"
        interactiveArea.addArrangedSubview(heardLabel)

        micBtn.setTitle("🎙 Bấm để đọc & Chấm điểm", for: .normal)
        micBtn.setTitleColor(.white, for: .normal)
        micBtn.backgroundColor = Theme.htBlue
        micBtn.layer.cornerRadius = 11
        micBtn.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        micBtn.heightAnchor.constraint(equalToConstant: 44).isActive = true
        micBtn.removeTarget(nil, action: nil, for: .allEvents)
        micBtn.addTarget(self, action: #selector(onPronunMicTapped), for: .touchUpInside)
        interactiveArea.addArrangedSubview(micBtn)

        let skipBtn = UIButton(type: .system)
        skipBtn.setTitle("Bỏ qua câu đọc này →", for: .normal)
        skipBtn.setTitleColor(Theme.textMuted, for: .normal)
        skipBtn.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        skipBtn.addTarget(self, action: #selector(onNextTapped), for: .touchUpInside)
        interactiveArea.addArrangedSubview(skipBtn)
    }

    @objc private func onPronunMicTapped() {
        guard currentIndex < questions.count else { return }
        if isRecordingPronun {
            let (text, segs) = SpeechManager.shared.finishEnglishPronunciationCheck()
            isRecordingPronun = false
            micBtn.setTitle("🎙 Đọc lại", for: .normal)
            micBtn.backgroundColor = Theme.htBlue
            evaluatePronunResult(heard: text, segments: segs)
            return
        }

        if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
        SpeechManager.shared.onEnglishCheckPartial = { [weak self] text, _ in
            self?.heardLabel.text = "🎙 Đang nghe: \"\(text)\""
        }
        SpeechManager.shared.onEnglishCheckAutoFinish = { [weak self] text, segs in
            guard let self = self else { return }
            self.isRecordingPronun = false
            self.micBtn.setTitle("🎙 Đọc lại", for: .normal)
            self.micBtn.backgroundColor = Theme.htBlue
            self.evaluatePronunResult(heard: text, segments: segs)
        }
        SpeechManager.shared.onEnglishCheckError = { [weak self] err in
            guard let self = self else { return }
            self.isRecordingPronun = false
            self.micBtn.setTitle("🎙 Bấm để đọc & Chấm điểm", for: .normal)
            self.micBtn.backgroundColor = Theme.htBlue
            self.heardLabel.text = "⚠ \(err)"
        }

        isRecordingPronun = true
        micBtn.setTitle("⏹ Dừng & Chấm điểm", for: .normal)
        micBtn.backgroundColor = Theme.coral
        heardLabel.text = "🎙 Đang nghe..."
        SpeechManager.shared.startEnglishPronunciationCheck()
    }

    private func evaluatePronunResult(heard: String, segments: [PronunciationEvaluator.SpokenWordSegment]) {
        guard currentIndex < questions.count else { return }
        let q = questions[currentIndex]
        let eval = PronunciationEvaluator.evaluate(target: q.entry.english, heardText: heard, segments: segments)
        heardLabel.text = heard.isEmpty ? "Chưa nghe rõ giọng đọc." : "Bạn đọc: \"\(heard)\""
        let passed = eval.scorePercent >= 70
        if passed && !hasAnsweredCurrent {
            hasAnsweredCurrent = true
            correctCount += 1
            if q.entry.isSentence {
                SavedSentenceStore.shared.incrementPracticeCount(english: q.entry.english)
            }
        }
        feedbackLabel.text = "Điểm phát âm: \(eval.scorePercent)% — \(eval.summaryVi)"
        feedbackLabel.textColor = passed ? Theme.greenLive : Theme.amber
        feedbackLabel.isHidden = false
        nextBtn.isHidden = false
    }

    private func renderCompletion() {
        progressLabel.text = "Hoàn thành \(questions.count) / \(questions.count)"
        progressBar.setProgress(1.0, animated: true)
        speakBtn.isHidden = true
        kindBadgeLabel.text = "🎉 KẾT QUẢ ÔN TẬP"
        let pct = questions.isEmpty ? 0 : Int((Double(correctCount) / Double(questions.count)) * 100)
        promptMainLabel.text = "Đúng \(correctCount) / \(questions.count) câu (\(pct)%)"
        promptSubLabel.text = pct >= 80
            ? "Tuyệt vời! Bạn đã nhớ rất chắc các câu và từ đã lưu."
            : "Tiếp tục ôn thêm một lượt nữa để phản xạ nhanh hơn nhé!"
        promptSubLabel.textColor = Theme.textMuted

        let replayBtn = UIButton(type: .system)
        replayBtn.setTitle("🔄 Ôn tập lượt mới", for: .normal)
        replayBtn.setTitleColor(.white, for: .normal)
        replayBtn.backgroundColor = Theme.greenLive
        replayBtn.layer.cornerRadius = 11
        replayBtn.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        replayBtn.heightAnchor.constraint(equalToConstant: 44).isActive = true
        replayBtn.addTarget(self, action: #selector(onRestartTapped), for: .touchUpInside)
        interactiveArea.addArrangedSubview(replayBtn)
    }

    @objc private func onSpeakTapped() {
        guard currentIndex < questions.count else { return }
        let text = questions[currentIndex].entry.english
        if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
        SpeechManager.shared.prepareAudioSessionForSamplePlayback()
        let utter = AVSpeechUtterance(string: text)
        utter.voice = AVSpeechSynthesisVoice(language: "en-US")
        utter.rate = 0.45
        utter.volume = 1.0
        tts.speak(utter)
    }

    @objc private func onNextTapped() {
        stopMicIfNeeded()
        currentIndex += 1
        renderCurrentState()
    }

    @objc private func onRestartTapped() {
        loadNewDeck()
    }

    @objc private func onCloseTapped() {
        stopMicIfNeeded()
        dismiss(animated: true)
    }
}
