import Foundation

/// Bilingual Google Neural NMT client with 0ms LRU memory cache & HelloTalk idiom resolver.
final class TranslationManager {
    static let shared = TranslationManager()

    private let cache = NSCache<NSString, NSString>()
    private var debounceTimer: Timer?
    private let session: URLSession
    private(set) var sourceLanguage: SourceLanguage = .english

    func setSourceLanguage(_ lang: SourceLanguage) {
        sourceLanguage = lang
    }

    private let conversationalIdioms: [String: String] = [
        "what's up": "chào bạn nhé",
        "whats up": "chào bạn nhé",
        "how's it going": "dạo này sao rồi",
        "how are you": "bạn khỏe không",
        "how are you doing": "bạn dạo này thế nào",
        "i'm down": "mình đồng ý / tham gia nhé",
        "never mind": "đừng bận tâm / không sao đâu",
        "no worries": "không có chi / đừng lo nhé",
        "my bad": "lỗi của mình",
        "gotcha": "hiểu rồi nhé",
        "by the way": "nhân tiện thì",
        "take your time": "cứ từ từ, không phải vội",
        "sounds good": "nghe hay đấy",
        "sounds great": "tuyệt vời đấy",
        "can you hear me": "bạn nghe rõ mình nói không",
        "nice to meet you": "rất vui được làm quen",
        "see you later": "hẹn gặp lại sau nhé",
        "to be honest": "thành thật mà nói",
        "make sense": "rất hợp lý đấy",
        "i got it": "mình hiểu rồi",
        "what do you think": "bạn thấy thế nào",
        "let me know": "cho mình biết nhé",
        "hold on": "chờ một chút",
        "no problem": "không có vấn đề gì",
        "you bet": "chắc chắn rồi",
        "keep in touch": "giữ liên lạc nhé",
        "long time no see": "lâu rồi không gặp bạn"
    ]

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 2.5
        cfg.timeoutIntervalForResource = 3.0
        self.session = URLSession(configuration: cfg)
        cache.countLimit = 500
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

        DispatchQueue.main.async { [weak self] in
            self?.debounceTimer?.invalidate()
            self?.debounceTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: false) { _ in
                self?.queryGoogleNMT(text: clean, from: sl, to: "vi", cacheKey: cacheKey, completion: completion)
            }
        }
    }

    func translateFinal(text: String, contextSentence: String? = nil, completion: @escaping (String) -> Void) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        DispatchQueue.main.async { [weak self] in
            self?.debounceTimer?.invalidate()
            self?.debounceTimer = nil
        }

        let sl = sourceLanguage.translateCode
        let cacheKey = "\(sl)2vi:\(clean)"
        if let fast = lookupFast(cacheKey, rawNormalized: clean) {
            completion(fast)
            return
        }

        let words = clean.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        if let ctx = contextSentence?.trimmingCharacters(in: .whitespacesAndNewlines), !ctx.isEmpty, words.count <= 4 {
            let paired = "\(ctx)\n\(clean)"
            queryGoogleNMT(text: paired, from: sl, to: "vi", cacheKey: nil) { [weak self] full in
                let reply = full.components(separatedBy: "\n").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? full
                self?.cache.setObject(reply as NSString, forKey: cacheKey as NSString)
                completion(reply)
            }
            return
        }

        queryGoogleNMT(text: clean, from: sl, to: "vi", cacheKey: cacheKey, completion: completion)
    }

    func translateViToTarget(vietnameseText: String, completion: @escaping (String) -> Void) {
        let clean = vietnameseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let tl = sourceLanguage.translateCode
        let key = "vi2\(tl):\(clean)"
        if let cached = cache.object(forKey: key as NSString) as String? {
            completion(cached)
            return
        }
        queryGoogleNMT(text: clean, from: "vi", to: tl, cacheKey: key, completion: completion)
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
        var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        comps?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: sl),
            URLQueryItem(name: "tl", value: tl),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = comps?.url else { return }

        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { [weak self] data, _, err in
            guard let data = data, err == nil,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  let segments = root.first as? [[Any]] else { return }
            let joined = segments.compactMap { $0.first as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !joined.isEmpty else { return }
            if let ck = cacheKey {
                self?.cache.setObject(joined as NSString, forKey: ck as NSString)
            }
            DispatchQueue.main.async { completion(joined) }
        }.resume()
    }
}
