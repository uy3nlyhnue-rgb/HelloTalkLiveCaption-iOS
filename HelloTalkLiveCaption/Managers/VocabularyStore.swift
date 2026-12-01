import Foundation

struct SavedVocabItem: Codable, Equatable {
    let id: String
    let english: String
    let vietnamese: String
    let createdAt: TimeInterval

    init(id: String = UUID().uuidString, english: String, vietnamese: String, createdAt: TimeInterval = Date().timeIntervalSince1970) {
        self.id = id
        self.english = english
        self.vietnamese = vietnamese
        self.createdAt = createdAt
    }
}

final class VocabularyStore {
    static let shared = VocabularyStore()
    private let fileURL: URL

    init(customURL: URL? = nil) {
        if let customURL = customURL {
            self.fileURL = customURL
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.fileURL = docs.appendingPathComponent("saved_vocab.json")
        }
    }

    func loadAll() -> [SavedVocabItem] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SavedVocabItem].self, from: data) else {
            return []
        }
        return decoded.sorted(by: { $0.createdAt > $1.createdAt })
    }

    func save(english: String, vietnamese: String) {
        let cleanEn = english.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVi = vietnamese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEn.isEmpty else { return }

        var list = loadAll().filter { $0.english.lowercased() != cleanEn.lowercased() }
        list.insert(SavedVocabItem(english: cleanEn, vietnamese: cleanVi), at: 0)
        persist(list)
    }

    func delete(id: String) {
        let list = loadAll().filter { $0.id != id }
        persist(list)
    }

    func clearAll() {
        persist([])
    }

    private func persist(_ items: [SavedVocabItem]) {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
