import UIKit

/// Word-by-word English pronunciation assessor using Apple Speech transcription segments,
/// acoustic confidence, alternative hypotheses, Needleman-Wunsch alignment, and PhoneticHelper tips.
final class PronunciationEvaluator {
    struct SpokenWordSegment: Equatable {
        let word: String
        let confidence: Double // 0.0 if unavailable, else 0.01...1.0
        let alternatives: [String]

        init(word: String, confidence: Double = 0.0, alternatives: [String] = []) {
            self.word = word
            self.confidence = confidence
            self.alternatives = alternatives
        }
    }

    enum WordGrade: Equatable {
        case perfect
        case almost
        case wrong
    }

    struct WordAssessment: Equatable {
        let targetWord: String
        let heardWord: String?
        let confidence: Double
        let grade: WordGrade
        let tip: String?
    }

    struct Report: Equatable {
        let targetSentence: String
        let heardSentence: String
        let scorePercent: Int
        let wordAssessments: [WordAssessment]
        let summaryVi: String
    }

    static func normalizeTokens(_ text: String) -> [String] {
        let lower = text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "' "))
        let filtered = lower.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " }
        return String(filtered)
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            .filter { !$0.isEmpty }
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let arrA = Array(a)
        let arrB = Array(b)
        if arrA.isEmpty { return arrB.count }
        if arrB.isEmpty { return arrA.count }
        var prev = Array(0...arrB.count)
        var curr = [Int](repeating: 0, count: arrB.count + 1)
        for i in 1...arrA.count {
            curr[0] = i
            for j in 1...arrB.count {
                let cost = arrA[i - 1] == arrB[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            prev = curr
        }
        return prev[arrB.count]
    }

    private static func isCloseMatch(_ target: String, seg: SpokenWordSegment) -> Bool {
        let heard = normalizeTokens(seg.word).first ?? seg.word.lowercased()
        if heard == target { return true }
        if seg.alternatives.contains(where: { (normalizeTokens($0).first ?? $0.lowercased()) == target }) {
            return true
        }
        let dist = levenshtein(target, heard)
        let maxDist = target.count >= 6 ? 2 : 1
        return dist <= maxDist && target.first == heard.first
    }

    static func evaluate(
        target: String,
        heardText: String,
        segments: [SpokenWordSegment]
    ) -> Report {
        let targetWords = normalizeTokens(target)
        let effectiveSegments: [SpokenWordSegment]
        if !segments.isEmpty {
            effectiveSegments = segments.compactMap { seg -> SpokenWordSegment? in
                guard let w = normalizeTokens(seg.word).first, !w.isEmpty else { return nil }
                return SpokenWordSegment(word: w, confidence: seg.confidence, alternatives: seg.alternatives)
            }
        } else {
            effectiveSegments = normalizeTokens(heardText).map { SpokenWordSegment(word: $0) }
        }

        // Free-form mode (no fixed target sentence): grade clarity of what was heard directly
        if targetWords.isEmpty {
            if effectiveSegments.isEmpty {
                return Report(
                    targetSentence: "",
                    heardSentence: "",
                    scorePercent: 0,
                    wordAssessments: [],
                    summaryVi: "⚠ Chưa nghe thấy giọng Tiếng Anh rõ ràng. Hãy đọc gần mic hơn một chút."
                )
            }
            var assessments: [WordAssessment] = []
            var totalPts: Double = 0
            for seg in effectiveSegments {
                let conf = seg.confidence
                let grade: WordGrade = (conf == 0 || conf >= 0.72) ? .perfect : (conf >= 0.45 ? .almost : .wrong)
                totalPts += (grade == .perfect ? 1.0 : (grade == .almost ? 0.65 : 0.25))
                let tip = (grade == .perfect) ? nil : PhoneticHelper.shared.pronounceEnglishSentence(seg.word)
                assessments.append(WordAssessment(targetWord: seg.word, heardWord: seg.word, confidence: conf, grade: grade, tip: tip))
            }
            let pct = Int(round((totalPts / Double(max(1, assessments.count))) * 100))
            let weak = assessments.filter { $0.grade != .perfect }.map { "\"\($0.targetWord)\"" }
            let summary = weak.isEmpty
                ? "🎯 \(pct)% — Rất chuẩn! Máy nhận ra trọn vẹn câu bạn vừa đọc."
                : "🎯 \(pct)% — Khá rõ! Luyện thêm độ rõ cho từ: \(weak.prefix(3).joined(separator: ", "))"
            return Report(
                targetSentence: "",
                heardSentence: heardText,
                scorePercent: pct,
                wordAssessments: assessments,
                summaryVi: summary
            )
        }

        // Needleman-Wunsch DP alignment between targetWords (n) and effectiveSegments (m)
        let n = targetWords.count
        let m = effectiveSegments.count
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in 0...n { dp[i][0] = -i * 2 }
        for j in 0...m { dp[0][j] = -j * 2 }
        if n > 0 && m > 0 {
            for i in 1...n {
                for j in 1...m {
                    let t = targetWords[i - 1]
                    let s = effectiveSegments[j - 1]
                    let matchScore: Int
                    if s.word == t { matchScore = 4 }
                    else if isCloseMatch(t, seg: s) { matchScore = 2 }
                    else { matchScore = -1 }
                    dp[i][j] = max(
                        dp[i - 1][j - 1] + matchScore,
                        dp[i - 1][j] - 2,
                        dp[i][j - 1] - 2
                    )
                }
            }
        }

        var alignedPairs: [(targetIdx: Int, seg: SpokenWordSegment?)] = []
        var i = n
        var j = m
        while i > 0 || j > 0 {
            if i > 0 && j > 0 {
                let t = targetWords[i - 1]
                let s = effectiveSegments[j - 1]
                let matchScore = (s.word == t) ? 4 : (isCloseMatch(t, seg: s) ? 2 : -1)
                if dp[i][j] == dp[i - 1][j - 1] + matchScore {
                    alignedPairs.append((i - 1, s))
                    i -= 1
                    j -= 1
                    continue
                }
            }
            if i > 0 && dp[i][j] == dp[i - 1][j] - 2 {
                alignedPairs.append((i - 1, nil))
                i -= 1
            } else {
                j -= 1
            }
        }
        alignedPairs.reverse()

        var results: [WordAssessment] = []
        var totalScore: Double = 0
        for pair in alignedPairs {
            let tWord = targetWords[pair.targetIdx]
            let guide = PhoneticHelper.shared.pronounceEnglishSentence(tWord)
            guard let seg = pair.seg else {
                results.append(WordAssessment(targetWord: tWord, heardWord: nil, confidence: 0, grade: .wrong, tip: "bỏ sót • đọc: \(guide)"))
                continue
            }

            let conf = seg.confidence
            if seg.word == tWord {
                if conf == 0 || conf >= 0.72 {
                    totalScore += 1.0
                    results.append(WordAssessment(targetWord: tWord, heardWord: seg.word, confidence: conf, grade: .perfect, tip: nil))
                } else if conf >= 0.45 {
                    totalScore += 0.70
                    results.append(WordAssessment(targetWord: tWord, heardWord: seg.word, confidence: conf, grade: .almost, tip: "hơi lướt • đọc rõ: \(guide)"))
                } else {
                    totalScore += 0.40
                    results.append(WordAssessment(targetWord: tWord, heardWord: seg.word, confidence: conf, grade: .wrong, tip: "chưa rõ • đọc: \(guide)"))
                }
            } else if isCloseMatch(tWord, seg: seg) {
                totalScore += 0.58
                results.append(WordAssessment(targetWord: tWord, heardWord: seg.word, confidence: conf, grade: .almost, tip: "nghe thành \"\(seg.word)\" • đọc: \(guide)"))
            } else {
                results.append(WordAssessment(targetWord: tWord, heardWord: seg.word, confidence: conf, grade: .wrong, tip: "nghe thành \"\(seg.word)\" • đọc: \(guide)"))
            }
        }

        let pct = Int(round((totalScore / Double(max(1, results.count))) * 100))
        let problemWords = results.filter { $0.grade != .perfect }.prefix(3).map { "\"\($0.targetWord)\" (\($0.tip ?? ""))" }
        let summaryVi: String
        if pct >= 90 && problemWords.isEmpty {
            summaryVi = "🎯 \(pct)% — Phát âm rất chuẩn! Giọng rõ và tự nhiên."
        } else if pct >= 70 {
            summaryVi = "🎯 \(pct)% — Khá tốt! Chú ý sửa: \(problemWords.joined(separator: "; "))"
        } else {
            summaryVi = "🎯 \(pct)% — Cần đọc chậm và rõ hơn ở: \(problemWords.joined(separator: "; "))"
        }

        return Report(
            targetSentence: target,
            heardSentence: heardText,
            scorePercent: pct,
            wordAssessments: results,
            summaryVi: summaryVi
        )
    }
}
