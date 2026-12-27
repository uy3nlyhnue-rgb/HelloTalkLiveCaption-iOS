import Foundation
import NaturalLanguage
#if canImport(UIKit)
import UIKit
#endif

/// Bilingual Google Neural NMT client with 0ms LRU memory cache & HelloTalk idiom resolver.
final class TranslationManager {
    static let shared = TranslationManager()

    private let cache = NSCache<NSString, NSString>()
    private var debounceWorkItem: DispatchWorkItem?
    private var viToTargetDebounceWorkItem: DispatchWorkItem?
    private var activePartialTasks: [URLSessionDataTask] = []
    private let partialTaskLock = NSLock()
    private var isPartialInFlight = false
    private var partialInFlightStartedAt: CFAbsoluteTime = 0
    private var pendingPartialRequest: (text: String, sl: String, cacheKey: String, completion: (String) -> Void)?
    private let session: URLSession
    private var myMemoryQuotaExhaustedUntil: CFAbsoluteTime = 0
    private(set) var sourceLanguage: SourceLanguage = .english

    func setSourceLanguage(_ lang: SourceLanguage) {
        sourceLanguage = lang
    }

    // MARK: - Context & Terminology Memory

    private var recentSentences: [String] = []
    private(set) var glossary: [String] = []

    static func extractProperNames(from text: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var found: [String] = []
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex,
            unit: .word,
            scheme: .nameType,
            options: [.omitWhitespace, .omitPunctuation, .joinNames]
        ) { tag, range in
            if let tag = tag, tag == .personalName || tag == .placeName || tag == .organizationName {
                let name = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if name.count >= 2 { found.append(name) }
            }
            return true
        }
        return found
    }

    /// Remembers the last few committed sentences and proper names so refinement keeps names/terms consistent.
    func noteCommittedSentence(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        recentSentences.append(clean)
        if recentSentences.count > 4 { recentSentences.removeFirst(recentSentences.count - 4) }
        for name in Self.extractProperNames(from: clean) where !glossary.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            glossary.append(name)
            if glossary.count > 24 { glossary.removeFirst() }
        }
    }

    func resetConversationMemory() {
        recentSentences.removeAll()
        glossary.removeAll()
    }

    private let conversationalIdioms: [String: String] = [
        "what's up": "có chuyện gì thế / dạo này sao rồi",
        "whats up": "có chuyện gì thế / dạo này sao rồi",
        "how's it going": "dạo này sao rồi",
        "how are you": "bạn khỏe không",
        "how are you doing": "bạn dạo này thế nào",
        "i'm down": "mình đồng ý / tham gia nhé",
        "never mind": "đừng bận tâm / không sao đâu",
        "no worries": "không có chi / đừng lo nhé",
        "my bad": "lỗi của mình",
        "gotcha": "mình hiểu rồi nhé",
        "by the way": "nhân tiện thì",
        "take your time": "bạn cứ từ từ, không phải vội",
        "sounds good": "nghe hay đấy",
        "sounds great": "nghe tuyệt đấy",
        "can you hear me": "bạn nghe rõ mình nói không",
        "nice to meet you": "rất vui được làm quen với bạn",
        "see you later": "hẹn gặp lại bạn sau nhé",
        "to be honest": "thật lòng mà nói",
        "make sense": "nghe rất hợp lý đấy",
        "makes sense": "nghe rất hợp lý đấy",
        "i got it": "mình hiểu rồi",
        "what do you think": "bạn thấy sao",
        "let me know": "cho mình biết nhé",
        "hold on": "chờ mình một chút",
        "hold on a sec": "đợi mình một giây nhé",
        "hang on": "chờ chút nhé",
        "no problem": "không vấn đề gì đâu",
        "you bet": "chắc chắn rồi",
        "keep in touch": "giữ liên lạc nhé",
        "long time no see": "lâu lắm rồi không gặp bạn",
        "for real": "thật luôn hả",
        "no way": "không thể nào / thật á",
        "same here": "mình cũng vậy",
        "i see": "à mình hiểu rồi",
        "go ahead": "bạn cứ nói tiếp đi",
        "up to you": "tùy bạn quyết định nhé",
        "it's up to you": "tùy bạn quyết định nhé",
        "not really": "cũng không hẳn vậy",
        "good for you": "chúc mừng bạn nhé / hay quá",
        "that's awesome": "tuyệt vời quá đi",
        "fair enough": "cũng hợp lý đấy",
        "i feel you": "mình hiểu cảm giác của bạn",
        "you know what i mean": "bạn hiểu ý mình chứ",
        "long story short": "nói ngắn gọn lại là",
        "at the end of the day": "suy cho cùng thì",
        "not gonna lie": "nói thật lòng nhé",
        "what's going on": "có chuyện gì đang xảy ra thế",
        "nothing much": "cũng không có gì đặc biệt",
        "take care": "giữ gìn sức khỏe nhé",
        "have a good one": "chúc bạn một ngày vui vẻ nhé",
        "be right back": "mình quay lại ngay nhé",
        "my pleasure": "rất hân hạnh / không có gì đâu",
        "don't mention it": "đừng khách sáo nhé",
        "figure it out": "tìm cách giải quyết thôi",
        "hang out": "đi chơi / tụ tập",
        "chill out": "thư giãn đi nào",
        "calm down": "bình tĩnh lại nào",
        "cheer up": "vui lên đi nào",
        "how come": "sao lại thế",
        "catch up": "bắt kịp / trò chuyện bù nhé"
    ]

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 2.2
        cfg.timeoutIntervalForResource = 3.2
        cfg.httpMaximumConnectionsPerHost = 6
        self.session = URLSession(configuration: cfg)
        cache.countLimit = 500
    }

    func normalizeSpokenSource(_ text: String) -> String {
        guard sourceLanguage == .english || sourceLanguage == .auto else { return text }
        var out = text
        let rules: [(String, String)] = [
            (#"\bgonna\b"#, "going to"),
            (#"\bwanna\b"#, "want to"),
            (#"\bgotta\b"#, "have to"),
            (#"\bkinda\b"#, "kind of"),
            (#"\bsorta\b"#, "sort of"),
            (#"\bdunno\b"#, "don't know"),
            (#"\blemme\b"#, "let me"),
            (#"\bgimme\b"#, "give me"),
            (#"\boutta\b"#, "out of"),
            (#"\btryna\b"#, "trying to"),
            (#"\bfinna\b"#, "going to"),
            (#"\bimma\b"#, "I am going to"),
            (#"\bshoulda\b"#, "should have"),
            (#"\bcoulda\b"#, "could have"),
            (#"\bwoulda\b"#, "would have"),
            (#"\by'all\b"#, "you all"),
            (#"\bbetcha\b"#, "bet you")
        ]
        for (pat, rep) in rules {
            out = out.replacingOccurrences(of: pat, with: rep, options: [.regularExpression, .caseInsensitive])
        }
        return out
    }

    func polishNaturalVietnamese(_ rawVi: String) -> String {
        var s = rawVi.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        // Friendly HelloTalk voice-room tone ("mình - bạn")
        s = s.replacingOccurrences(of: #"(?<![\p{L}])Tôi(?![\p{L}])"#, with: "Mình", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?<![\p{L}])tôi(?![\p{L}])"#, with: "mình", options: .regularExpression)
        s = s.replacingOccurrences(of: "Điều đó nghe có vẻ", with: "Nghe có vẻ")
        s = s.replacingOccurrences(of: "điều đó nghe có vẻ", with: "nghe có vẻ")
        s = s.replacingOccurrences(of: "Nó có nghĩa là", with: "Nghĩa là")
        s = s.replacingOccurrences(of: "nó có nghĩa là", with: "nghĩa là")
        s = s.replacingOccurrences(of: "Đó là lý do tại sao", with: "Vì vậy nên")
        s = s.replacingOccurrences(of: "đó là lý do tại sao", with: "vì vậy nên")
        s = s.replacingOccurrences(of: "Bạn có nghĩ vậy không", with: "Bạn thấy sao")
        return s
    }

    func translatePartialDebounced(text: String, completion: @escaping (String) -> Void) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return }

        let sl = sourceLanguage.translateCode
        let cacheKey = "\(sl)2vi:\(clean)"
        if let fast = lookupFast(cacheKey, rawNormalized: clean) {
            completion(fast)
            return
        }

        let normalized = normalizeSpokenSource(clean)
        partialTaskLock.lock()
        let inFlight = isPartialInFlight
        let elapsed = CFAbsoluteTimeGetCurrent() - partialInFlightStartedAt
        if inFlight && elapsed < 0.25 {
            // Keep the current in-flight HTTP request alive so continuous speech yields steady live updates,
            // and queue the newest text to fire immediately upon completion.
            pendingPartialRequest = (normalized, sl, cacheKey, completion)
            partialTaskLock.unlock()
            return
        }
        partialTaskLock.unlock()

        if inFlight {
            cancelActivePartialTasks()
        }

        DispatchQueue.main.async { [weak self] in
            self?.debounceWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.dispatchPartialTranslation(text: normalized, sl: sl, cacheKey: cacheKey, completion: completion)
            }
            self?.debounceWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: item)
        }
    }

    private func dispatchPartialTranslation(text: String, sl: String, cacheKey: String, completion: @escaping (String) -> Void) {
        partialTaskLock.lock()
        isPartialInFlight = true
        partialInFlightStartedAt = CFAbsoluteTimeGetCurrent()
        pendingPartialRequest = nil
        partialTaskLock.unlock()

        queryGoogleNMTFastRace(text: text, from: sl, to: "vi", cacheKey: cacheKey) { [weak self] rawVi in
            guard let self = self else { return }
            let polished = self.polishNaturalVietnamese(rawVi)
            if !polished.isEmpty {
                self.cache.setObject(polished as NSString, forKey: cacheKey as NSString)
                completion(polished)
            }

            self.partialTaskLock.lock()
            let next = self.pendingPartialRequest
            self.pendingPartialRequest = nil
            self.isPartialInFlight = false
            self.partialTaskLock.unlock()

            if let next = next, next.cacheKey != cacheKey {
                if let cachedNext = self.lookupFast(next.cacheKey, rawNormalized: next.text) {
                    next.completion(cachedNext)
                } else {
                    self.dispatchPartialTranslation(text: next.text, sl: next.sl, cacheKey: next.cacheKey, completion: next.completion)
                }
            }
        }
    }

    private func cancelActivePartialTasks() {
        partialTaskLock.lock()
        let tasks = activePartialTasks
        activePartialTasks.removeAll()
        isPartialInFlight = false
        pendingPartialRequest = nil
        partialTaskLock.unlock()
        for t in tasks { t.cancel() }
    }

    private func queryGoogleNMTFastRace(
        text: String,
        from sl: String,
        to tl: String,
        cacheKey: String,
        completion: @escaping (String) -> Void
    ) {
        let raceMirrors = Array(Self.googleTranslateMirrors.prefix(2))
        guard !raceMirrors.isEmpty else { return }

        var finished = false
        var remaining = raceMirrors.count
        let stateLock = NSLock()
        var spawned: [URLSessionDataTask] = []

        for endpoint in raceMirrors {
            var comps = URLComponents(string: endpoint.baseUrl)
            comps?.queryItems = [
                URLQueryItem(name: "client", value: endpoint.client),
                URLQueryItem(name: "sl", value: sl),
                URLQueryItem(name: "tl", value: tl),
                URLQueryItem(name: "dt", value: "t"),
                URLQueryItem(name: "q", value: text)
            ]
            guard let url = comps?.url else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 1.4
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")

            var taskRef: URLSessionDataTask?
            let task = session.dataTask(with: req) { [weak self] data, response, err in
                let statusOk = (response as? HTTPURLResponse).map { (200...299).contains($0.statusCode) } ?? true
                let parsedText: String? = (statusOk && err == nil)
                    ? data.flatMap { Self.parseGoogleSingleResponse($0)?.translated }
                    : nil

                stateLock.lock()
                if let translated = parsedText, !translated.isEmpty, !finished {
                    finished = true
                    let siblings = spawned.filter { $0 !== taskRef }
                    stateLock.unlock()
                    for s in siblings { s.cancel() }
                    self?.cache.setObject(translated as NSString, forKey: cacheKey as NSString)
                    DispatchQueue.main.async {
                        completion(translated)
                    }
                    return
                }
                remaining -= 1
                let allFailed = remaining <= 0 && !finished
                stateLock.unlock()

                if allFailed {
                    self?.queryGoogleNMTFull(text: text, from: sl, to: tl, cacheKey: cacheKey, romCacheKey: nil, attempt: 2) { rawVi, _, _ in
                        completion(rawVi)
                    }
                }
            }
            taskRef = task
            stateLock.lock()
            spawned.append(task)
            stateLock.unlock()
            partialTaskLock.lock()
            activePartialTasks.append(task)
            partialTaskLock.unlock()
            task.resume()
        }
    }

    func translateFinal(
        text: String,
        contextSentence: String? = nil,
        geminiApiKey: String? = nil,
        onDetectedLanguage: ((SourceLanguage) -> Void)? = nil,
        onPolish: ((String) -> Void)? = nil,
        completion: @escaping (String) -> Void
    ) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        noteCommittedSentence(clean)

        DispatchQueue.main.async { [weak self] in
            self?.debounceWorkItem?.cancel()
            self?.debounceWorkItem = nil
        }
        cancelActivePartialTasks()

        let sl = sourceLanguage.translateCode
        let cacheKey = "\(sl)2vi:\(clean)"
        let aiCacheKey = "\(sl)2vi_ai:\(clean)"

        if let aiCached = cache.object(forKey: aiCacheKey as NSString) as String? {
            completion(aiCached)
            return
        }

        let deliverTier1: (String) -> Void = { [weak self] vi in
            completion(vi)
            guard let self = self, let onPolish = onPolish else { return }
            let key = (geminiApiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let wordCount = clean.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.count
            if key.count > 15 && (wordCount >= 2 || clean.count >= 4) {
                self.polishWithGeminiFlash(
                    sourceText: clean,
                    draftVietnamese: vi,
                    contextSentence: contextSentence,
                    apiKey: key
                ) { [weak self] refined in
                    self?.cache.setObject(refined as NSString, forKey: aiCacheKey as NSString)
                    self?.cache.setObject(refined as NSString, forKey: cacheKey as NSString)
                    onPolish(refined)
                }
            }
        }

        if let fast = lookupFast(cacheKey, rawNormalized: clean) {
            deliverTier1(fast)
            return
        }

        let normalized = normalizeSpokenSource(clean)
        let words = normalized.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        let needsContextPronoun = words.count <= 14 && normalized.range(of: #"\b(it|that|this|they|them|he|she|his|her|there|one|so|such)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        let startsWithContinuation = words.count <= 14 && normalized.range(of: #"^(and|but|so|because|or|then|also|well|actually|yeah|no)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        let effectiveCtx = (contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? (recentSentences.count >= 2 ? recentSentences[recentSentences.count - 2] : nil)
        if let ctx = effectiveCtx,
           (words.count <= 4 || needsContextPronoun || startsWithContinuation) {
            let paired = "\(normalizeSpokenSource(ctx))\n\(normalized)"
            queryGoogleNMTFull(text: paired, from: sl, to: "vi", cacheKey: nil, romCacheKey: nil, attempt: 0) { [weak self] full, _, detectedCode in
                if let code = detectedCode, let detLang = SourceLanguage.fromCode(code) {
                    onDetectedLanguage?(detLang)
                }
                let rawReply = full.components(separatedBy: "\n").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? full
                let reply = self?.polishNaturalVietnamese(rawReply) ?? rawReply
                self?.cache.setObject(reply as NSString, forKey: cacheKey as NSString)
                deliverTier1(reply)
            }
            return
        }

        queryGoogleNMTFull(text: normalized, from: sl, to: "vi", cacheKey: cacheKey, romCacheKey: nil, attempt: 0) { [weak self] rawVi, _, detectedCode in
            if let code = detectedCode, let detLang = SourceLanguage.fromCode(code) {
                onDetectedLanguage?(detLang)
            }
            let polished = self?.polishNaturalVietnamese(rawVi) ?? rawVi
            self?.cache.setObject(polished as NSString, forKey: cacheKey as NSString)
            deliverTier1(polished)
        }
    }

    func translateViToTarget(vietnameseText: String, completion: @escaping (String) -> Void) {
        translateViToTargetWithPhonetic(vietnameseText: vietnameseText) { translated, _ in
            completion(translated)
        }
    }

    func translateViToTargetDebounced(vietnameseText: String, completion: @escaping (String, String) -> Void) {
        let clean = vietnameseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 2 else { return }
        let lang = sourceLanguage.pttTargetLanguage
        let tl = lang.translateCode
        let key = "vi2\(tl):\(clean)"
        let romKey = "vi2\(tl)_rm:\(clean)"
        if let cached = cache.object(forKey: key as NSString) as String? {
            let cachedRm = cache.object(forKey: romKey as NSString) as String?
            let phonetic = PhoneticHelper.shared.formatPronunciation(targetText: cached, language: lang, remoteTransliteration: cachedRm)
            completion(cached, phonetic)
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.viToTargetDebounceWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.queryGoogleNMTFull(text: clean, from: "vi", to: tl, cacheKey: key, romCacheKey: romKey, preferSourceTranslit: false) { translated, remoteRm, _ in
                    let phonetic = PhoneticHelper.shared.formatPronunciation(targetText: translated, language: lang, remoteTransliteration: remoteRm)
                    completion(translated, phonetic)
                }
            }
            self?.viToTargetDebounceWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
        }
    }

    func translateViToTargetWithPhonetic(
        vietnameseText: String,
        geminiApiKey: String? = nil,
        onPolish: ((String, String) -> Void)? = nil,
        completion: @escaping (String, String) -> Void
    ) {
        let clean = vietnameseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            self?.viToTargetDebounceWorkItem?.cancel()
            self?.viToTargetDebounceWorkItem = nil
        }

        let lang = sourceLanguage.pttTargetLanguage
        let tl = lang.translateCode
        let key = "vi2\(tl):\(clean)"
        let romKey = "vi2\(tl)_rm:\(clean)"

        let deliver: (String, String) -> Void = { [weak self] translated, phonetic in
            completion(translated, phonetic)
            guard let self = self, let onPolish = onPolish else { return }
            let gKey = (geminiApiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if gKey.count > 15 && clean.components(separatedBy: .whitespaces).filter({ !$0.isEmpty }).count >= 2 {
                self.polishVietnameseToTargetWithGemini(
                    vietnameseText: clean,
                    draftTarget: translated,
                    targetLanguage: lang,
                    apiKey: gKey
                ) { polishedText in
                    let polishedPhon = PhoneticHelper.shared.formatPronunciation(
                        targetText: polishedText,
                        language: lang,
                        remoteTransliteration: nil
                    )
                    self.cache.setObject(polishedText as NSString, forKey: key as NSString)
                    onPolish(polishedText, polishedPhon)
                }
            }
        }

        if let cached = cache.object(forKey: key as NSString) as String? {
            let cachedRm = cache.object(forKey: romKey as NSString) as String?
            let phonetic = PhoneticHelper.shared.formatPronunciation(targetText: cached, language: lang, remoteTransliteration: cachedRm)
            deliver(cached, phonetic)
            return
        }
        queryGoogleNMTFull(text: clean, from: "vi", to: tl, cacheKey: key, romCacheKey: romKey, preferSourceTranslit: false) { translated, remoteRm, _ in
            let phonetic = PhoneticHelper.shared.formatPronunciation(targetText: translated, language: lang, remoteTransliteration: remoteRm)
            deliver(translated, phonetic)
        }
    }

    private func polishVietnameseToTargetWithGemini(
        vietnameseText: String,
        draftTarget: String,
        targetLanguage: SourceLanguage,
        apiKey: String,
        completion: @escaping (String) -> Void
    ) {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=\(apiKey)") else { return }
        let ctxBlock = recentSentences.isEmpty ? "" : "Recent room context: " + recentSentences.suffix(3).map { "\"\($0)\"" }.joined(separator: " / ") + "\n"
        let prompt = """
        Convert this spoken Vietnamese sentence into natural, conversational \(targetLanguage.displayNameVi) suitable for speaking aloud or sending in a live chat/voice room.
        \(ctxBlock)Vietnamese: "\(vietnameseText)"
        Draft translation: "\(draftTarget)"
        Return ONLY the 1 natural sentence in \(targetLanguage.displayNameVi), no quotes, no explanation.
        """
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 3.2
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["contents": [["parts": [["text": prompt]]]]])

        session.dataTask(with: req) { data, response, err in
            guard let data = data, err == nil,
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  var raw = parts.first?["text"] as? String else { return }
            raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'"))
            guard !raw.isEmpty, raw.count <= max(80, vietnameseText.count * 5) else { return }
            DispatchQueue.main.async {
                completion(raw)
            }
        }.resume()
    }

    /// Looks up a tapped word: returns Vietnamese meaning + pronunciation guide (auto-detects exact language if in Auto mode).
    func translateWordWithPhonetic(
        word: String,
        hintLanguage: SourceLanguage? = nil,
        completion: @escaping (_ vietnamese: String, _ phonetic: String) -> Void
    ) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let resolvedHint = (hintLanguage?.isAuto == false) ? hintLanguage : nil
        let initialLang = resolvedHint ?? (sourceLanguage.isAuto ? (AutoLanguageDetector.detectScriptSignal(in: clean)?.language ?? .auto) : sourceLanguage)
        let sl = initialLang.translateCode
        let cacheKey = "\(sl)2vi_w:\(clean.lowercased())"
        let romCacheKey = "\(sl)2vi_wrm:\(clean.lowercased())"

        if let cachedVi = cache.object(forKey: cacheKey as NSString) as String? {
            let cachedRm = cache.object(forKey: romCacheKey as NSString) as String?
            let phonLang = initialLang.isAuto ? (AutoLanguageDetector.detectScriptSignal(in: clean)?.language ?? .english) : initialLang
            let guide = PhoneticHelper.shared.formatPronunciation(targetText: clean, language: phonLang, remoteTransliteration: cachedRm)
            completion(cachedVi, guide)
            return
        }

        queryGoogleNMTFull(text: clean, from: sl, to: "vi", cacheKey: cacheKey, romCacheKey: romCacheKey, preferSourceTranslit: true) { rawVi, remoteRm, detectedCode in
            let finalLang = (detectedCode.flatMap { SourceLanguage.fromCode($0) }) ?? (initialLang.isAuto ? .english : initialLang)
            let guide = PhoneticHelper.shared.formatPronunciation(targetText: clean, language: finalLang, remoteTransliteration: remoteRm)
            completion(rawVi, guide)
        }
    }

    func translateViToEn(vietnameseText: String, completion: @escaping (String) -> Void) {
        translateViToTarget(vietnameseText: vietnameseText, completion: completion)
    }

    /// Always translates Vietnamese -> English (`en`) regardless of live-caption sourceLanguage,
    /// and invokes `completion(nil)` if all endpoints fail or time out so UI spinners always stop.
    func translateVietnameseToEnglish(_ text: String, completion: @escaping (String?) -> Void) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        let cacheKey = "vi2en:\(clean)"
        if let cached = cache.object(forKey: cacheKey as NSString) as String? {
            DispatchQueue.main.async { completion(cached) }
            return
        }

        let stateLock = NSLock()
        var finished = false
        let finishOnce: (String?) -> Void = { result in
            stateLock.lock()
            let shouldCall = !finished
            finished = true
            stateLock.unlock()
            guard shouldCall else { return }
            DispatchQueue.main.async { completion(result) }
        }

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 7.5) {
            finishOnce(nil)
        }

        queryGoogleNMTFull(text: clean, from: "vi", to: "en", cacheKey: cacheKey, romCacheKey: nil) { translated, _, _ in
            let out = translated.trimmingCharacters(in: .whitespacesAndNewlines)
            finishOnce(out.isEmpty ? nil : out)
        }
    }

    /// Always translates English -> Vietnamese (`vi`) regardless of live-caption sourceLanguage,
    /// returning `nil` on timeout/failure so saved sentences always have reliable Vietnamese meanings.
    func translateEnglishToVietnamese(_ text: String, completion: @escaping (String?) -> Void) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            DispatchQueue.main.async { completion(nil) }
            return
        }
        let normalized = normalizeSpokenSource(clean)
        let cacheKey = "en2vi:\(clean)"
        if let fast = lookupFast(cacheKey, rawNormalized: clean) {
            DispatchQueue.main.async { completion(fast) }
            return
        }

        let stateLock = NSLock()
        var finished = false
        let finishOnce: (String?) -> Void = { result in
            stateLock.lock()
            let shouldCall = !finished
            finished = true
            stateLock.unlock()
            guard shouldCall else { return }
            DispatchQueue.main.async { completion(result) }
        }

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 7.5) {
            finishOnce(nil)
        }

        queryGoogleNMTFull(text: normalized, from: "en", to: "vi", cacheKey: cacheKey, romCacheKey: nil) { [weak self] translated, _, _ in
            let polished = self?.polishNaturalVietnamese(translated) ?? translated
            let out = polished.trimmingCharacters(in: .whitespacesAndNewlines)
            if !out.isEmpty {
                self?.cache.setObject(out as NSString, forKey: cacheKey as NSString)
            }
            finishOnce(out.isEmpty ? nil : out)
        }
    }

    private func lookupFast(_ cacheKey: String, rawNormalized: String) -> String? {
        if sourceLanguage == .english || sourceLanguage == .auto {
            let norm = rawNormalized.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:"))
            if let idiom = conversationalIdioms[norm] { return idiom }
        }
        return cache.object(forKey: cacheKey as NSString) as String?
    }

    static func parseGoogleSingleResponse(_ data: Data, preferSourceTranslit: Bool = false) -> (translated: String, translit: String?, detectedCode: String?)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = root.first as? [[Any]] else {
            return nil
        }
        let joined = segments.compactMap { $0.first as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return nil }

        let translitParts = segments.compactMap { seg -> String? in
            guard seg.first is NSNull else { return nil }
            if preferSourceTranslit, seg.count >= 4, let srcRm = seg[3] as? String, !srcRm.isEmpty {
                return srcRm
            }
            if seg.count >= 3, let dstRm = seg[2] as? String, !dstRm.isEmpty {
                return dstRm
            }
            return nil
        }
        let remoteRm = translitParts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let detectedCode = root.count >= 3 ? (root[2] as? String) : nil
        return (joined, remoteRm.isEmpty ? nil : remoteRm, detectedCode)
    }

    private func queryGoogleNMT(text: String, from sl: String, to tl: String, cacheKey: String?, completion: @escaping (String) -> Void) {
        queryGoogleNMTFull(text: text, from: sl, to: tl, cacheKey: cacheKey, romCacheKey: nil) { translated, _, _ in
            completion(translated)
        }
    }

    private static let googleTranslateMirrors: [(baseUrl: String, client: String)] = [
        ("https://translate.googleapis.com/translate_a/single", "gtx"),
        ("https://translate.google.com/translate_a/single", "gtx"),
        ("https://clients5.google.com/translate_a/single", "gtx")
    ]

    private func queryGoogleNMTFull(
        text: String,
        from sl: String,
        to tl: String,
        cacheKey: String?,
        romCacheKey: String?,
        preferSourceTranslit: Bool = false,
        attempt: Int = 0,
        completion: @escaping (String, String?, String?) -> Void
    ) {
        let mirrors = Self.googleTranslateMirrors
        guard attempt < mirrors.count else {
            runTranslationFallbackChain(text: text, from: sl, to: tl, cacheKey: cacheKey, completion: completion)
            return
        }
        let endpoint = mirrors[attempt]
        var comps = URLComponents(string: endpoint.baseUrl)
        comps?.queryItems = [
            URLQueryItem(name: "client", value: endpoint.client),
            URLQueryItem(name: "sl", value: sl),
            URLQueryItem(name: "tl", value: tl),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "dt", value: "rm"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = comps?.url else {
            queryGoogleNMTFull(text: text, from: sl, to: tl, cacheKey: cacheKey, romCacheKey: romCacheKey, preferSourceTranslit: preferSourceTranslit, attempt: attempt + 1, completion: completion)
            return
        }

        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { [weak self] data, response, err in
            let statusOk = (response as? HTTPURLResponse).map { (200...299).contains($0.statusCode) } ?? true
            if statusOk,
               let data = data, err == nil,
               let parsed = Self.parseGoogleSingleResponse(data, preferSourceTranslit: preferSourceTranslit) {
                if let ck = cacheKey {
                    self?.cache.setObject(parsed.translated as NSString, forKey: ck as NSString)
                }
                if let rck = romCacheKey, let rm = parsed.translit, !rm.isEmpty {
                    self?.cache.setObject(rm as NSString, forKey: rck as NSString)
                }
                DispatchQueue.main.async {
                    completion(parsed.translated, parsed.translit, parsed.detectedCode)
                }
                return
            }

            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.queryGoogleNMTFull(
                    text: text,
                    from: sl,
                    to: tl,
                    cacheKey: cacheKey,
                    romCacheKey: romCacheKey,
                    preferSourceTranslit: preferSourceTranslit,
                    attempt: attempt + 1,
                    completion: completion
                )
            }
        }.resume()
    }

    private func runTranslationFallbackChain(
        text: String,
        from sl: String,
        to tl: String,
        cacheKey: String?,
        completion: @escaping (String, String?, String?) -> Void
    ) {
        let finishWithTranslation: (String) -> Void = { [weak self] translated in
            if let ck = cacheKey {
                self?.cache.setObject(translated as NSString, forKey: ck as NSString)
            }
            DispatchQueue.main.async {
                completion(translated, nil, nil)
            }
        }

        // MyMemory removed from the chain (daily quota warnings); on total failure we stay silent and keep the last good text.
        let tryMyMemoryIfAvailable: () -> Void = { }

        let tryGeminiOrMyMemory: () -> Void = { [weak self] in
            let key = (UserDefaults.standard.string(forKey: "gemini_api_key") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if key.count > 15 {
                self?.queryGeminiDirectFallback(text: text, targetCode: tl, apiKey: key) { translated in
                    if let t = translated {
                        finishWithTranslation(t)
                    } else {
                        tryMyMemoryIfAvailable()
                    }
                }
            } else {
                tryMyMemoryIfAvailable()
            }
        }

        queryLingvaFallback(text: text, from: sl, to: tl) { translated in
            if let t = translated {
                finishWithTranslation(t)
            } else {
                tryGeminiOrMyMemory()
            }
        }
    }

    static func parseLingvaResponse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = root["translation"] as? String else { return nil }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    private func queryLingvaFallback(text: String, from sl: String, to tl: String, completion: @escaping (String?) -> Void) {
        guard let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://lingva.ml/api/v1/\(sl)/\(tl)/\(encoded)") else {
            completion(nil)
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.0
        session.dataTask(with: req) { data, response, err in
            guard let data = data, err == nil,
                  let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let translated = Self.parseLingvaResponse(data) else {
                completion(nil)
                return
            }
            completion(translated)
        }.resume()
    }

    private func queryGeminiDirectFallback(text: String, targetCode: String, apiKey: String, completion: @escaping (String?) -> Void) {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent?key=\(apiKey)") else {
            completion(nil)
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 3.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let targetName = (targetCode == "vi") ? "tiếng Việt" : targetCode
        let prompt = "Dịch ngắn gọn, tự nhiên câu sau sang \(targetName). Chỉ trả về đúng bản dịch, không giải thích:\n\(text)"
        let body: [String: Any] = ["contents": [["parts": [["text": prompt]]]]]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        session.dataTask(with: req) { data, response, err in
            guard let data = data, err == nil,
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  let raw = parts.first?["text"] as? String else {
                completion(nil)
                return
            }
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'"))
            completion(clean.isEmpty ? nil : clean)
        }.resume()
    }

    /// Parses MyMemory JSON and rejects daily-quota warning payloads so they are never cached or displayed.
    static func parseMyMemoryResponse(_ data: Data) -> (translated: String?, quotaExhausted: Bool) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (nil, false)
        }
        if let quotaFinished = root["quotaFinished"] as? Bool, quotaFinished {
            return (nil, true)
        }
        if let status = root["responseStatus"] as? Int, status != 200 {
            return (nil, status == 429)
        }
        if let statusStr = root["responseStatus"] as? String, statusStr != "200" {
            return (nil, statusStr == "429")
        }
        guard let resp = root["responseData"] as? [String: Any],
              let translated = resp["translatedText"] as? String else {
            return (nil, false)
        }
        let cleanOut = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOut.isEmpty else { return (nil, false) }
        let upper = cleanOut.uppercased()
        if upper.contains("MYMEMORY WARNING") ||
           upper.contains("USAGELIMITS.PHP") ||
           upper.contains("AVAILABLE FREE TRANSLATIONS") {
            return (nil, true)
        }
        return (cleanOut, false)
    }

    private func queryMyMemoryFallback(text: String, from sl: String, to tl: String, cacheKey: String?, completion: @escaping (String, String?) -> Void) {
        var comps = URLComponents(string: "https://api.mymemory.translated.net/get")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "\(sl)|\(tl)")
        ]
        guard let url = comps?.url else { return }
        session.dataTask(with: url) { [weak self] data, _, err in
            guard let data = data, err == nil else { return }
            let parsed = Self.parseMyMemoryResponse(data)
            if parsed.quotaExhausted {
                self?.myMemoryQuotaExhaustedUntil = CFAbsoluteTimeGetCurrent() + 1800
                return
            }
            guard let cleanOut = parsed.translated else { return }
            if let ck = cacheKey {
                self?.cache.setObject(cleanOut as NSString, forKey: ck as NSString)
            }
            DispatchQueue.main.async {
                completion(cleanOut, nil)
            }
        }.resume()
    }

    private func polishWithGeminiFlash(
        sourceText: String,
        draftVietnamese: String,
        contextSentence: String?,
        apiKey: String,
        completion: @escaping (String) -> Void
    ) {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-lite:generateContent?key=\(apiKey)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 2.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let history = recentSentences.dropLast().suffix(5)
        var ctxBlock = ""
        if !history.isEmpty {
            ctxBlock += "Ngữ cảnh các câu trước: " + history.map { "\"\($0)\"" }.joined(separator: " / ") + "\n"
        } else if let c = contextSentence, !c.isEmpty {
            ctxBlock += "Câu trước đó: \"\(c)\"\n"
        }
        if !glossary.isEmpty {
            ctxBlock += "Tên riêng/thuật ngữ giữ nguyên, dùng nhất quán: " + glossary.suffix(12).joined(separator: ", ") + "\n"
        }
        let prompt = """
        Bạn là phiên dịch viên hội thoại đời thường (phòng voice HelloTalk). Dịch câu nói sau sang tiếng Việt như người Việt nói chuyện tự nhiên:
        - Xưng hô thân mật, phù hợp ngữ cảnh (mình/bạn), không dịch word-by-word.
        - Giữ nguyên tên riêng; thành ngữ/tiếng lóng dịch theo nghĩa thực tế.
        - Câu gốc là kết quả nhận dạng giọng nói nên có thể sai từ đồng âm: hãy tự sửa theo ngữ cảnh trước khi dịch.
        \(ctxBlock)Câu gốc (\(sourceLanguage.displayNameVi)): "\(sourceText)"
        Bản nháp NMT: "\(draftVietnamese)"
        Chỉ trả về DUY NHẤT 1 câu tiếng Việt hoàn chỉnh, không giải thích, không ngoặc kép.
        """
        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": ["temperature": 0.2, "maxOutputTokens": 200]
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        session.dataTask(with: req) { data, response, err in
            guard let data = data, err == nil,
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  var raw = parts.first?["text"] as? String else { return }
            raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"“”'"))
            guard !raw.isEmpty, raw.count <= max(80, sourceText.count * 4) else { return }
            DispatchQueue.main.async {
                completion(raw)
            }
        }.resume()
    }

    struct AudioAutoRecognitionResult: Equatable {
        let language: SourceLanguage?
        let rawLanguageCode: String
        let badge: String
        let transcript: String
        let vietnamese: String
    }

    static func parseGeminiAudioAutoResult(_ rawText: String) -> (language: SourceLanguage, transcript: String, vietnamese: String)? {
        guard let dyn = parseGeminiAudioDynamicResult(rawText), let known = dyn.language else { return nil }
        return (known, dyn.transcript, dyn.vietnamese)
    }

    static func parseGeminiAudioDynamicResult(_ rawText: String) -> (language: SourceLanguage?, rawCode: String, transcript: String, vietnamese: String)? {
        let cleaned = rawText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let data = cleaned.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let langCode = dict["lang"] as? String,
           let transcript = (dict["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           let vi = (dict["vi"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !langCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !transcript.isEmpty, !vi.isEmpty {
            let code = langCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return (SourceLanguage.fromCode(code), code, transcript, vi)
        }

        let parts = cleaned.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map {
            String($0).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty, !parts[2].isEmpty {
            let code = parts[0].lowercased()
            return (SourceLanguage.fromCode(code), code, parts[1], parts[2])
        }
        return nil
    }

    static func parseGroqVerboseJson(_ data: Data) -> (languageCode: String, text: String)? {
        guard let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = (dict["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return nil
        }
        let langRaw = (dict["language"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "auto"
        return (langRaw.isEmpty ? "auto" : langRaw, text)
    }

    /// Unified Tier-2 Audio Auto-ID: prefers ultra-fast Groq Whisper (`whisper-large-v3-turbo`, ~0.4s, 99+ languages)
    /// when `groqApiKey` is configured, falling back to Gemini 2.0 Flash Audio when `geminiApiKey` is set.
    func recognizeAndTranslateAudioTier2(
        wavData: Data,
        poolLanguages: [SourceLanguage],
        groqApiKey: String?,
        geminiApiKey: String?,
        completion: @escaping (AudioAutoRecognitionResult?) -> Void
    ) {
        let gq = (groqApiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if gq.count > 15 {
            recognizeAndTranslateWithGroqWhisper(wavData: wavData, apiKey: gq, completion: completion)
            return
        }
        let gm = (geminiApiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if gm.count > 15 {
            recognizeAndTranslateWithGeminiAudioDynamic(wavData: wavData, poolLanguages: poolLanguages, apiKey: gm, completion: completion)
        }
    }

    func recognizeAndTranslateWithGroqWhisper(
        wavData: Data,
        apiKey: String,
        completion: @escaping (AudioAutoRecognitionResult?) -> Void
    ) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count > 15, wavData.count > 1000,
              let url = URL(string: "https://api.groq.com/openai/v1/audio/transcriptions") else {
            return
        }

        let boundary = "HTLiveBoundary-\(UUID().uuidString)"
        var body = Data()
        let appendField: (String, String) -> Void = { name, value in
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"clip.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wavData)
        body.append("\r\n".data(using: .utf8)!)
        appendField("model", "whisper-large-v3-turbo")
        appendField("response_format", "verbose_json")
        appendField("temperature", "0")
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 4.5
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        session.dataTask(with: req) { [weak self] data, response, err in
            guard let self = self,
                  let data = data, err == nil,
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let parsed = Self.parseGroqVerboseJson(data) else {
                return
            }
            let mapped = SourceLanguage.fromCode(parsed.languageCode)
            let sl = mapped?.translateCode ?? "auto"
            let badge = AutoLanguageDetector.dynamicBadge(forRawCode: parsed.languageCode)
            self.queryGoogleNMTFull(text: parsed.text, from: sl, to: "vi", cacheKey: nil, romCacheKey: nil, attempt: 0) { [weak self] rawVi, _, googleCode in
                let finalCode = mapped?.translateCode ?? googleCode ?? parsed.languageCode
                let finalLang = mapped ?? googleCode.flatMap { SourceLanguage.fromCode($0) }
                let finalBadge = finalLang?.shortBadge ?? AutoLanguageDetector.dynamicBadge(forRawCode: finalCode)
                let polished = self?.polishNaturalVietnamese(rawVi) ?? rawVi
                DispatchQueue.main.async {
                    completion(AudioAutoRecognitionResult(
                        language: finalLang,
                        rawLanguageCode: finalCode,
                        badge: finalBadge,
                        transcript: parsed.text,
                        vietnamese: polished
                    ))
                }
            }
        }.resume()
    }

    func recognizeAndTranslateWithGeminiAudio(
        wavData: Data,
        poolLanguages: [SourceLanguage],
        apiKey: String,
        completion: @escaping ((language: SourceLanguage, transcript: String, vietnamese: String)?) -> Void
    ) {
        recognizeAndTranslateWithGeminiAudioDynamic(wavData: wavData, poolLanguages: poolLanguages, apiKey: apiKey) { res in
            guard let res = res, let lang = res.language else { return }
            completion((lang, res.transcript, res.vietnamese))
        }
    }

    /// Tier-2 Multimodal Audio Auto-ID: sends voiced PCM16 WAV to Gemini 2.0 Flash
    /// to identify any spoken language (core 8 + any extra ISO code), transcribe, and translate to Vietnamese.
    func recognizeAndTranslateWithGeminiAudioDynamic(
        wavData: Data,
        poolLanguages: [SourceLanguage],
        apiKey: String,
        completion: @escaping (AudioAutoRecognitionResult?) -> Void
    ) {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count > 15, wavData.count > 1000,
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=\(key)") else {
            return
        }

        let codes = poolLanguages.filter { !$0.isAuto }.map { $0.translateCode }.joined(separator: ", ")
        let prompt = """
        Listen to this short audio clip from any live app (video, call, podcast, or conversation).
        1. Identify the spoken ISO-639-1 language code (common: \(codes), or any other language like ru, id, it, pt, ar, hi; if silent/noise reply EMPTY).
        2. Transcribe accurately in the original script.
        3. Translate naturally into clear, idiomatic Vietnamese matching the speaker's tone.
        Return ONLY valid JSON: {"lang":"<code>","text":"<transcript>","vi":"<vietnamese>"}
        """

        let body: [String: Any] = [
            "contents": [[
                "parts": [
                    ["inline_data": ["mime_type": "audio/wav", "data": wavData.base64EncodedString()]],
                    ["text": prompt]
                ]
            ]],
            "generationConfig": ["temperature": 0.1]
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 4.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        session.dataTask(with: req) { [weak self] data, response, err in
            guard let data = data, err == nil,
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  let rawText = parts.first?["text"] as? String else {
                return
            }
            guard !rawText.uppercased().contains("EMPTY"),
                  let parsed = Self.parseGeminiAudioDynamicResult(rawText) else {
                return
            }
            let polishedVi = self?.polishNaturalVietnamese(parsed.vietnamese) ?? parsed.vietnamese
            let badge = parsed.language?.shortBadge ?? AutoLanguageDetector.dynamicBadge(forRawCode: parsed.rawCode)
            DispatchQueue.main.async {
                completion(AudioAutoRecognitionResult(
                    language: parsed.language,
                    rawLanguageCode: parsed.rawCode,
                    badge: badge,
                    transcript: parsed.transcript,
                    vietnamese: polishedVi
                ))
            }
        }.resume()
    }

    // MARK: - Conversational English Correction

    struct EnglishCorrectionResult: Equatable {
        let correctedEnglish: String
        let vietnameseMeaning: String
        let explanationVi: String
        let hasChanges: Bool
    }

    func correctConversationalEnglish(
        _ input: String,
        geminiApiKey: String? = nil,
        completion: @escaping (EnglishCorrectionResult?) -> Void
    ) {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            DispatchQueue.main.async { completion(nil) }
            return
        }

        let resolvedKey = (geminiApiKey ?? UserDefaults.standard.string(forKey: "gemini_api_key") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if !resolvedKey.isEmpty {
            correctEnglishWithGemini(clean, apiKey: resolvedKey) { [weak self] geminiResult in
                if let res = geminiResult {
                    DispatchQueue.main.async { completion(res) }
                } else {
                    self?.correctEnglishWithLanguageToolFallback(clean, completion: completion)
                }
            }
        } else {
            correctEnglishWithLanguageToolFallback(clean, completion: completion)
        }
    }

    static func parseGeminiEnglishCorrectionResponse(_ rawText: String, original: String) -> EnglishCorrectionResult? {
        var jsonStr = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = jsonStr.firstIndex(of: "{"), let end = jsonStr.lastIndex(of: "}") {
            jsonStr = String(jsonStr[start...end])
        }
        guard let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let corrected = (obj["corrected"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !corrected.isEmpty else {
            return nil
        }
        let meaning = (obj["meaning_vi"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let note = (obj["note_vi"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let changed = corrected.caseInsensitiveCompare(original.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame
        return EnglishCorrectionResult(
            correctedEnglish: corrected,
            vietnameseMeaning: meaning,
            explanationVi: note.isEmpty ? (changed ? "Đã chỉnh tự nhiên hơn cho giao tiếp." : "✓ Câu đã tự nhiên, đúng ngữ pháp.") : note,
            hasChanges: changed
        )
    }

    static func applyLanguageToolMatches(text: String, data: Data) -> (corrected: String, notes: [String])? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let matches = root["matches"] as? [[String: Any]] else {
            return nil
        }
        let nsText = text as NSString
        var edits: [(range: NSRange, replacement: String, note: String)] = []
        for match in matches {
            guard let offset = match["offset"] as? Int,
                  let length = match["length"] as? Int,
                  offset >= 0, length >= 0, offset + length <= nsText.length,
                  let replacements = match["replacements"] as? [[String: Any]],
                  let best = (replacements.first?["value"] as? String),
                  !best.isEmpty else {
                continue
            }
            let rawOrig = nsText.substring(with: NSRange(location: offset, length: length))
            let msg = (match["shortMessage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? (match["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? ""
            let note = rawOrig.isEmpty ? msg : "\"\(rawOrig)\" → \"\(best)\""
            edits.append((NSRange(location: offset, length: length), best, note))
        }
        guard !edits.isEmpty else { return (text, []) }
        let sorted = edits.sorted { $0.range.location > $1.range.location }
        let mutable = NSMutableString(string: text)
        var lastStart = nsText.length
        var notes: [String] = []
        for edit in sorted {
            guard edit.range.location + edit.range.length <= lastStart else { continue }
            mutable.replaceCharacters(in: edit.range, with: edit.replacement)
            lastStart = edit.range.location
            notes.insert(edit.note, at: 0)
        }
        return (String(mutable), notes)
    }

    private func correctEnglishWithGemini(_ input: String, apiKey: String, completion: @escaping (EnglishCorrectionResult?) -> Void) {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=\(apiKey)") else {
            completion(nil)
            return
        }
        let prompt = """
        Người dùng Việt Nam viết câu tiếng Anh sau để giao tiếp:
        "\(input)"
        Hãy sửa lại thành câu tiếng Anh tự nhiên, đúng ngữ pháp, đúng văn phong giao tiếp đời thường (giữ đúng ý gốc).
        Trả về DUY NHẤT JSON hợp lệ theo mẫu (không markdown):
        {"corrected":"<câu tiếng Anh đã sửa>","meaning_vi":"<nghĩa tiếng Việt ngắn gọn>","note_vi":"<1 câu tiếng Việt ngắn giải thích chỗ đã sửa hoặc ghi 'Câu đã chuẩn tự nhiên'>"}
        """
        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": ["temperature": 0.2]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 4.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        session.dataTask(with: req) { data, response, err in
            guard let data = data, err == nil,
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  let rawText = parts.first?["text"] as? String else {
                completion(nil)
                return
            }
            completion(Self.parseGeminiEnglishCorrectionResponse(rawText, original: input))
        }.resume()
    }

    private func correctEnglishWithLanguageToolFallback(_ input: String, completion: @escaping (EnglishCorrectionResult?) -> Void) {
        let spellFixed = Self.basicSpellFixEnglish(input)
        guard let url = URL(string: "https://api.languagetool.org/v2/check") else {
            finishFallbackCorrection(original: input, corrected: spellFixed, notes: [], completion: completion)
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 3.5
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "text", value: spellFixed),
            URLQueryItem(name: "language", value: "en-US")
        ]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        session.dataTask(with: req) { [weak self] data, response, err in
            var finalEn = spellFixed
            var notes: [String] = []
            if let data = data, err == nil,
               let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
               let applied = Self.applyLanguageToolMatches(text: spellFixed, data: data) {
                finalEn = applied.corrected
                notes = applied.notes
            }
            self?.finishFallbackCorrection(original: input, corrected: finalEn, notes: notes, completion: completion)
        }.resume()
    }

    private func finishFallbackCorrection(
        original: String,
        corrected: String,
        notes: [String],
        completion: @escaping (EnglishCorrectionResult?) -> Void
    ) {
        var normalized = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = normalized.first, first.isLowercase {
            normalized = String(first).uppercased() + normalized.dropFirst()
        }
        let changed = normalized.caseInsensitiveCompare(original.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame
        let explanation: String
        if !notes.isEmpty {
            explanation = "Đã sửa: " + notes.prefix(3).joined(separator: "; ")
        } else if changed {
            explanation = "Đã chuẩn hóa chính tả & viết hoa."
        } else {
            explanation = "✓ Câu đã đúng ngữ pháp. (Thêm Gemini API Key ở Cài đặt để sửa tự nhiên sâu hơn)"
        }

        queryGoogleNMTFull(text: normalized, from: "en", to: "vi", cacheKey: nil, romCacheKey: nil) { [weak self] vi, _, _ in
            let polishedVi = self?.polishNaturalVietnamese(vi) ?? vi
            DispatchQueue.main.async {
                completion(EnglishCorrectionResult(
                    correctedEnglish: normalized,
                    vietnameseMeaning: polishedVi,
                    explanationVi: explanation,
                    hasChanges: changed
                ))
            }
        }
    }

    private static func basicSpellFixEnglish(_ text: String) -> String {
        #if canImport(UIKit)
        let checker = UITextChecker()
        let nsText = text as NSString
        var result = NSMutableString(string: text)
        var offset = 0
        let range = NSRange(location: 0, length: nsText.length)
        var searchStart = 0
        while searchStart < range.length {
            let misspelled = checker.rangeOfMisspelledWord(
                in: text,
                range: NSRange(location: searchStart, length: range.length - searchStart),
                startingAt: searchStart,
                wrap: false,
                language: "en_US"
            )
            if misspelled.location == NSNotFound { break }
            if let guess = checker.guesses(forWordRange: misspelled, in: text, language: "en_US")?.first {
                let adjRange = NSRange(location: misspelled.location + offset, length: misspelled.length)
                result.replaceCharacters(in: adjRange, with: guess)
                offset += (guess as NSString).length - misspelled.length
            }
            searchStart = misspelled.location + misspelled.length
        }
        return String(result)
        #else
        return text
        #endif
    }
}
