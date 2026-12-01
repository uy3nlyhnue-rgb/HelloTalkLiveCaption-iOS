import UIKit
import AVFoundation

final class MainViewController: UIViewController {

    private struct TranscriptTurn {
        let english: String
        var vietnamese: String
        let accentColor: UIColor
    }

    private let ttsSynth = AVSpeechSynthesizer()
    private let segmenter = SmartSentenceSegmenter()

    private var isRunning = false
    private var fontSizePt: CGFloat = 18
    private var speakerParity = false
    private var pendingTurnBreak = false

    private var currentActiveEn = ""
    private var currentActiveVi = ""
    private var lastCommittedEn: String?
    private var lastCommittedVi: String?
    private var historyTurns: [TranscriptTurn] = []

    // UI Components
    private let headerStack: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 8
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.text = "HT Live Caption (iPhone)"
        l.textColor = .white
        l.font = UIFont.systemFont(ofSize: 20, weight: .bold)
        return l
    }()

    private let apiKeyButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("⚙ AI Key", for: .normal)
        b.setTitleColor(UIColor(red: 255/255, green: 215/255, blue: 64/255, alpha: 1.0), for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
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

    private let fontSliderRow: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 10
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let fontLabel: UILabel = {
        let l = UILabel()
        l.text = "Cỡ chữ PiP: 18pt"
        l.textColor = UIColor(white: 0.85, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 13, weight: .medium)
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
        l.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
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
        b.setTitle("🎙 Giữ Nói Việt→Anh", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        b.backgroundColor = UIColor(white: 0.22, alpha: 1.0)
        b.layer.cornerRadius = 12
        return b
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 18/255, green: 18/255, blue: 18/255, alpha: 1.0)
        loadPreferences()
        setupLayout()
        wireLogic()
    }

    private func loadPreferences() {
        let savedFont = UserDefaults.standard.double(forKey: "pip_font_pt")
        if savedFont >= 14 && savedFont <= 28 {
            fontSizePt = CGFloat(savedFont)
        }
        fontSlider.value = Float(fontSizePt)
        fontLabel.text = "Cỡ chữ PiP: \(Int(fontSizePt))pt"
        PiPManager.shared.contentVC.applyFontSize(fontSizePt)
    }

    private func setupLayout() {
        headerStack.addArrangedSubview(titleLabel)
        headerStack.addArrangedSubview(apiKeyButton)

        fontSliderRow.addArrangedSubview(fontLabel)
        fontSliderRow.addArrangedSubview(fontSlider)

        actionRow.addArrangedSubview(toggleButton)
        actionRow.addArrangedSubview(pttButton)

        [headerStack, previewContainer, fontSliderRow, transcriptScroll, quickReplyScroll, pttBannerLabel, actionRow].forEach {
            view.addSubview($0)
        }

        let pipContent = PiPManager.shared.contentVC
        addChild(pipContent)
        previewContainer.addSubview(pipContent.view)
        pipContent.view.frame = previewContainer.bounds
        pipContent.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pipContent.didMove(toParent: self)

        transcriptScroll.addSubview(transcriptStack)
        quickReplyScroll.addSubview(quickReplyStack)

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: g.topAnchor, constant: 10),
            headerStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            previewContainer.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 12),
            previewContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            previewContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            previewContainer.heightAnchor.constraint(equalToConstant: 145),

            fontSliderRow.topAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: 10),
            fontSliderRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            fontSliderRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            transcriptScroll.topAnchor.constraint(equalTo: fontSliderRow.bottomAnchor, constant: 10),
            transcriptScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            transcriptScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            transcriptStack.topAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.topAnchor, constant: 10),
            transcriptStack.leadingAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.leadingAnchor, constant: 10),
            transcriptStack.trailingAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.trailingAnchor, constant: -10),
            transcriptStack.bottomAnchor.constraint(equalTo: transcriptScroll.contentLayoutGuide.bottomAnchor, constant: -10),
            transcriptStack.widthAnchor.constraint(equalTo: transcriptScroll.frameLayoutGuide.widthAnchor, constant: -20),

            quickReplyScroll.topAnchor.constraint(equalTo: transcriptScroll.bottomAnchor, constant: 10),
            quickReplyScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            quickReplyScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            quickReplyScroll.heightAnchor.constraint(equalToConstant: 56),

            quickReplyStack.topAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.topAnchor),
            quickReplyStack.leadingAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.leadingAnchor),
            quickReplyStack.trailingAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.trailingAnchor),
            quickReplyStack.bottomAnchor.constraint(equalTo: quickReplyScroll.contentLayoutGuide.bottomAnchor),

            pttBannerLabel.topAnchor.constraint(equalTo: quickReplyScroll.bottomAnchor, constant: 6),
            pttBannerLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            pttBannerLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            actionRow.topAnchor.constraint(equalTo: pttBannerLabel.bottomAnchor, constant: 8),
            actionRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            actionRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            actionRow.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -12),
            actionRow.heightAnchor.constraint(equalToConstant: 50)
        ])
    }

    private func wireLogic() {
        PiPManager.shared.setupPiP(with: previewContainer)

        fontSlider.addTarget(self, action: #selector(onFontChanged), for: .valueChanged)
        apiKeyButton.addTarget(self, action: #selector(onApiKeyTapped), for: .touchUpInside)
        toggleButton.addTarget(self, action: #selector(onToggleLiveTapped), for: .touchUpInside)

        pttButton.addTarget(self, action: #selector(onPttTouchDown), for: .touchDown)
        pttButton.addTarget(self, action: #selector(onPttTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])

        SpeechManager.shared.onPartialSpeech = { [weak self] raw in
            self?.segmenter.onPartial(raw, filterFillers: true)
        }
        SpeechManager.shared.onFinalSpeech = { [weak self] raw in
            self?.segmenter.onFinal(raw, filterFillers: true)
        }
        SpeechManager.shared.onSpeakerTurnPause = { [weak self] in
            self?.pendingTurnBreak = true
        }
        SpeechManager.shared.onVietnamesePttPartial = { [weak self] viText in
            self?.pttBannerLabel.isHidden = false
            self?.pttBannerLabel.text = "🎙 Bạn đang nói: \"\(viText)\""
        }

        segmenter.onActiveClauseChanged = { [weak self] activeEn in
            guard let self = self else { return }
            self.currentActiveEn = activeEn
            PiPManager.shared.contentVC.updateActiveCaption(english: activeEn, vietnamese: self.currentActiveVi)

            TranslationManager.shared.translatePartialDebounced(text: activeEn) { [weak self] vi in
                guard let self = self, self.currentActiveEn == activeEn else { return }
                self.currentActiveVi = vi
                PiPManager.shared.contentVC.updateActiveCaption(english: activeEn, vietnamese: vi)
            }
        }

        segmenter.onSentenceCommitted = { [weak self] finalEn in
            self?.commitFinalSentence(finalEn)
        }
    }

    private func commitFinalSentence(_ finalEn: String) {
        if pendingTurnBreak && !historyTurns.isEmpty {
            speakerParity.toggle()
        }
        pendingTurnBreak = false

        let accent = speakerParity
            ? UIColor(red: 255/255, green: 213/255, blue: 79/255, alpha: 1.0)
            : UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)

        let previewVi = currentActiveVi.isEmpty ? "..." : currentActiveVi
        let idx = historyTurns.count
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

        let prevContext = idx > 0 ? historyTurns[min(idx - 1, historyTurns.count - 1)].english : nil
        TranslationManager.shared.translateFinal(text: finalEn, contextSentence: prevContext) { [weak self] vi in
            guard let self = self else { return }
            self.lastCommittedVi = vi
            if let matchIdx = self.historyTurns.lastIndex(where: { $0.english == finalEn }) {
                self.historyTurns[matchIdx].vietnamese = vi
                self.renderTranscriptHistory()
            }
            PiPManager.shared.contentVC.updateActiveCaption(english: finalEn, vietnamese: vi)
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

            let enLbl = UILabel()
            enLbl.text = turn.english
            enLbl.textColor = .white
            enLbl.font = UIFont.systemFont(ofSize: 15, weight: .bold)
            enLbl.numberOfLines = 0

            let viLbl = UILabel()
            viLbl.text = turn.vietnamese
            viLbl.textColor = UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
            viLbl.font = UIFont.systemFont(ofSize: 14, weight: .regular)
            viLbl.numberOfLines = 0

            textCol.addArrangedSubview(enLbl)
            textCol.addArrangedSubview(viLbl)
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

    private func renderQuickReplies(_ replies: [QuickReply]) {
        quickReplyStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for reply in replies {
            let btn = UIButton(type: .system)
            btn.backgroundColor = UIColor(white: 0.18, alpha: 1.0)
            btn.layer.cornerRadius = 10
            btn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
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
        fontLabel.text = "Cỡ chữ PiP: \(Int(fontSizePt))pt"
        UserDefaults.standard.set(Double(fontSizePt), forKey: "pip_font_pt")
        PiPManager.shared.contentVC.applyFontSize(fontSizePt)
    }

    @objc private func onApiKeyTapped() {
        let alert = UIAlertController(title: "Gemini API Key (Tùy chọn)", message: "Dán API Key miễn phí để nâng cấp gợi ý câu trả lời AI.", preferredStyle: .alert)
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
                self.toggleButton.setTitle("Dừng Live Caption", for: .normal)
                self.toggleButton.backgroundColor = UIColor(red: 255/255, green: 82/255, blue: 82/255, alpha: 1.0)
            } catch {
                self.pttBannerLabel.isHidden = false
                self.pttBannerLabel.text = "Lỗi thu âm: \(error.localizedDescription)"
            }
        }
    }

    @objc private func onPttTouchDown() {
        guard isRunning else {
            pttBannerLabel.isHidden = false
            pttBannerLabel.text = "Hãy bấm 'Bắt Đầu Live (PiP)' trước khi nói Việt→Anh!"
            return
        }
        pttButton.setTitle("🔴 Đang nghe tiếng Việt...", for: .normal)
        pttButton.backgroundColor = UIColor(red: 214/255, green: 48/255, blue: 49/255, alpha: 1.0)
        SpeechManager.shared.startVietnamesePtt()
    }

    @objc private func onPttTouchUp() {
        pttButton.setTitle("🎙 Giữ Nói Việt→Anh", for: .normal)
        pttButton.backgroundColor = UIColor(white: 0.22, alpha: 1.0)
        guard isRunning else { return }

        let viSpoken = SpeechManager.shared.finishVietnamesePtt()
        guard !viSpoken.isEmpty else { return }

        pttBannerLabel.isHidden = false
        pttBannerLabel.text = "⚡ Đang dịch: \"\(viSpoken)\"..."
        TranslationManager.shared.translateViToEn(vietnameseText: viSpoken) { [weak self] enText in
            self?.pttBannerLabel.text = "💬 Đọc vào mic: \(enText)"
        }
    }
}
