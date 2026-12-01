import UIKit
import WebKit
import AVFoundation

/// Dedicated In-App Bilingual YouTube Player for Soundcore R50i NC Bluetooth on iPhone 14 Plus:
/// - Top Half: Plays YouTube smoothly into Bluetooth earbuds in HD A2DP Stereo.
/// - Bottom Half: Synced scrolling English + Vietnamese transcript with tap-word dictionary + TTS + seek-to-sentence!
final class YouTubeBilingualViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {

    private var webView: WKWebView!
    private var cues: [SubtitleCue] = []
    private var activeCueIndex: Int = -1
    private var syncTimer: Timer?
    private let tts = AVSpeechSynthesizer()

    private var selectedWord = ""
    private var selectedWordVi = ""

    private let urlField: UITextField = {
        let tf = UITextField()
        tf.placeholder = "Dán link YouTube (VD: https://youtu.be/...) rồi bấm Mở"
        tf.textColor = .white
        tf.font = UIFont.systemFont(ofSize: 13)
        tf.backgroundColor = UIColor(white: 0.16, alpha: 1.0)
        tf.layer.cornerRadius = 8
        tf.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        tf.leftViewMode = .always
        tf.clearButtonMode = .whileEditing
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
        tf.returnKeyType = .go
        return tf
    }()

    private let loadBtn: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Mở", for: .normal)
        b.setTitleColor(.white, for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        b.backgroundColor = UIColor(red: 33/255, green: 150/255, blue: 243/255, alpha: 1.0)
        b.layer.cornerRadius = 8
        return b
    }()

