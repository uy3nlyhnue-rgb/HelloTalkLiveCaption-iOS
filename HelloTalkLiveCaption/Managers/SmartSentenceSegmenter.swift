import Foundation

/// Smart real-time multi-language sentence & clause segmenter (EN / ZH / JA / KO).
/// - Cleans hesitation fillers ("um", "uh", "あの", "那个", "음", repeated stutters).
/// - Splits immediately on Apple Neural Punctuation (. ? ! 。 ？ ！) and Korean/CJK clause connectors.
/// - Auto-commits clauses after 0.70s breath pause using background-safe DispatchWorkItem.
final class SmartSentenceSegmenter {
    private let shortPauseCommitSeconds: TimeInterval = 0.70
    private let minWordsForPauseCommit = 4
    private let softSplitWordCount = 12
    private let hardSplitWordCount = 16
    private let minCjkCharsForPauseCommit = 6
    private let softSplitCjkCharCount = 24
    private let hardSplitCjkCharCount = 34

    private let clauseConnectors: Set<String> = [
        "and", "but", "because", "so", "however", "actually", "although",
        "though", "while", "when", "where", "if", "unless", "since",
        "then", "therefore", "also", "anyway", "meanwhile", "which", "that",
        "honestly", "basically", "instead", "otherwise",
        "그래서", "그런데", "하지만", "왜냐하면", "그리고"
    ]

    private let questionStarters: Set<String> = [
        "who", "what", "where", "when", "why", "how",
        "do", "does", "did", "don't", "doesn't", "didn't",
        "is", "are", "am", "was", "were", "isn't", "aren't",
        "can", "could", "can't", "couldn't",
        "will", "would", "won't", "wouldn't",
        "should", "shouldn't", "have", "has", "had", "haven't", "hasn't",
        "may", "might", "shall",
        "어디", "뭐", "누구", "언제", "왜", "어떻게", "몇"
    ]

    private let koreanQuestionWords: Set<String> = [
        "어디", "어디에", "어디서", "뭐", "무엇", "누구", "언제", "왜", "어떻게", "몇"
    ]

    private let questionEndings: [String] = [
        "right", "isn't it", "aren't you", "don't you", "didn't you",
        "can't you", "won't you", "do you", "did you", "are you", "is it", "or not",
        "인가요", "나요", "습니까", "ㅂ니까", "을까요", "ㄹ까요"
    ]

    private let fillerWords: Set<String> = [
        "um", "uh", "er", "ah", "hmm", "erm", "mm", "eh", "uhh", "umm",
        "あの", "えーと", "那个", "呃", "음", "어"
    ]

    var onActiveClauseChanged: ((String) -> Void)?
    var onSentenceCommitted: ((String) -> Void)?

    private var committedWordCount = 0
    private var committedCjkCharCount = 0
    private var pauseWorkItem: DispatchWorkItem?

