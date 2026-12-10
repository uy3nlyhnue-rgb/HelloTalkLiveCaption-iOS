import Foundation
import NaturalLanguage

/// Top-app grade anti-flicker language detector for iOS live speech captioning.
/// Combines Unicode script signatures, constrained `NLLanguageRecognizer`, Apple ASR
/// segment confidence, and hysteresis streak gating so loanwords never cause jitter.
final class AutoLanguageDetector {
    struct RecognitionCandidate {
        let language: SourceLanguage
        let text: String
        let averageConfidence: Double // 0.0 if unavailable from partial, else 0.01...1.0
        let isFinal: Bool

        init(language: SourceLanguage, text: String, averageConfidence: Double = 0.0, isFinal: Bool = false) {
            self.language = language
            self.text = text
            self.averageConfidence = averageConfidence
            self.isFinal = isFinal
        }
    }

    enum Decision: Equatable {
        case stay(SourceLanguage)
        case switchTo(SourceLanguage, confidence: Double, promotedText: String?)
    }

    private(set) var activePool: [SourceLanguage]
    private(set) var currentLocked: SourceLanguage
    private var pendingChallenger: SourceLanguage?
    private var pendingStreak: Int = 0
    private var lastSwitchDate: Date = .distantPast
    private let cooldownSeconds: TimeInterval

    init(
        pool: [SourceLanguage] = SourceLanguage.defaultAutoPool,
        initialLanguage: SourceLanguage = .english,
        cooldownSeconds: TimeInterval = 1.25
    ) {
        let filtered = pool.filter { !$0.isAuto }
        self.activePool = filtered.isEmpty ? SourceLanguage.defaultAutoPool : filtered
        self.currentLocked = initialLanguage.isAuto ? (self.activePool.first ?? .english) : initialLanguage
        self.cooldownSeconds = cooldownSeconds
    }

    func updatePool(_ pool: [SourceLanguage]) {
        let concrete = pool.filter { !$0.isAuto }
        activePool = concrete.isEmpty ? SourceLanguage.defaultAutoPool : concrete
        if !activePool.contains(currentLocked), let first = activePool.first {
            currentLocked = first
        }
        resetStreak()
    }

    func forceLock(_ language: SourceLanguage, now: Date = Date()) {
        guard !language.isAuto else { return }
        currentLocked = language
        pendingChallenger = nil
        pendingStreak = 0
        lastSwitchDate = now
    }

    func resetStreak() {
        pendingChallenger = nil
        pendingStreak = 0
    }

    // MARK: - Text & Script Heuristics

