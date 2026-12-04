import Foundation

/// Bilingual Google Neural NMT client with 0ms LRU memory cache & HelloTalk idiom resolver.
final class TranslationManager {
    static let shared = TranslationManager()

    private let cache = NSCache<NSString, NSString>()
    private var debounceWorkItem: DispatchWorkItem?
    private let session: URLSession
    private(set) var sourceLanguage: SourceLanguage = .english

    func setSourceLanguage(_ lang: SourceLanguage) {
        sourceLanguage = lang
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
        "not really": "cũng không hẳn vậy",
        "good for you": "chúc mừng bạn nhé / hay quá",
        "that's awesome": "tuyệt vời quá đi"
    ]

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 2.5
        cfg.timeoutIntervalForResource = 3.5
        self.session = URLSession(configuration: cfg)
        cache.countLimit = 500
    }

    func normalizeSpokenSource(_ text: String) -> String {
        guard sourceLanguage == .english else { return text }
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
            (#"\boutta\b"#, "out of")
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
        return s
    }

    func translatePartialDebounced(text: String, completion: @escaping (String) -> Void) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let words = clean.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        guard words.count >= 2 || clean.count >= 4 else { return }

        let sl = sourceLanguage.translateCode
        let cacheKey = "\(sl)2vi:\(clean)"
        if let fast = lookupFast(cacheKey, rawNormalized: clean) {
            completion(fast)
            return
        }

        let normalized = normalizeSpokenSource(clean)
        DispatchQueue.main.async { [weak self] in
            self?.debounceWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.queryGoogleNMTWithTranslit(text: normalized, from: sl, to: "vi", cacheKey: cacheKey, romCacheKey: nil, attempt: 0) { [weak self] rawVi, _ in
                    let polished = self?.polishNaturalVietnamese(rawVi) ?? rawVi
                    self?.cache.setObject(polished as NSString, forKey: cacheKey as NSString)
                    completion(polished)
                }
            }
            self?.debounceWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: item)
        }
    }

    func translateFinal(
        text: String,
        contextSentence: String? = nil,
        geminiApiKey: String? = nil,
        onPolish: ((String) -> Void)? = nil,
        completion: @escaping (String) -> Void
    ) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        DispatchQueue.main.async { [weak self] in
            self?.debounceWorkItem?.cancel()
            self?.debounceWorkItem = nil
        }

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
            if key.count > 15 && (wordCount >= 4 || clean.count >= 6) {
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
        let needsContextPronoun = words.count <= 10 && normalized.range(of: #"\b(it|that|this|they|he|she|there|one|so)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        if let ctx = contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ctx.isEmpty,
           (words.count <= 4 || needsContextPronoun) {
            let paired = "\(normalizeSpokenSource(ctx))\n\(normalized)"
            queryGoogleNMTWithTranslit(text: paired, from: sl, to: "vi", cacheKey: nil, romCacheKey: nil, attempt: 0) { [weak self] full, _ in
                let rawReply = full.components(separatedBy: "\n").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? full
                let reply = self?.polishNaturalVietnamese(rawReply) ?? rawReply
                self?.cache.setObject(reply as NSString, forKey: cacheKey as NSString)
                deliverTier1(reply)
            }
            return
        }

        queryGoogleNMTWithTranslit(text: normalized, from: sl, to: "vi", cacheKey: cacheKey, romCacheKey: nil, attempt: 0) { [weak self] rawVi, _ in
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

    func translateViToTargetWithPhonetic(vietnameseText: String, completion: @escaping (String, String) -> Void) {
        let clean = vietnameseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let lang = sourceLanguage
        let tl = lang.translateCode
        let key = "vi2\(tl):\(clean)"
        let romKey = "vi2\(tl)_rm:\(clean)"
        if let cached = cache.object(forKey: key as NSString) as String? {
            let cachedRm = cache.object(forKey: romKey as NSString) as String?
            let phonetic = PhoneticHelper.shared.formatPronunciation(targetText: cached, language: lang, remoteTransliteration: cachedRm)
            completion(cached, phonetic)
            return
        }
        queryGoogleNMTWithTranslit(text: clean, from: "vi", to: tl, cacheKey: key, romCacheKey: romKey, preferSourceTranslit: false) { translated, remoteRm in
            let phonetic = PhoneticHelper.shared.formatPronunciation(targetText: translated, language: lang, remoteTransliteration: remoteRm)
            completion(translated, phonetic)
        }
    }

    /// Looks up a tapped word: returns Vietnamese meaning + pronunciation guide (Vietnamese syllable guide for EN, Pinyin/Romaji/Rom for CJK).
    func translateWordWithPhonetic(word: String, completion: @escaping (_ vietnamese: String, _ phonetic: String) -> Void) {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let lang = sourceLanguage
        let sl = lang.translateCode
        let cacheKey = "\(sl)2vi_w:\(clean.lowercased())"
        let romCacheKey = "\(sl)2vi_wrm:\(clean.lowercased())"

        if let cachedVi = cache.object(forKey: cacheKey as NSString) as String? {
            let cachedRm = cache.object(forKey: romCacheKey as NSString) as String?
            let guide = PhoneticHelper.shared.formatPronunciation(targetText: clean, language: lang, remoteTransliteration: cachedRm)
            completion(cachedVi, guide)
            return
        }

        queryGoogleNMTWithTranslit(text: clean, from: sl, to: "vi", cacheKey: cacheKey, romCacheKey: romCacheKey, preferSourceTranslit: true) { rawVi, remoteRm in
            let guide = PhoneticHelper.shared.formatPronunciation(targetText: clean, language: lang, remoteTransliteration: remoteRm)
            completion(rawVi, guide)
        }
    }

    func translateViToEn(vietnameseText: String, completion: @escaping (String) -> Void) {
        translateViToTarget(vietnameseText: vietnameseText, completion: completion)
    }

    private func lookupFast(_ cacheKey: String, rawNormalized: String) -> String? {
        if sourceLanguage == .english {
            let norm = rawNormalized.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:"))
            if let idiom = conversationalIdioms[norm] { return idiom }
        }
        return cache.object(forKey: cacheKey as NSString) as String?
    }

    private func queryGoogleNMT(text: String, from sl: String, to tl: String, cacheKey: String?, completion: @escaping (String) -> Void) {
        queryGoogleNMTWithTranslit(text: text, from: sl, to: tl, cacheKey: cacheKey, romCacheKey: nil) { translated, _ in
            completion(translated)
        }
    }

    private func queryGoogleNMTWithTranslit(
        text: String,
        from sl: String,
        to tl: String,
        cacheKey: String?,
        romCacheKey: String?,
        preferSourceTranslit: Bool = false,
        attempt: Int = 0,
        completion: @escaping (String, String?) -> Void
    ) {
        var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        comps?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: sl),
            URLQueryItem(name: "tl", value: tl),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "dt", value: "rm"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = comps?.url else { return }

        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { [weak self] data, _, err in
            if let data = data, err == nil,
               let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
               let segments = root.first as? [[Any]] {
                let joined = segments.compactMap { $0.first as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty {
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
                    if let ck = cacheKey {
                        self?.cache.setObject(joined as NSString, forKey: ck as NSString)
                    }
                    if let rck = romCacheKey, !remoteRm.isEmpty {
                        self?.cache.setObject(remoteRm as NSString, forKey: rck as NSString)
                    }
                    DispatchQueue.main.async {
                        completion(joined, remoteRm.isEmpty ? nil : remoteRm)
                    }
                    return
                }
            }

            if attempt == 0 {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    self?.queryGoogleNMTWithTranslit(text: text, from: sl, to: tl, cacheKey: cacheKey, romCacheKey: romCacheKey, preferSourceTranslit: preferSourceTranslit, attempt: 1, completion: completion)
                }
            } else {
                self?.queryMyMemoryFallback(text: text, from: sl, to: tl, cacheKey: cacheKey, completion: completion)
            }
        }.resume()
    }

    private func queryMyMemoryFallback(text: String, from sl: String, to tl: String, cacheKey: String?, completion: @escaping (String, String?) -> Void) {
        var comps = URLComponents(string: "https://api.mymemory.translated.net/get")
        comps?.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "\(sl)|\(tl)")
        ]
        guard let url = comps?.url else { return }
        session.dataTask(with: url) { [weak self] data, _, err in
            guard let data = data, err == nil,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let resp = root["responseData"] as? [String: Any],
                  let translated = resp["translatedText"] as? String else { return }
            let cleanOut = translated.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanOut.isEmpty else { return }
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
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=\(apiKey)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 3.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let ctxBlock = (contextSentence?.isEmpty == false) ? "Câu trước đó: \"\(contextSentence!)\"\n" : ""
        let prompt = """
        Dịch câu hội thoại HelloTalk sau sang tiếng Việt tự nhiên (xưng hô mình - bạn, ngắn gọn đúng ngữ cảnh nói).
        \(ctxBlock)Câu gốc (\(sourceLanguage.displayNameVi)): "\(sourceText)"
        Bản nháp NMT: "\(draftVietnamese)"
        Chỉ trả về DUY NHẤT 1 câu tiếng Việt hoàn chỉnh, không giải thích, không ngoặc kép.
        """
        let body: [String: Any] = ["contents": [["parts": [["text": prompt]]]]]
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
}