    private func isUnspacedCjkText(_ text: String) -> Bool {
        var cjkCount = 0
        var asciiSpaceCount = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3040...0x30FF).contains(v) {
                cjkCount += 1
            } else if v == 0x20 {
                asciiSpaceCount += 1
            }
        }
        return cjkCount >= 3 && asciiSpaceCount <= 1
    }

    private func splitCompleteNeuralSentences(in text: String) -> (completed: [String], remainder: String) {
        let chars = Array(text)
        guard !chars.isEmpty else { return ([], "") }
        let cjkEnders: Set<Character> = ["。", "？", "！"]
        let asciiEnders: Set<Character> = [".", "?", "!"]
        var completed: [String] = []
        var start = 0
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            var isBoundary = false
            if cjkEnders.contains(ch) {
                isBoundary = true
            } else if asciiEnders.contains(ch) {
                let nextIdx = i + 1
                let followedBySpaceAndMore = nextIdx < chars.count && chars[nextIdx] == " " && (nextIdx + 1) < chars.count
                if followedBySpaceAndMore {
                    if ch == "." {
                        let prevChar: Character? = i > 0 ? chars[i - 1] : nil
                        let isDigitPrev = prevChar?.isNumber == true
                        let sliceUpToHere = String(chars[start...i])
                        let lowerTrim = sliceUpToHere.lowercased()
                        let isAbbr = ["mr.", "mrs.", "ms.", "dr.", "vs.", "u.s.", "a.m.", "p.m."].contains(where: { lowerTrim.hasSuffix($0) })
                        isBoundary = !isDigitPrev && !isAbbr
                    } else {
                        isBoundary = true
                    }
                }
            }

            if isBoundary {
                let segment = String(chars[start...i]).trimmingCharacters(in: .whitespacesAndNewlines)
                let minUnit = isUnspacedCjkText(segment) ? 2 : segment.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.count
                if !segment.isEmpty && (isUnspacedCjkText(segment) ? segment.count >= 2 : minUnit >= 2) {
                    completed.append(segment)
                    start = i + 1
                    while start < chars.count && chars[start] == " " {
                        start += 1
                    }
                    i = start
                    continue
                }
            }
            i += 1
        }
        let remainder = start < chars.count ? String(chars[start..<chars.count]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return (completed, remainder)
    }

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

        if isUnspacedCjkText(cleaned) {
            onPartialCjk(cleaned)
            return
        }
        committedCjkCharCount = 0

        let allWords = cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        guard !allWords.isEmpty else { return }

        if allWords.count < committedWordCount {
            committedWordCount = 0
        }

        var tail = Array(allWords.dropFirst(committedWordCount))
        guard !tail.isEmpty else { return }

        // 1. Immediately commit completed sentences marked by Apple Neural Punctuation (. ? !)
        let tailText = tail.joined(separator: " ")
        let split = splitCompleteNeuralSentences(in: tailText)
        if !split.completed.isEmpty {
            var consumedWords = 0
            for rawDone in split.completed {
                let doneWords = rawDone.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.count
                consumedWords += doneWords
                let formatted = formatSentence(rawDone, isFinal: true)
                if !formatted.isEmpty { onSentenceCommitted?(formatted) }
            }
            committedWordCount += consumedWords
            tail = Array(allWords.dropFirst(min(committedWordCount, allWords.count)))
            cancelPauseTimer()
        }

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

    private func onPartialCjk(_ cleaned: String) {
        committedWordCount = 0
        let chars = Array(cleaned)
        if chars.count < committedCjkCharCount {
            committedCjkCharCount = 0
        }
        var tailStr = String(chars.dropFirst(committedCjkCharCount))
        guard !tailStr.isEmpty else { return }

        let split = splitCompleteNeuralSentences(in: tailStr)
        if !split.completed.isEmpty {
            for rawDone in split.completed {
                let formatted = formatSentence(rawDone, isFinal: true)
                if !formatted.isEmpty { onSentenceCommitted?(formatted) }
            }
            committedCjkCharCount = max(0, chars.count - split.remainder.count)
            tailStr = split.remainder
            cancelPauseTimer()
        }

        if tailStr.count >= softSplitCjkCharCount {
            let cArr = Array(tailStr)
            let searchStart = min(cArr.count - 1, hardSplitCjkCharCount)
            var cut = -1
            let softMarks: Set<Character> = ["，", "、", ",", "。"]
            if searchStart >= 10 {
                for idx in stride(from: searchStart, through: 10, by: -1) {
                    if softMarks.contains(cArr[idx]) {
                        cut = idx + 1
                        break
                    }
                }
            }
            if cut < 0 && cArr.count >= hardSplitCjkCharCount {
                cut = softSplitCjkCharCount
            }
            if cut > 0 && cut <= cArr.count {
                let chunk = formatSentence(String(cArr.prefix(cut)), isFinal: true)
                committedCjkCharCount += cut
                tailStr = String(cArr.dropFirst(cut))
                cancelPauseTimer()
                if !chunk.isEmpty { onSentenceCommitted?(chunk) }
            }
        }

        if !tailStr.isEmpty {
            onActiveClauseChanged?(tailStr)
            scheduleCjkPauseCommit(tailStr)
        }
    }

    func onFinal(_ rawFinal: String, filterFillers: Bool = true) {
        cancelPauseTimer()
        lastRawPartial = ""
        let cleaned = cleanFillers(rawFinal, enabled: filterFillers)

        if isUnspacedCjkText(cleaned) {
            let chars = Array(cleaned)
            if chars.count > committedCjkCharCount {
                let rem = String(chars.dropFirst(committedCjkCharCount))
                let split = splitCompleteNeuralSentences(in: rem)
                for s in split.completed {
                    let formatted = formatSentence(s, isFinal: true)
                    if !formatted.isEmpty { onSentenceCommitted?(formatted) }
                }
                if !split.remainder.isEmpty {
                    let formatted = formatSentence(split.remainder, isFinal: true)
                    if !formatted.isEmpty { onSentenceCommitted?(formatted) }
                }
            }
            committedCjkCharCount = 0
            committedWordCount = 0
            return
        }

        let allWords = cleaned.isEmpty ? [] : cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }

        if !allWords.isEmpty, allWords.count > committedWordCount {
            let remainingText = Array(allWords.dropFirst(committedWordCount)).joined(separator: " ")
            let split = splitCompleteNeuralSentences(in: remainingText)
            for s in split.completed {
                let formatted = formatSentence(s, isFinal: true)
                if !formatted.isEmpty { onSentenceCommitted?(formatted) }
            }
            let remaining = split.remainder.isEmpty ? [] : split.remainder.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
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
        committedCjkCharCount = 0
    }

    func reset() {
        cancelPauseTimer()
        committedWordCount = 0
        committedCjkCharCount = 0
        lastRawPartial = ""
    }

    private var lastRawPartial = ""

    /// Flushes any uncommitted active phrase cleanly right before SFSpeechRecognitionTask
    /// silently renews at 30s so no words are lost or duplicated across task boundaries.
    func commitPendingBeforeTaskRenewal(filterFillers: Bool = true) {
        cancelPauseTimer()
        let cleaned = cleanFillers(lastRawPartial, enabled: filterFillers)
        if isUnspacedCjkText(cleaned) {
            let chars = Array(cleaned)
            if chars.count > committedCjkCharCount {
                let sentence = formatSentence(String(chars.dropFirst(committedCjkCharCount)), isFinal: true)
                if !sentence.isEmpty { onSentenceCommitted?(sentence) }
            }
            committedCjkCharCount = 0
            committedWordCount = 0
            lastRawPartial = ""
            return
        }
        let allWords = cleaned.isEmpty ? [] : cleaned.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        if !allWords.isEmpty && allWords.count > committedWordCount {
            let tail = Array(allWords.dropFirst(committedWordCount))
            let sentence = formatSentence(tail.joined(separator: " "), isFinal: true)
            if !sentence.isEmpty {
                onSentenceCommitted?(sentence)
            }
        }
        committedWordCount = 0
        committedCjkCharCount = 0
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

        if text.hasSuffix("？") || text.hasSuffix("。") || text.hasSuffix("！") || text.hasSuffix("!") || text.hasSuffix("?") {
            return text
        }

        text = text.trimmingCharacters(in: CharacterSet(charactersIn: ".?!,，、"))
        guard !text.isEmpty else { return "" }

        let lower = text.lowercased()
        let words = lower.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        let firstWord = words.first ?? ""

        let isQuestion = (questionStarters.contains(firstWord) && words.count >= 2) ||
            words.contains(where: { koreanQuestionWords.contains($0) }) ||
            questionEndings.contains(where: { lower.hasSuffix(" \($0)") || lower == $0 || lower.hasSuffix($0) }) ||
            lower.hasSuffix("嗎") || lower.hasSuffix("吗") || lower.hasSuffix("呢") ||
            lower.hasSuffix("ですか") || lower.hasSuffix("ますか") || lower.hasSuffix("か")

        return isQuestion ? "\(text)?" : "\(text)."
    }

    private func schedulePauseCommit(currentTail: [String]) {
        cancelPauseTimer()
        let joined = currentTail.joined(separator: " ")
        guard currentTail.count >= minWordsForPauseCommit || joined.count >= 14 else { return }

        let snapshotTail = currentTail
        let snapshotCommitted = committedWordCount
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.committedWordCount == snapshotCommitted, !snapshotTail.isEmpty else { return }
            let sentence = self.formatSentence(snapshotTail.joined(separator: " "), isFinal: true)
            self.committedWordCount += snapshotTail.count
            if !sentence.isEmpty {
                self.onSentenceCommitted?(sentence)
            }
        }
        pauseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + shortPauseCommitSeconds, execute: item)
    }

    private func scheduleCjkPauseCommit(_ currentTail: String) {
        cancelPauseTimer()
        guard currentTail.count >= minCjkCharsForPauseCommit else { return }
        let snapshotTail = currentTail
        let snapshotCommitted = committedCjkCharCount
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.committedCjkCharCount == snapshotCommitted, !snapshotTail.isEmpty else { return }
            let sentence = self.formatSentence(snapshotTail, isFinal: true)
            self.committedCjkCharCount += snapshotTail.count
            if !sentence.isEmpty {
                self.onSentenceCommitted?(sentence)
            }
        }
        pauseWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + shortPauseCommitSeconds, execute: item)
    }

    private func cancelPauseTimer() {
        pauseWorkItem?.cancel()
        pauseWorkItem = nil
    }
}
