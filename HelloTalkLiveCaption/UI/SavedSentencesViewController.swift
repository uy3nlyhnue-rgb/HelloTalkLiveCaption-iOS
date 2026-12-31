import UIKit
import AVFoundation

final class SavedSentencesViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate {

    var onSelectSentence: ((SavedSentenceItem) -> Void)?
    var onListChanged: (() -> Void)?

    private var allItems: [SavedSentenceItem] = []
    private var filteredItems: [SavedSentenceItem] = []
    private let tts = AVSpeechSynthesizer()
    private let searchBar = UISearchBar()
    private let tableView = UITableView(frame: .zero, style: .plain)

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd/MM HH:mm"
        return df
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 18/255, green: 18/255, blue: 18/255, alpha: 1.0)
        title = "📚 Mẫu Câu Đã Lưu"

        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Đóng", style: .plain, target: self, action: #selector(closeTapped))
        let clearBtn = UIBarButtonItem(title: "Xóa hết", style: .plain, target: self, action: #selector(clearAllTapped))
        clearBtn.tintColor = UIColor(red: 255/255, green: 82/255, blue: 82/255, alpha: 1.0)
        let reviewBtn = UIBarButtonItem(title: "📝 Ôn tập", style: .done, target: self, action: #selector(reviewTapped))
        reviewBtn.tintColor = UIColor(red: 56/255, green: 189/255, blue: 248/255, alpha: 1.0)
        navigationItem.rightBarButtonItems = [clearBtn, reviewBtn]

        searchBar.placeholder = "Tìm câu tiếng Anh hoặc tiếng Việt..."
        searchBar.searchBarStyle = .minimal
        searchBar.barStyle = .black
        searchBar.delegate = self
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(searchBar)

        tableView.backgroundColor = .clear
        tableView.separatorColor = UIColor(white: 0.22, alpha: 1.0)
        tableView.keyboardDismissMode = .onDrag
        tableView.dataSource = self
        tableView.delegate = self
        tableView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tableView)

        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: g.topAnchor, constant: 4),
            searchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            searchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),

            tableView.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 2),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        reloadData()
        SavedSentenceStore.shared.backfillMissingVietnamese { [weak self] in
            self?.reloadData()
            self?.onListChanged?()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
    }

    private func reloadData() {
        allItems = SavedSentenceStore.shared.loadAll()
        applyFilter()
    }

    private func applyFilter() {
        let query = (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty {
            filteredItems = allItems
        } else {
            filteredItems = allItems.filter {
                $0.english.lowercased().contains(query) || $0.vietnamese.lowercased().contains(query)
            }
        }
        tableView.reloadData()
    }

    @objc private func reviewTapped() {
        let nav = UINavigationController(rootViewController: ReviewQuizViewController())
        nav.modalPresentationStyle = .pageSheet
        present(nav, animated: true)
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func clearAllTapped() {
        guard !allItems.isEmpty else { return }
        let alert = UIAlertController(
            title: "Xóa tất cả mẫu câu?",
            message: "Toàn bộ \(allItems.count) mẫu câu đã lưu sẽ bị xóa.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Hủy", style: .cancel))
        alert.addAction(UIAlertAction(title: "Xóa hết", style: .destructive) { [weak self] _ in
            SavedSentenceStore.shared.clearAll()
            self?.reloadData()
            self?.onListChanged?()
        })
        present(alert, animated: true)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        applyFilter()
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }

    // MARK: - UITableViewDataSource

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return max(filteredItems.count, 1)
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "SavedSentenceCell")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "SavedSentenceCell")
        cell.backgroundColor = .clear
        cell.selectionStyle = .none

        if filteredItems.isEmpty {
            cell.accessoryView = nil
            cell.textLabel?.text = allItems.isEmpty ? "Chưa có mẫu câu nào" : "Không tìm thấy mẫu câu phù hợp"
            cell.textLabel?.textColor = UIColor(white: 0.65, alpha: 1.0)
            cell.textLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            cell.detailTextLabel?.text = allItems.isEmpty
                ? "Bấm biểu tượng Lưu bên cạnh câu tiếng Anh hoặc dịch Việt → Anh để lưu câu!"
                : "Thử tìm bằng từ khóa khác."
            cell.detailTextLabel?.textColor = UIColor(white: 0.45, alpha: 1.0)
            cell.detailTextLabel?.numberOfLines = 2
            return cell
        }

        let item = filteredItems[indexPath.row]
        cell.textLabel?.text = item.english
        cell.textLabel?.textColor = .white
        cell.textLabel?.font = UIFont.systemFont(ofSize: 15.5, weight: .bold)
        cell.textLabel?.numberOfLines = 0

        let timeStr = Self.dateFormatter.string(from: Date(timeIntervalSince1970: item.createdAt))
        let meta = "🎯 Luyện: \(item.practiceCount) lần • 🕒 \(timeStr)"
        let detailAttr = NSMutableAttributedString()
        if !item.vietnamese.isEmpty {
            detailAttr.append(NSAttributedString(
                string: item.vietnamese + "\n",
                attributes: [
                    .font: UIFont.systemFont(ofSize: 13.5, weight: .medium),
                    .foregroundColor: UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
                ]
            ))
        }
        detailAttr.append(NSAttributedString(
            string: meta,
            attributes: [
                .font: UIFont.systemFont(ofSize: 11.5, weight: .regular),
                .foregroundColor: UIColor(white: 0.55, alpha: 1.0)
            ]
        ))
        cell.detailTextLabel?.attributedText = detailAttr
        cell.detailTextLabel?.numberOfLines = 0

        let ttsBtn = UIButton(type: .system)
        ttsBtn.setImage(UIImage(systemName: "speaker.wave.2.fill"), for: .normal)
        ttsBtn.tintColor = UIColor(red: 77/255, green: 208/255, blue: 225/255, alpha: 1.0)
        ttsBtn.frame = CGRect(x: 0, y: 0, width: 38, height: 38)
        ttsBtn.tag = indexPath.row
        ttsBtn.addTarget(self, action: #selector(onRowSpeakTapped(_:)), for: .touchUpInside)
        cell.accessoryView = ttsBtn

        return cell
    }

    @objc private func onRowSpeakTapped(_ sender: UIButton) {
        let row = sender.tag
        guard row >= 0 && row < filteredItems.count else { return }
        let text = filteredItems[row].english
        if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
        SpeechManager.shared.prepareAudioSessionForSamplePlayback()
        let utter = AVSpeechUtterance(string: text)
        utter.voice = AVSpeechSynthesisVoice(language: "en-US")
        utter.rate = 0.45
        utter.volume = 1.0
        tts.speak(utter)
    }

    // MARK: - UITableViewDelegate

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard !filteredItems.isEmpty else { return }
        let item = filteredItems[indexPath.row]
        if tts.isSpeaking { tts.stopSpeaking(at: .immediate) }
        dismiss(animated: true) { [weak self] in
            self?.onSelectSentence?(item)
        }
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard !filteredItems.isEmpty else { return nil }
        let item = filteredItems[indexPath.row]

        let deleteAction = UIContextualAction(style: .destructive, title: "Xóa") { [weak self] _, _, done in
            SavedSentenceStore.shared.delete(id: item.id)
            self?.reloadData()
            self?.onListChanged?()
            done(true)
        }

        let editAction = UIContextualAction(style: .normal, title: "Sửa") { [weak self] _, _, done in
            self?.presentEditAlert(for: item)
            done(true)
        }
        editAction.backgroundColor = UIColor(red: 59/255, green: 130/255, blue: 246/255, alpha: 1.0)

        return UISwipeActionsConfiguration(actions: [deleteAction, editAction])
    }

    private func presentEditAlert(for item: SavedSentenceItem) {
        let alert = UIAlertController(title: "Sửa mẫu câu", message: nil, preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Câu tiếng Anh"
            tf.text = item.english
        }
        alert.addTextField { tf in
            tf.placeholder = "Nghĩa tiếng Việt (tùy chọn)"
            tf.text = item.vietnamese
        }
        alert.addAction(UIAlertAction(title: "Hủy", style: .cancel))
        alert.addAction(UIAlertAction(title: "Lưu", style: .default) { [weak self] _ in
            let en = alert.textFields?[0].text ?? ""
            let vi = alert.textFields?[1].text ?? ""
            if SavedSentenceStore.shared.update(id: item.id, english: en, vietnamese: vi) {
                self?.reloadData()
                self?.onListChanged?()
            }
        })
        present(alert, animated: true)
    }
}
