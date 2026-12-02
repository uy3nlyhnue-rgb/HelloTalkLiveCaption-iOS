import Foundation

/// Smart real-time sentence & clause segmenter for iOS (matches Android v1.0.2 behavior).
/// - Cleans filler words ("um", "uh", "you know", repeated stutters) when enabled.
/// - Auto-commits clauses after ~0.85s short breath pause (>= 4 words).
/// - Splits long utterances (>= 12 words) before natural English connectors.
/// - Applies capitalization + smart question mark (?) detection for natural NMT translation.
final class SmartSentenceSegmenter {
    private let shortPauseCommitSeconds: TimeInterval = 0.85
    private let minWordsForPauseCommit = 4
    private let softSplitWordCount = 12
    private let hardSplitWordCount = 16

    private let clauseConnectors: Set<String> = [
        "and", "but", "because", "so", "however", "actually", "although",
        "though", "while", "when", "where", "if", "unless", "since",
        "then", "therefore", "also", "anyway", "meanwhile", "which", "that",
        "honestly", "basically", "instead", "otherwise"
    ]

    private let questionStarters: Set<String> = [
        "who", "what", "where", "when", "why", "how",
        "do", "does", "did", "don't", "doesn't", "didn't",
        "is", "are", "am", "was", "were", "isn't", "aren't",
        "can", "could", "can't", "couldn't",
        "will", "would", "won't", "wouldn't",
        "should", "shouldn't", "have", "has", "had", "haven't", "hasn't",
        "may", "might", "shall"
    ]

    private let questionEndings: [String] = [
        "right", "isn't it", "aren't you", "don't you", "didn't you",
        "can't you", "won't you", "do you", "did you", "are you", "is it", "or not"
    ]

    private let fillerWords: Set<String> = ["um", "uh", "er", "ah", "hmm", "erm", "mm"]

    var onActiveClauseChanged: ((String) -> Void)?
    var onSentenceCommitted: ((String) -> Void)?

    private var committedWordCount = 0
    private var pauseTimer: Timer?

    func cleanFillers(_ text: String, enabled: Bool) -> String {
        guard enabled else { return text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let rawWords = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        var filtered: [String] = []
        var prevLower = ""
        for w in rawWords {
            let norm = w.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters)
            if fillerWords.contains(norm) { continue }
            if !norm.isEmpty && norm == prevLower { continue } // remove stutters like "the the"
            filtered.append(w)
            prevLower = norm
        }
        return filtered.joined(separator: " ")
    }

    func onPartial(_ rawPartial: String, filterFillers: Bool = true) {
        lastRawPartial = rawPartial
        let cleaned = cleanFillers(rawPartial, enabled: filterFillers)
        guard !cleaned.isEmpty else { return }

        let allWords = cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        guard !allWords.isEmpty else { return }

        if allWords.count < committedWordCount {
            committedWordCount = 0
        }

        var tail = Array(allWords.dropFirst(committedWordCount))
        guard !tail.isEmpty else { return }

        if tail.count >= softSplitWordCount {
            let splitIndex = findBestSplitIndex(in: tail)
            if splitIndex > 0 {
                let clause = formatSentence(tail.prefix(splitIndex).joined(separator: " "), isFinal: true)
                committedWordCount += splitIndex
                tail = Array(allWords.dropFirst(committedWordCount))
                cancelPauseTimer()
                if !clause.isEmpty {
                    onSentenceCommitted?(clause)
                }
            }
        }

        if !tail.isEmpty {
            let active = formatSentence(tail.joined(separator: " "), isFinal: false)
            onActiveClauseChanged?(active)
            schedulePauseCommit(currentTail: tail)
        }
    }

    func onFinal(_ rawFinal: String, filterFillers: Bool = true) {
        cancelPauseTimer()
        lastRawPartial = ""
        let cleaned = cleanFillers(rawFinal, enabled: filterFillers)
        let allWords = cleaned.isEmpty ? [] : cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }

