import Foundation

struct SavedSentenceItem: Codable, Equatable {
    let id: String
    var english: String
    var vietnamese: String
    let createdAt: TimeInterval
    var practiceCount: Int
    var lastPracticedAt: TimeInterval?

    init(
        id: String = UUID().uuidString,
        english: String,
        vietnamese: String = "",
        createdAt: TimeInterval = Date().timeIntervalSince1970,
        practiceCount: Int = 0,
        lastPracticedAt: TimeInterval? = nil
    ) {
        self.id = id
        self.english = english
        self.vietnamese = vietnamese
        self.createdAt = createdAt
        self.practiceCount = practiceCount
        self.lastPracticedAt = lastPracticedAt
    }
}

final class SavedSentenceStore {
    static let shared = SavedSentenceStore()
    private let fileURL: URL

    init(customURL: URL? = nil) {
        if let customURL = customURL {
            self.fileURL = customURL
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.fileURL = docs.appendingPathComponent("saved_sentences.json")
        }
    }

    func loadAll() -> [SavedSentenceItem] {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SavedSentenceItem].self, from: data) else {
            return []
        }
        return decoded.sorted { lhs, rhs in
            let lTime = max(lhs.createdAt, lhs.lastPracticedAt ?? 0)
            let rTime = max(rhs.createdAt, rhs.lastPracticedAt ?? 0)
            return lTime > rTime
        }
    }

    func contains(english: String) -> Bool {
        let norm = Self.normalizeKey(english)
        guard !norm.isEmpty else { return false }
        return loadAll().contains { Self.normalizeKey($0.english) == norm }
    }

    func find(english: String) -> SavedSentenceItem? {
        let norm = Self.normalizeKey(english)
        guard !norm.isEmpty else { return nil }
        return loadAll().first { Self.normalizeKey($0.english) == norm }
    }

    @discardableResult
    func save(english: String, vietnamese: String = "") -> SavedSentenceItem? {
        let cleanEn = english.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVi = vietnamese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEn.isEmpty else { return nil }

        let norm = Self.normalizeKey(cleanEn)
        var list = loadAll()
        if let existingIdx = list.firstIndex(where: { Self.normalizeKey($0.english) == norm }) {
            var existing = list.remove(at: existingIdx)
            existing.english = cleanEn
            if !cleanVi.isEmpty {
                existing.vietnamese = cleanVi
            }
            list.insert(existing, at: 0)
            persist(list)
            return existing
        }

        let item = SavedSentenceItem(english: cleanEn, vietnamese: cleanVi)
        list.insert(item, at: 0)
        persist(list)
        return item
    }

    @discardableResult
    func update(id: String, english: String, vietnamese: String) -> Bool {
        let cleanEn = english.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVi = vietnamese.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEn.isEmpty else { return false }

        var list = loadAll()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return false }
        let norm = Self.normalizeKey(cleanEn)
        if list.enumerated().contains(where: { $0.offset != idx && Self.normalizeKey($0.element.english) == norm }) {
            return false
        }
        list[idx].english = cleanEn
        list[idx].vietnamese = cleanVi
        persist(list)
        return true
    }

    func incrementPracticeCount(english: String) {
        let norm = Self.normalizeKey(english)
        guard !norm.isEmpty else { return }
        var list = loadAll()
        guard let idx = list.firstIndex(where: { Self.normalizeKey($0.english) == norm }) else { return }
        list[idx].practiceCount += 1
        list[idx].lastPracticedAt = Date().timeIntervalSince1970
        persist(list)
    }

    func delete(id: String) {
        let list = loadAll().filter { $0.id != id }
        persist(list)
    }

    func clearAll() {
        persist([])
    }

    static func normalizeKey(_ text: String) -> String {
        return text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .lowercased()
    }

    private func persist(_ items: [SavedSentenceItem]) {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