    private let pasteBtn: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Dán", for: .normal)
        b.setTitleColor(UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0), for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        b.backgroundColor = UIColor(white: 0.18, alpha: 1.0)
        b.layer.cornerRadius = 8
        return b
    }()

    private let statusLabel: UILabel = {
        let l = UILabel()
        l.text = "🎧 Nghe YouTube trực tiếp qua Soundcore R50i NC + Phụ đề song ngữ tự đồng bộ"
        l.textColor = UIColor(red: 255/255, green: 215/255, blue: 64/255, alpha: 1.0)
        l.font = UIFont.systemFont(ofSize: 12, weight: .medium)
        l.numberOfLines = 2
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let wordTooltipBar: UIStackView = {
        let s = UIStackView()
        s.axis = .horizontal
        s.alignment = .center
        s.spacing = 6
        s.backgroundColor = UIColor(red: 30/255, green: 36/255, blue: 42/255, alpha: 1.0)
        s.layer.cornerRadius = 8
        s.isLayoutMarginsRelativeArrangement = true
        s.layoutMargins = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 8)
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

    private let btnSaveWord: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("★ Lưu", for: .normal)
        b.setTitleColor(UIColor(red: 255/255, green: 215/255, blue: 64/255, alpha: 1.0), for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        return b
    }()

    private let tableView = UITableView(frame: .zero, style: .plain)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 18/255, green: 18/255, blue: 18/255, alpha: 1.0)
        title = "Xem YouTube Song Ngữ"

        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Đóng", style: .plain, target: self, action: #selector(closeTapped))

        configurePlaybackAudioSession()
        setupViews()
        // Auto-detect if user already copied a YouTube link in clipboard!
        if let clip = UIPasteboard.general.string, YouTubeTranscriptFetcher.shared.extractVideoId(from: clip) != nil {
            urlField.text = clip
            loadEnteredYouTubeUrl()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        syncTimer?.invalidate()
        syncTimer = nil
    }

    private func configurePlaybackAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
        try? session.setActive(true)
    }

    private func setupViews() {
        let topBar = UIStackView(arrangedSubviews: [urlField, pasteBtn, loadBtn])
        topBar.axis = .horizontal
        topBar.spacing = 6
        topBar.translatesAutoresizingMaskIntoConstraints = false
        pasteBtn.widthAnchor.constraint(equalToConstant: 44).isActive = true
        loadBtn.widthAnchor.constraint(equalToConstant: 48).isActive = true

        urlField.delegate = self
        pasteBtn.addTarget(self, action: #selector(pasteTapped), for: .touchUpInside)
        loadBtn.addTarget(self, action: #selector(loadEnteredYouTubeUrl), for: .touchUpInside)

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: .zero, configuration: config)
        webView.backgroundColor = .black
        webView.translatesAutoresizingMaskIntoConstraints = false

        wordTooltipBar.addArrangedSubview(wordTooltipLabel)
        wordTooltipBar.addArrangedSubview(btnSaveWord)
        btnSaveWord.addTarget(self, action: #selector(saveWordTapped), for: .touchUpInside)

        tableView.backgroundColor = UIColor(white: 0.10, alpha: 1.0)
        tableView.separatorColor = UIColor(white: 0.20, alpha: 1.0)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false

        [topBar, webView, statusLabel, wordTooltipBar, tableView].forEach { view.addSubview($0) }

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: g.topAnchor, constant: 8),
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 36),

            webView.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.heightAnchor.constraint(equalTo: webView.widthAnchor, multiplier: 9.0 / 16.0),

            statusLabel.topAnchor.constraint(equalTo: webView.bottomAnchor, constant: 6),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            wordTooltipBar.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 4),
            wordTooltipBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            wordTooltipBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            tableView.topAnchor.constraint(equalTo: wordTooltipBar.bottomAnchor, constant: 6),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func pasteTapped() {
        if let clip = UIPasteboard.general.string {
            urlField.text = clip
            loadEnteredYouTubeUrl()
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        loadEnteredYouTubeUrl()
        return true
    }

    @objc private func loadEnteredYouTubeUrl() {
        urlField.resignFirstResponder()
        guard let text = urlField.text,
              let videoId = YouTubeTranscriptFetcher.shared.extractVideoId(from: text) else {
            statusLabel.text = "⚠ Hãy dán link YouTube hợp lệ (VD: youtube.com/watch?v=...)"
            return
        }

        statusLabel.text = "⏳ Đang tải video & phụ đề song ngữ..."
        cues = []
        activeCueIndex = -1
        tableView.reloadData()

        loadYouTubePlayerHtml(videoId: videoId)
        startTimeSyncTimer()

        YouTubeTranscriptFetcher.shared.fetchTranscript(videoId: videoId) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let payload):
                self.cues = payload.cues
                self.statusLabel.text = "✓ \(payload.title) • \(payload.cues.count) câu (chạm câu để tua, chạm từ để tra)"
                self.tableView.reloadData()
                self.translateVisibleBatch(startIndex: 0)
            case .failure(let err):
                self.statusLabel.text = "⚠ \(err.localizedDescription)"
            }
        }
    }

    private func loadYouTubePlayerHtml(videoId: String) {
        let html = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <style>body,html{margin:0;padding:0;background:#000;height:100%;overflow:hidden;}#player{width:100%;height:100%;}</style>
        </head>
        <body>
        <div id="player"></div>
        <script src="https://www.youtube.com/iframe_api"></script>
        <script>
        var player;
        function onYouTubeIframeAPIReady() {
            player = new YT.Player('player', {
                videoId: '\(videoId)',
                playerVars: { 'playsinline': 1, 'rel': 0, 'cc_load_policy': 0 },
                events: { 'onReady': function(e) { e.target.playVideo(); } }
            });
        }
        function getYtTime() {
            if (player && typeof player.getCurrentTime === 'function') {
                return player.getCurrentTime();
            }
            return -1;
        }
        function seekYt(sec) {
            if (player && typeof player.seekTo === 'function') {
                player.seekTo(sec, true);
                player.playVideo();
            }
        }
        </script>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
    }

    private func startTimeSyncTimer() {
        syncTimer?.invalidate()
        syncTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self = self, !self.cues.isEmpty else { return }
            self.webView.evaluateJavaScript("getYtTime()") { result, _ in
                guard let currentSec = result as? Double, currentSec >= 0 else { return }
                self.highlightCue(at: currentSec)
            }
        }
    }

    private func highlightCue(at sec: Double) {
        guard let idx = cues.firstIndex(where: { sec >= $0.startSec && sec <= $0.endSec + 0.3 }) else { return }
        guard idx != activeCueIndex else { return }
        activeCueIndex = idx
        translateVisibleBatch(startIndex: idx)
        tableView.reloadData()
        if idx < cues.count {
            tableView.scrollToRow(at: IndexPath(row: idx, section: 0), at: .middle, animated: true)
        }
    }

    private func translateVisibleBatch(startIndex: Int) {
        let end = min(cues.count, startIndex + 8)
        guard startIndex < end else { return }
        for i in startIndex..<end where cues[i].vietnamese.isEmpty {
            let en = cues[i].english
            TranslationManager.shared.translateFinal(text: en) { [weak self] vi in
                guard let self = self, i < self.cues.count, self.cues[i].english == en else { return }
                self.cues[i].vietnamese = vi
                self.tableView.reloadRows(at: [IndexPath(row: i, section: 0)], with: .none)
            }
        }
    }

    // MARK: - UITableView

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return cues.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "CueCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "CueCell")

        let cue = cues[indexPath.row]
        let isActive = (indexPath.row == activeCueIndex)

        cell.backgroundColor = isActive ? UIColor(red: 22/255, green: 52/255, blue: 68/255, alpha: 1.0) : .clear
        cell.selectionStyle = .none

        cell.textLabel?.text = cue.english
        cell.textLabel?.textColor = isActive ? UIColor(red: 255/255, green: 245/255, blue: 157/255, alpha: 1.0) : .white
        cell.textLabel?.font = UIFont.systemFont(ofSize: 16, weight: isActive ? .bold : .semibold)
        cell.textLabel?.numberOfLines = 0
        cell.textLabel?.isUserInteractionEnabled = true

        cell.detailTextLabel?.text = cue.vietnamese.isEmpty ? "..." : cue.vietnamese
        cell.detailTextLabel?.textColor = UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
        cell.detailTextLabel?.font = UIFont.systemFont(ofSize: 14, weight: .regular)
        cell.detailTextLabel?.numberOfLines = 0

        // Attach quick word-lookup on long-press or tap sentence to seek
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let cue = cues[indexPath.row]
        webView.evaluateJavaScript("seekYt(\(cue.startSec))", completionHandler: nil)

        // Also offer quick word lookup for the first key word or let user tap "Tra từ trong câu"
        let words = cue.english.components(separatedBy: .whitespaces).filter { $0.count >= 4 }
        if let first = words.first {
            lookupWord(first)
        }
    }

    private func lookupWord(_ rawWord: String) {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'-"))
        let cleaned = rawWord.unicodeScalars.filter { allowed.contains($0) }.map(String.init).joined()
        guard cleaned.count >= 2 else { return }
        selectedWord = cleaned
        selectedWordVi = "..."
        wordTooltipBar.isHidden = false
        wordTooltipLabel.text = "\(cleaned) ➔ đang dịch..."

        let utter = AVSpeechUtterance(string: cleaned)
        utter.voice = AVSpeechSynthesisVoice(language: "en-US")
        tts.speak(utter)

        TranslationManager.shared.translateFinal(text: cleaned) { [weak self] vi in
            guard let self = self, self.selectedWord == cleaned else { return }
            self.selectedWordVi = vi
            self.wordTooltipLabel.text = "\(cleaned) ➔ \(vi)"
        }
    }

    @objc private func saveWordTapped() {
        guard !selectedWord.isEmpty else { return }
        VocabularyStore.shared.save(english: selectedWord, vietnamese: selectedWordVi)
        statusLabel.text = "★ Đã lưu từ vựng: \(selectedWord) -> \(selectedWordVi)"
    }
}