        if !allWords.isEmpty, allWords.count > committedWordCount {
            let remaining = Array(allWords.dropFirst(committedWordCount))
            var cursor = 0
            while cursor < remaining.count {
                let slice = Array(remaining[cursor..<remaining.count])
                if slice.count >= hardSplitWordCount {
                    let splitAt = max(findBestSplitIndex(in: slice), 10)
                    let chunk = formatSentence(slice.prefix(splitAt).joined(separator: " "), isFinal: true)
                    if !chunk.isEmpty { onSentenceCommitted?(chunk) }
                    cursor += splitAt
                } else {
                    let chunk = formatSentence(slice.joined(separator: " "), isFinal: true)
                    if !chunk.isEmpty { onSentenceCommitted?(chunk) }
                    break
                }
            }
        }

        committedWordCount = 0
    }

    func reset() {
        cancelPauseTimer()
        committedWordCount = 0
        lastRawPartial = ""
    }

    private var lastRawPartial = ""

    /// Flushes any uncommitted active phrase cleanly right before SFSpeechRecognitionTask
    /// silently renews at 30s so no words are lost or duplicated across task boundaries.
    func commitPendingBeforeTaskRenewal(filterFillers: Bool = true) {
        cancelPauseTimer()
        let cleaned = cleanFillers(lastRawPartial, enabled: filterFillers)
        let allWords = cleaned.isEmpty ? [] : cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        if !allWords.isEmpty && allWords.count > committedWordCount {
            let tail = Array(allWords.dropFirst(committedWordCount))
            let sentence = formatSentence(tail.joined(separator: " "), isFinal: true)
            if !sentence.isEmpty {
                onSentenceCommitted?(sentence)
            }
        }
        committedWordCount = 0
        lastRawPartial = ""
    }

    func findBestSplitIndex(in words: [String]) -> Int {
        let minIdx = min(6, max(0, words.count - 1))
        let maxIdx = max(minIdx, words.count - 3)
        if minIdx <= maxIdx {
            for i in stride(from: maxIdx, through: minIdx, by: -1) {
                let w = words[i].lowercased().filter { $0.isLetter || $0 == "'" }
                if clauseConnectors.contains(w) {
                    return i
                }
            }
        }
        if words.count >= hardSplitWordCount {
            return 13
        }
        return -1
    }

    func formatSentence(_ raw: String, isFinal: Bool) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        // Fix standalone "i" and contractions
        text = text.replacingOccurrences(of: #"\bi\b"#, with: "I", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\bi'm\b"#, with: "I'm", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\bi've\b"#, with: "I've", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\bi'll\b"#, with: "I'll", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"\bi'd\b"#, with: "I'd", options: [.regularExpression, .caseInsensitive])

        if let first = text.first {
            text = String(first).uppercased() + text.dropFirst()
        }

        guard isFinal else { return text }

        if text.hasSuffix("？") || text.hasSuffix("。") || text.hasSuffix("！") {
            return text
        }

        text = text.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,"))
        guard !text.isEmpty else { return "" }

        let lower = text.lowercased()
        let words = lower.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        let firstWord = words.first ?? ""

        let isQuestion = (questionStarters.contains(firstWord) && words.count >= 2) ||
            questionEndings.contains(where: { lower.hasSuffix(" \($0)") || lower == $0 }) ||
            lower.hasSuffix("嗎") || lower.hasSuffix("吗") || lower.hasSuffix("か")

        return isQuestion ? "\(text)?" : "\(text)."
    }

    private func schedulePauseCommit(currentTail: [String]) {
        cancelPauseTimer()
        let joined = currentTail.joined(separator: " ")
        guard currentTail.count >= minWordsForPauseCommit || joined.count >= 12 else { return }

        let snapshotTail = currentTail
        let snapshotCommitted = committedWordCount
        pauseTimer = Timer.scheduledTimer(withTimeInterval: shortPauseCommitSeconds, repeats: false) { [weak self] _ in
            guard let self = self, self.committedWordCount == snapshotCommitted, !snapshotTail.isEmpty else { return }
            let sentence = self.formatSentence(snapshotTail.joined(separator: " "), isFinal: true)
            self.committedWordCount += snapshotTail.count
            if !sentence.isEmpty {
                self.onSentenceCommitted?(sentence)
            }
        }
    }

    private func cancelPauseTimer() {
        pauseTimer?.invalidate()
        pauseTimer = nil
    }
}
