import UIKit
import AVFoundation

final class VocabularyViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    private var items: [SavedVocabItem] = []
    private let tts = AVSpeechSynthesizer()
    private let tableView = UITableView(frame: .zero, style: .plain)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 18/255, green: 18/255, blue: 18/255, alpha: 1.0)
        title = "Sổ Từ Vựng Đã Lưu"

        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Đóng", style: .plain, target: self, action: #selector(closeTapped))
        let clearBtn = UIBarButtonItem(title: "Xóa hết", style: .plain, target: self, action: #selector(clearAllTapped))
        clearBtn.tintColor = UIColor(red: 255/255, green: 82/255, blue: 82/255, alpha: 1.0)
        let reviewBtn = UIBarButtonItem(title: "📝 Ôn tập", style: .done, target: self, action: #selector(reviewTapped))
        reviewBtn.tintColor = UIColor(red: 56/255, green: 189/255, blue: 248/255, alpha: 1.0)
        navigationItem.rightBarButtonItems = [clearBtn, reviewBtn]

        tableView.backgroundColor = .clear
        tableView.separatorColor = UIColor(white: 0.22, alpha: 1.0)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        reloadData()
    }

    private func reloadData() {
        items = VocabularyStore.shared.loadAll()
        tableView.reloadData()
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func reviewTapped() {
        let nav = UINavigationController(rootViewController: ReviewQuizViewController())
        nav.modalPresentationStyle = .pageSheet
        present(nav, animated: true)
    }

    @objc private func clearAllTapped() {
        VocabularyStore.shared.clearAll()
        reloadData()
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return max(items.count, 1)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "VocabCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "VocabCell")
        cell.backgroundColor = .clear
        cell.selectionStyle = .none

        if items.isEmpty {
            cell.textLabel?.text = "Chưa có từ vựng nào"
            cell.textLabel?.textColor = UIColor(white: 0.6, alpha: 1.0)
            cell.detailTextLabel?.text = "Khi đang dịch, chạm vào bất kỳ từ tiếng Anh nào để tra & lưu!"
            cell.detailTextLabel?.textColor = UIColor(white: 0.45, alpha: 1.0)
            cell.detailTextLabel?.numberOfLines = 2
            return cell
        }

        let item = items[indexPath.row]
        cell.textLabel?.text = "🔊  \(item.english)"
        cell.textLabel?.textColor = .white
        cell.textLabel?.font = UIFont.systemFont(ofSize: 16, weight: .bold)

        cell.detailTextLabel?.text = item.vietnamese
        cell.detailTextLabel?.textColor = UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
        cell.detailTextLabel?.font = UIFont.systemFont(ofSize: 14, weight: .regular)
        cell.detailTextLabel?.numberOfLines = 0
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard !items.isEmpty else { return }
        let word = items[indexPath.row].english
        if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
        SpeechManager.shared.prepareAudioSessionForSamplePlayback()
        let utter = AVSpeechUtterance(string: word)
        utter.voice = AVSpeechSynthesisVoice(language: "en-US")
        utter.volume = 1.0
        tts.speak(utter)
    }

    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, !items.isEmpty else { return }
        let target = items[indexPath.row]
        VocabularyStore.shared.delete(id: target.id)
        reloadData()
    }
}
