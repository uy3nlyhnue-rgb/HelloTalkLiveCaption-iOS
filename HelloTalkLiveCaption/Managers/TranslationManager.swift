import Foundation

final class TranslationManager {
    static let shared = TranslationManager()
    
    private let cache = NSCache<NSString, NSString>()
    private var debounceTimer: Timer?
    private let session: URLSession
    
    // Slang and common conversational expressions in HelloTalk Voice Rooms
    private let commonIdioms: [String: String] = [
        "what's up": "chào bạn nhé",
        "whats up": "chào bạn nhé",
        "sup": "chào bạn nhé",
        "how's it going": "dạo này sao rồi",
        "how is it going": "dạo này sao rồi",
        "how are you": "bạn khỏe không",
        "how are you doing": "bạn dạo này thế nào",
        "how are you guys doing": "mọi người dạo này thế nào",
        "i'm down": "mình đồng ý / mình tham gia nhé",
        "im down": "mình đồng ý nhé",
        "never mind": "đừng bận tâm / không sao đâu",
        "no worries": "không có chi / đừng lo nhé",
        "my bad": "lỗi của mình",
        "gotcha": "hiểu rồi nhé",
        "by the way": "nhân tiện thì",
        "take your time": "cứ từ từ, không phải vội",
        "sounds good": "nghe hay đấy",
        "sounds great": "tuyệt vời đấy",
        "can you hear me": "bạn nghe rõ mình nói không",
        "can you hear me guys": "mọi người nghe rõ mình nói không",
        "nice to meet you": "rất vui được làm quen với bạn",
        "see you later": "hẹn gặp lại sau nhé",
        "see ya": "hẹn gặp lại nhé",
        "to be honest": "thành thật mà nói",
        "tbh": "thành thật mà nói",
        "as far as i know": "theo như mình biết",
        "you know what i mean": "bạn hiểu ý mình chứ",
        "make sense": "rất hợp lý đấy",
        "i got it": "mình hiểu rồi",
        "don't worry": "đừng lo lắng nhé",
        "dont worry": "đừng lo nhé",
        "what do you think": "bạn thấy thế nào",
        "let me know": "cho mình biết nhé",
        "check it out": "xem thử đi",
        "hold on": "chờ một chút",
        "hang on": "chờ một chút",
        "no problem": "không có vấn đề gì",
        "are you sure": "bạn có chắc không",
        "you bet": "chắc chắn rồi",
        "break a leg": "chúc bạn may mắn nhé",
        "keep in touch": "giữ liên lạc nhé",
        "long time no see": "lâu rồi không gặp bạn",
        "cheers": "cảm ơn bạn / chúc mừng",
        "me too": "mình cũng vậy",
        "same here": "mình cũng thế",
        "why not": "sao lại không chứ"
    ]
    
    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 2.5
        config.timeoutIntervalForResource = 3.0
        config.requestCachePolicy = .returnCacheDataElseLoad
        self.session = URLSession(configuration: config)
        cache.countLimit = 500
    }
    
    func translatePartialDebounced(text: String, completion: @escaping (String) -> Void) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        
        let words = clean.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        guard words.count >= 2 else { return }
        
        if let instant = lookupInstant(clean) {
            completion(instant)
            return
        }
        
        DispatchQueue.main.async { [weak self] in
            self?.debounceTimer?.invalidate()
            self?.debounceTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: false) { _ in
                self?.executeTranslation(text: clean, completion: completion)
            }
        }
    }
    
    func translateFinal(text: String, completion: @escaping (String) -> Void) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        
        DispatchQueue.main.async { [weak self] in
            self?.debounceTimer?.invalidate()
            self?.debounceTimer = nil
        }
        
        if let instant = lookupInstant(clean) {
            completion(instant)
            return
        }
        
        executeTranslation(text: clean, completion: completion)
    }
    
    private func lookupInstant(_ text: String) -> String? {
        let normalized = text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:"))
        if let idiom = commonIdioms[normalized] {
            return idiom
        }
        return cache.object(forKey: text as NSString) as String?
    }
    
    private func executeTranslation(text: String, completion: @escaping (String) -> Void) {
        guard let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://translate.googleapis.com/translate_a/single?client=gtx&sl=en&tl=vi&dt=t&q=\(encoded)") else {
            return
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        
        session.dataTask(with: request) { [weak self] data, response, error in
            guard let data = data, error == nil else { return }
            
            do {
                if let json = try JSONSerialization.jsonObject(with: data, options: []) as? [Any],
                   let sentences = json.first as? [[Any]] {
                    var fullText = ""
                    for sentence in sentences {
                        if let viPart = sentence.first as? String {
                            fullText += viPart
                        }
                    }
                    let result = fullText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !result.isEmpty {
                        self?.cache.setObject(result as NSString, forKey: text as NSString)
                        DispatchQueue.main.async {
                            completion(result)
                        }
                    }
                }
            } catch {
                // Ignore parse errors
            }
        }.resume()
    }
}