    static func wordCount(of text: String) -> Int {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let ws = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        if ws >= 2 { return ws }
        // CJK / Thai without spaces: count non-punctuation script scalars as pseudo-words
        var nonSpaceChars = 0
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            let isScriptChar = (v >= 0x3040 && v <= 0x30FF) ||
                (v >= 0x4E00 && v <= 0x9FFF) ||
                (v >= 0xAC00 && v <= 0xD7AF) ||
                (v >= 0x0E00 && v <= 0x0E7F)
            if isScriptChar { nonSpaceChars += 1 }
        }
        return max(ws, (nonSpaceChars + 1) / 2)
    }

    static func detectScriptSignal(in text: String) -> (language: SourceLanguage, strength: Double, charCount: Int)? {
        var hiraganaKatakana = 0
        var han = 0
        var hangul = 0
        var thai = 0
        var frenchHints = 0
        var germanHints = 0
        var spanishHints = 0

        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (v >= 0x3040 && v <= 0x309F) || (v >= 0x30A0 && v <= 0x30FF) || (v >= 0x31F0 && v <= 0x31FF) {
                hiraganaKatakana += 1
            } else if (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF) {
                han += 1
            } else if (v >= 0xAC00 && v <= 0xD7AF) || (v >= 0x1100 && v <= 0x11FF) || (v >= 0x3130 && v <= 0x318F) {
                hangul += 1
            } else if v >= 0x0E00 && v <= 0x0E7F {
                thai += 1
            } else {
                switch v {
                case 0x00E7, 0x0153, 0x00EA, 0x00E8, 0x00E0, 0x00EE, 0x00F9, 0x00FB: // ç œ ê è à î ù û
                    frenchHints += 1
                case 0x00DF, 0x00E4, 0x00F6: // ß ä ö
                    germanHints += 1
                case 0x00F1, 0x00BF, 0x00A1, 0x00ED, 0x00F3, 0x00FA: // ñ ¿ ¡ í ó ú
                    spanishHints += 1
                default:
                    break
                }
            }
        }

        if hiraganaKatakana >= 1 {
            return (.japanese, hiraganaKatakana >= 2 ? 0.96 : 0.78, hiraganaKatakana + han)
        }
        if hangul >= 1 {
            return (.korean, hangul >= 2 ? 0.96 : 0.78, hangul)
        }
        if thai >= 2 {
            return (.thai, thai >= 4 ? 0.95 : 0.80, thai)
        }
        if han >= 2 {
            return (.chinese, han >= 3 ? 0.88 : 0.74, han)
        }
        if germanHints >= 1 {
            return (.german, 0.70, germanHints)
        }
        if spanishHints >= 1 {
            return (.spanish, 0.68, spanishHints)
        }
        if frenchHints >= 1 {
            return (.french, 0.66, frenchHints)
        }
        return nil
    }

    /// Classifies raw text among constrained pool using script + `NLLanguageRecognizer`.
    func detectTextLanguage(_ text: String) -> (language: SourceLanguage, confidence: Double)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let script = Self.detectScriptSignal(in: trimmed), activePool.contains(script.language), script.strength >= 0.74 {
            return (script.language, script.strength)
        }

        let recognizer = NLLanguageRecognizer()
        let allowedNL = activePool.compactMap { $0.nlLanguage }
        if !allowedNL.isEmpty {
            recognizer.languageConstraints = allowedNL
        }
        recognizer.processString(trimmed)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
        var bestLang: SourceLanguage?
        var bestProb: Double = 0
        for (nlLang, prob) in hypotheses {
            if let mapped = activePool.first(where: { $0.nlLanguage == nlLang }), prob > bestProb {
                bestProb = prob
                bestLang = mapped
            }
        }
        guard let lang = bestLang else { return nil }
        return (lang, bestProb)
    }

    /// Evaluates how plausible a candidate ASR transcript is in its claimed language.
    func scoreCandidate(_ candidate: RecognitionCandidate) -> Double {
        let trimmed = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !candidate.language.isAuto else { return -1.0 }

        var score: Double = 0.35
        let words = Self.wordCount(of: trimmed)

        // Length sanity (longer coherent transcripts carry stronger signal)
        score += min(0.18, Double(words) * 0.04)

        // Acoustic confidence (when available): penalize low-confidence cross-language hallucinations
        if candidate.averageConfidence > 0 {
            score += (candidate.averageConfidence - 0.50) * 0.55
            if candidate.averageConfidence < 0.58 {
                score -= 0.18
            }
        }
        if candidate.isFinal {
            score += 0.05
        }

        // Script agreement vs contradiction
        if let script = Self.detectScriptSignal(in: trimmed) {
            if script.language == candidate.language {
                score += 0.45 * script.strength
            } else if script.language == .chinese && candidate.language == .japanese {
                // Japanese legitimately uses Kanji without Kana in short nouns
                score += 0.12
            } else {
                score -= 0.55 * script.strength
            }
        }

        // NLLanguageRecognizer agreement (constrained to active pool)
        if let nlHit = detectTextLanguage(trimmed), trimmed.count >= 4 {
            if nlHit.language == candidate.language {
                score += nlHit.confidence * 0.38
            } else if nlHit.confidence >= 0.72 && words >= 2 {
                score -= nlHit.confidence * 0.25
            }
        }

        return min(max(score, 0.0), 1.4)
    }

    static func isSuspiciousPrimary(_ candidate: RecognitionCandidate?) -> Bool {
        guard let c = candidate else { return false }
        if c.averageConfidence > 0 && c.averageConfidence < 0.62 {
            return true
        }
        let words = c.text.split(whereSeparator: { $0.isWhitespace })
        if words.count >= 2 && words.allSatisfy({ $0.count <= 2 }) {
            return true
        }
        return false
    }

    static func dynamicBadge(forRawCode raw: String) -> String {
        let low = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let known = SourceLanguage.fromCode(low) {
            return known.shortBadge
        }
        let map: [(prefixes: [String], badge: String)] = [
            (["ru", "russian"], "🇷🇺 RU"),
            (["id", "indonesian"], "🇮🇩 ID"),
            (["it", "italian"], "🇮🇹 IT"),
            (["pt", "portuguese"], "🇵🇹 PT"),
            (["ar", "arabic"], "🇸🇦 AR"),
            (["hi", "hindi"], "🇮🇳 HI"),
            (["vi", "vietnamese"], "🇻🇳 VI"),
            (["ms", "malay"], "🇲🇾 MS"),
            (["nl", "dutch"], "🇳🇱 NL"),
            (["pl", "polish"], "🇵🇱 PL"),
            (["tr", "turkish"], "🇹🇷 TR"),
            (["uk", "ukrainian"], "🇺🇦 UK"),
            (["sv", "swedish"], "🇸🇪 SV"),
            (["fil", "tl", "tagalog"], "🇵🇭 TL")
        ]
        for entry in map where entry.prefixes.contains(where: { low == $0 || low.hasPrefix($0 + "-") || low.hasPrefix($0 + "_") }) {
            return entry.badge
        }
        let short = String(low.prefix(2)).uppercased()
        return short.isEmpty ? "🌐 AUTO" : "🌐 \(short)"
    }

    /// Evaluates simultaneous / buffered primary + probe candidates and enforces anti-flicker lock.
    func evaluate(candidates: [RecognitionCandidate], now: Date = Date()) -> Decision {
        let valid = candidates.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.language.isAuto }
        guard !valid.isEmpty else { return .stay(currentLocked) }

        var scored: [(candidate: RecognitionCandidate, score: Double)] = valid.map {
            ($0, scoreCandidate($0))
        }
        scored.sort { $0.score > $1.score }
        guard let best = scored.first else { return .stay(currentLocked) }

        let currentScore = scored.first(where: { $0.candidate.language == currentLocked })?.score ?? 0.32
        let winnerLang = best.candidate.language
        let winnerWords = Self.wordCount(of: best.candidate.text)

        // Text-level redirect fallback: if primary transcript itself strongly belongs to another pool language
        if valid.count == 1, winnerLang == currentLocked,
           let textHint = detectTextLanguage(best.candidate.text),
           textHint.language != currentLocked,
           textHint.confidence >= 0.85,
           winnerWords >= 2 {
            return applySwitchDecision(
                challenger: textHint.language,
                scoreMargin: 0.25,
                wordCount: winnerWords,
                unmistakableScript: Self.detectScriptSignal(in: best.candidate.text)?.strength ?? 0 >= 0.85,
                promotedText: best.candidate.text,
                confidence: textHint.confidence,
                now: now
            )
        }

        if winnerLang == currentLocked {
            resetStreak()
            return .stay(currentLocked)
        }

        let margin = best.score - currentScore
        let scriptSig = Self.detectScriptSignal(in: best.candidate.text)
        let unmistakableScript = (scriptSig?.language == winnerLang && (scriptSig?.strength ?? 0) >= 0.85 && (scriptSig?.charCount ?? 0) >= 2)

        return applySwitchDecision(
            challenger: winnerLang,
            scoreMargin: margin,
            wordCount: winnerWords,
            unmistakableScript: unmistakableScript,
            promotedText: best.candidate.text,
            confidence: min(1.0, max(0.0, best.score)),
            now: now
        )
    }

    /// Incorporates async authoritative confirmation (e.g. Gemini Flash Audio Auto-ID or Google `sl=auto`).
    func applyExternalDetection(
        detectedLanguage: SourceLanguage,
        confidence: Double,
        phraseWordCount: Int,
        now: Date = Date()
    ) -> Decision {
        guard !detectedLanguage.isAuto, activePool.contains(detectedLanguage) else {
            return .stay(currentLocked)
        }
        if detectedLanguage == currentLocked {
            resetStreak()
            return .stay(currentLocked)
        }
        let elapsed = now.timeIntervalSince(lastSwitchDate)
        guard elapsed >= cooldownSeconds else { return .stay(currentLocked) }
        guard (phraseWordCount >= 2 && confidence >= 0.72) || confidence >= 0.90 else {
            return .stay(currentLocked)
        }
        currentLocked = detectedLanguage
        resetStreak()
        lastSwitchDate = now
        return .switchTo(detectedLanguage, confidence: confidence, promotedText: nil)
    }

    private func applySwitchDecision(
        challenger: SourceLanguage,
        scoreMargin: Double,
        wordCount: Int,
        unmistakableScript: Bool,
        promotedText: String?,
        confidence: Double,
        now: Date
    ) -> Decision {
        let elapsed = now.timeIntervalSince(lastSwitchDate)
        if elapsed < cooldownSeconds && !unmistakableScript {
            return .stay(currentLocked)
        }

        // Anti-single-loanword protection: never flip on 1 Latin word unless repeated cleanly
        guard wordCount >= 2 || unmistakableScript else {
            return .stay(currentLocked)
        }

        if pendingChallenger == challenger {
            pendingStreak += 1
        } else {
            pendingChallenger = challenger
            pendingStreak = 1
        }

        let strongMargin = scoreMargin >= 0.22
        let sustainedMargin = (scoreMargin >= 0.14 && pendingStreak >= 2)

        if unmistakableScript || strongMargin || sustainedMargin {
            currentLocked = challenger
            resetStreak()
            lastSwitchDate = now
            return .switchTo(challenger, confidence: confidence, promotedText: promotedText)
        }

        return .stay(currentLocked)
    }
}
