import Foundation

struct ReviewEntry: Equatable {
    let id: String
    let english: String
    let vietnamese: String
    let isSentence: Bool
    let practiceCount: Int
}

enum ReviewExerciseKind: Equatable {
    case multipleChoice
    case wordBuilder
    case pronunciation
}

struct ReviewQuestion: Equatable {
    let entry: ReviewEntry
    let kind: ReviewExerciseKind
    let choices: [String]
    let correctChoiceIndex: Int
    let shuffledTokens: [String]
    let expectedTokens: [String]
}

enum ReviewQuizEngine {

    static func mergeEntries(sentences: [SavedSentenceItem], vocab: [SavedVocabItem]) -> [ReviewEntry] {
        var seen = Set<String>()
        var result: [ReviewEntry] = []

        for s in sentences {
            let en = s.english.trimmingCharacters(in: .whitespacesAndNewlines)
            let vi = s.vietnamese.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = en.lowercased()
            guard !en.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(ReviewEntry(
                id: s.id,
                english: en,
                vietnamese: vi,
                isSentence: en.contains(" "),
                practiceCount: s.practiceCount
            ))
        }

        for v in vocab {
            let en = v.english.trimmingCharacters(in: .whitespacesAndNewlines)
            let vi = v.vietnamese.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = en.lowercased()
            guard !en.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(ReviewEntry(
                id: v.id,
                english: en,
                vietnamese: vi,
                isSentence: en.contains(" "),
                practiceCount: 0
            ))
        }

        return result
    }

    static func tokens(for english: String) -> [String] {
        let words = english
            .components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if words.count >= 2 {
            return words
        }
        // Single word: split into letters if >= 3 chars so wordBuilder still works
        let chars = english.trimmingCharacters(in: .whitespacesAndNewlines).map { String($0) }
        return chars
    }

    static func buildDeck(
        sentences: [SavedSentenceItem],
        vocab: [SavedVocabItem],
        maxCount: Int = 10
    ) -> [ReviewQuestion] {
        let all = mergeEntries(sentences: sentences, vocab: vocab)
        guard !all.isEmpty else { return [] }

        // Group by practiceCount ascending, shuffle within each tier
        let sorted = all.sorted { lhs, rhs in
            if lhs.practiceCount != rhs.practiceCount {
                return lhs.practiceCount < rhs.practiceCount
            }
            return lhs.id < rhs.id
        }
        let picked = Array(sorted.prefix(maxCount)).shuffled()
        let meaningPool = all.map { $0.vietnamese }.filter { !$0.isEmpty }

        return picked.enumerated().map { idx, entry in
            let canQuizMeaning = !entry.vietnamese.isEmpty && Set(meaningPool).count >= 2
            let expected = tokens(for: entry.english)
            let canBuildWords = !entry.vietnamese.isEmpty && expected.count >= 2

            let kind: ReviewExerciseKind
            switch idx % 3 {
            case 0:
                kind = canQuizMeaning ? .multipleChoice : (canBuildWords ? .wordBuilder : .pronunciation)
            case 1:
                kind = canBuildWords ? .wordBuilder : (canQuizMeaning ? .multipleChoice : .pronunciation)
            default:
                kind = .pronunciation
            }

            if kind == .multipleChoice {
                var distractors = Array(Set(meaningPool.filter { $0.caseInsensitiveCompare(entry.vietnamese) != .orderedSame }))
                    .shuffled()
                    .prefix(3)
                var options = Array(distractors) + [entry.vietnamese]
                options.shuffle()
                let correctIdx = options.firstIndex(of: entry.vietnamese) ?? 0
                return ReviewQuestion(
                    entry: entry,
                    kind: .multipleChoice,
                    choices: options,
                    correctChoiceIndex: correctIdx,
                    shuffledTokens: [],
                    expectedTokens: []
                )
            } else if kind == .wordBuilder {
                var shuffled = expected.shuffled()
                if shuffled == expected && expected.count >= 2 {
                    shuffled.swapAt(0, expected.count - 1)
                }
                return ReviewQuestion(
                    entry: entry,
                    kind: .wordBuilder,
                    choices: [],
                    correctChoiceIndex: 0,
                    shuffledTokens: shuffled,
                    expectedTokens: expected
                )
            } else {
                return ReviewQuestion(
                    entry: entry,
                    kind: .pronunciation,
                    choices: [],
                    correctChoiceIndex: 0,
                    shuffledTokens: [],
                    expectedTokens: []
                )
            }
        }
    }
}
