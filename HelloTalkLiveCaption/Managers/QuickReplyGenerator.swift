import Foundation

struct QuickReply: Equatable {
    let english: String
    let phonetic: String
    let vietnamese: String
}

/// Hybrid Quick Reply Prompt Generator for HelloTalk Voice Rooms on iPhone:
/// 1. Instant offline intent matcher (<1ms, 18+ scenarios, easy phonetic guide + Vietnamese).
/// 2. Optional Gemini Flash API upgrade if user configures a free API key.
final class QuickReplyGenerator {
    static let shared = QuickReplyGenerator()
    private var activeTask: URLSessionDataTask?

    private init() {}

    func generateReplies(
        for englishSentence: String,
        recentContext: [String] = [],
        geminiApiKey: String?,
        onInstant: @escaping ([QuickReply]) -> Void,
        onAiUpgrade: @escaping ([QuickReply]) -> Void
    ) {
        let clean = englishSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        let trimmedCtx = recentContext.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.suffix(3)
        onInstant(matchOfflineReplies(clean, recentContext: Array(trimmedCtx)))

        let key = (geminiApiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if key.count > 15, (clean.components(separatedBy: .whitespaces).count >= 2 || clean.count >= 4) {
            fetchGeminiReplies(sentence: clean, recentContext: Array(trimmedCtx), apiKey: key, completion: onAiUpgrade)
        }
    }

    func matchOfflineReplies(_ sentence: String, recentContext: [String] = []) -> [QuickReply] {
        let s = sentence.lowercased()
        let combined = (recentContext.suffix(2) + [sentence]).joined(separator: " ").lowercased()

        if containsAny(s, ["can you hear", "hear me", "my mic", "sound good", "is my audio"]) {
            return [
                QuickReply(english: "Yes, loud and clear!", phonetic: "Yét-s, lao èn clia", vietnamese: "Có, nghe rất to và rõ!"),
                QuickReply(english: "Yeah, I can hear you well.", phonetic: "Dè, ai ken hia du queo", vietnamese: "Ừ, mình nghe bạn rõ lắm."),
                QuickReply(english: "It's a bit quiet, can you speak up?", phonetic: "Ít-s ơ bít quai-ợt", vietnamese: "Hơi nhỏ xíu, bạn nói to hơn nhé?")
            ]
        }
        if containsAny(s, ["how are you", "how's it going", "how have you been", "what's up", "how are you doing"]) {
            return [
                QuickReply(english: "I'm doing great, thanks! And you?", phonetic: "Am đu-inh grết, thanh-s!", vietnamese: "Mình rất ổn, cảm ơn! Còn bạn?"),
                QuickReply(english: "Pretty good! Just chilling today.", phonetic: "Prít-ti gút! Chớt chiêu-linh", vietnamese: "Khá ổn! Hôm nay thư giãn thôi."),
                QuickReply(english: "Not bad, a bit busy lately.", phonetic: "Nót bét, ơ bít bí-di", vietnamese: "Cũng ổn, dạo này hơi bận chút.")
            ]
        }
        if containsAny(s, ["hello", "hi everyone", "hey guys", "good morning", "good evening", "welcome"]) {
            return [
                QuickReply(english: "Hey everyone! Nice to be here.", phonetic: "Hây é-vri-oan! Nai-s tu bi hia", vietnamese: "Chào mọi người! Rất vui được ở đây."),
                QuickReply(english: "Hi! Thanks for hosting this room.", phonetic: "Hai! Thanh-s pho hốt-stinh", vietnamese: "Chào bạn! Cảm ơn đã mở phòng nhé."),
                QuickReply(english: "Hello! How's your day going?", phonetic: "Hê-lô! Hao-z do đây gâu-inh?", vietnamese: "Xin chào! Hôm nay bạn thế nào?")
            ]
        }
        if containsAny(s, ["where are you from", "which country", "live in", "your country", "hometown", "vietnam"]) {
            return [
                QuickReply(english: "I'm from Vietnam! Have you been there?", phonetic: "Am phrom Việt Nam!", vietnamese: "Mình ở Việt Nam! Bạn từng đến chưa?"),
                QuickReply(english: "I live in Vietnam. Where are you based?", phonetic: "Ai líp in Việt Nam", vietnamese: "Mình sống ở Việt Nam. Bạn ở đâu?"),
                QuickReply(english: "I'm Vietnamese, nice to meet you!", phonetic: "Am Việt-nơ-mi-z, nai-s tu mít du", vietnamese: "Mình là người Việt, rất vui được gặp!")
            ]
        }
        if containsAny(s, ["what do you do", "your job", "work as", "do you work", "student", "study", "major"]) {
            return [
                QuickReply(english: "I work in an office. What about you?", phonetic: "Ai quớc in ân ó-phít", vietnamese: "Mình làm văn phòng. Còn bạn?"),
                QuickReply(english: "I'm working and practicing English.", phonetic: "Am quớc-kinh èn Inh-lít", vietnamese: "Mình đang đi làm và luyện tiếng Anh."),
                QuickReply(english: "That sounds like a cool job!", phonetic: "Đát sao-z lai-k ơ cul gióp", vietnamese: "Nghe công việc thú vị thật đấy!")
            ]
        }
        if containsAny(s, ["hobby", "hobbies", "free time", "music", "movie", "movies", "travel", "food", "sport"]) {
            return [
                QuickReply(english: "I really enjoy music and traveling!", phonetic: "Ai ria-li in-gioi miu-dích", vietnamese: "Mình rất thích âm nhạc và du lịch!"),
                QuickReply(english: "In my free time, I love watching movies.", phonetic: "In mai phri tham, ai lấp mu-vi-z", vietnamese: "Lúc rảnh mình thích xem phim lắm."),
                QuickReply(english: "Oh nice! What's your favorite one?", phonetic: "Ô nai-s! Quát-s do phây-vơ-rịt?", vietnamese: "Hay quá! Bạn thích cái nào nhất?")
            ]
        }
        if containsAny(s, ["what do you think", "your opinion", "do you agree", "do you think", "thoughts"]) {
            return [
                QuickReply(english: "I totally agree with you!", phonetic: "Ai tâu-tơ-li ơ-gri quít du", vietnamese: "Mình hoàn toàn đồng ý với bạn!"),
                QuickReply(english: "That makes a lot of sense.", phonetic: "Đát mếch-s ơ lót ọp sen-s", vietnamese: "Nghe rất hợp lý đấy."),
                QuickReply(english: "Honestly, I see it differently.", phonetic: "Ó-nít-stli, ai si ít đíp-phrơnt-li", vietnamese: "Thật lòng thì mình nhìn hơi khác chút.")
            ]
        }
        if containsAny(s, ["english", "practice", "speaking", "accent", "fluent", "improve", "hellotalk"]) {
            return [
                QuickReply(english: "I'm trying to improve my speaking.", phonetic: "Am trai-inh tu im-prup spi-kinh", vietnamese: "Mình đang cố luyện kỹ năng nói."),
                QuickReply(english: "Your English sounds super natural!", phonetic: "Do Inh-lít sao-z su-pơ na-trơ-rồ", vietnamese: "Tiếng Anh của bạn tự nhiên quá!"),
                QuickReply(english: "Please feel free to correct me!", phonetic: "Pli-z phiu phri tu cơ-rếch mi", vietnamese: "Cứ thoải mái sửa lỗi giúp mình nhé!")
            ]
        }
        if containsAny(s, ["thank", "appreciate"]) {
            return [
                QuickReply(english: "You're very welcome!", phonetic: "Do ve-ri queo-căm", vietnamese: "Không có chi đâu!"),
                QuickReply(english: "No worries, happy to help!", phonetic: "Nâu quơ-ri-z, háp-pi tu heo-p", vietnamese: "Không sao đâu, rất vui được giúp!")
            ]
        }
        if containsAny(s, ["sorry", "my bad", "excuse me", "apologize"]) {
            return [
                QuickReply(english: "No worries at all!", phonetic: "Nâu quơ-ri-z át ô", vietnamese: "Không sao đâu, đừng ngại!"),
                QuickReply(english: "It's totally fine, take your time.", phonetic: "Ít-s tâu-tơ-li phai, tếch do tham", vietnamese: "Ổn mà, cứ từ từ nhé.")
            ]
        }
        if containsAny(s, ["bye", "see you", "gotta go", "have to go", "good night", "take care"]) {
            return [
                QuickReply(english: "Bye! Great talking to you!", phonetic: "Bai! Grết tó-kinh tu du", vietnamese: "Tạm biệt! Nói chuyện vui lắm!"),
                QuickReply(english: "Take care! Catch you later.", phonetic: "Tếch ke! Két du lây-tơ", vietnamese: "Giữ gìn sức khỏe! Hẹn gặp lại nhé.")
            ]
        }
        if s.hasSuffix("?") {
            return [
                QuickReply(english: "That's a great question! Let me think...", phonetic: "Đát-s ơ grết quét-trần!", vietnamese: "Câu hỏi hay đấy! Để mình nghĩ chút..."),
                QuickReply(english: "Yes, definitely! What about you?", phonetic: "Yét-s, đe-phơ-nịt-li!", vietnamese: "Có chứ, chắc chắn rồi! Còn bạn?"),
                QuickReply(english: "Could you repeat that a bit slower?", phonetic: "Cút du rì-pít slâu-ơ?", vietnamese: "Bạn nói lại chậm hơn chút được không?")
            ]
        }

        if containsAny(combined, ["food", "eat", "dinner", "lunch", "coffee", "restaurant", "delicious", "hungry", "cook"]) {
            return [
                QuickReply(english: "That sounds delicious! I'd love to try it.", phonetic: "Đát sao-z đi-li-shớt! Ai-đờ lớp tu trai ít", vietnamese: "Nghe ngon quá! Mình rất muốn thử."),
                QuickReply(english: "Vietnamese pho and banh mi are my favorites!", phonetic: "Việt-na-mi phở èn bánh mì a mai phây-vơ-rịt", vietnamese: "Phở và bánh mì Việt Nam là món mình thích nhất!"),
                QuickReply(english: "What kind of food do you like best?", phonetic: "Oát kai-đờ ợp phút đu du lai-kờ bét?", vietnamese: "Bạn thích ăn món gì nhất?")
            ]
        }
        if containsAny(combined, ["weekend", "plan", "tomorrow", "tonight", "trip", "vacation", "visit", "weather"]) {
            return [
                QuickReply(english: "Sounds like a fun plan! Enjoy your time.", phonetic: "Sao-z lai-k ơ phăn pờ-len! In-gioi do tham", vietnamese: "Nghe kế hoạch vui đấy! Chúc bạn chơi vui nhé."),
                QuickReply(english: "I'm just relaxing at home this weekend.", phonetic: "Am chớt ri-lác-xing ét hôm đít uých-ken", vietnamese: "Cuối tuần này mình chỉ nghỉ ngơi ở nhà thôi."),
                QuickReply(english: "Hope the weather stays nice for you!", phonetic: "Hốp đơ ue-đơ xờ-tây nai-xờ pho du!", vietnamese: "Hy vọng thời tiết sẽ đẹp cho bạn nhé!")
            ]
        }
        return [
            QuickReply(english: "Oh really? That sounds interesting!", phonetic: "Ô ria-li? Sao-z in-trơ-stinh", vietnamese: "Thật á? Nghe thú vị quá đi!"),
            QuickReply(english: "Yeah, I totally get what you mean.", phonetic: "Dè, ai tâu-tơ-li gét quát du min", vietnamese: "Ừ, mình hoàn toàn hiểu ý bạn."),
            QuickReply(english: "Tell me more about that!", phonetic: "Teo mi mo ơ-bao đát", vietnamese: "Kể thêm cho mình nghe đi!")
        ]
    }

    private func containsAny(_ text: String, _ keywords: [String]) -> Bool {
        return keywords.contains(where: { text.contains($0) })
    }

    private func fetchGeminiReplies(sentence: String, recentContext: [String] = [], apiKey: String, completion: @escaping ([QuickReply]) -> Void) {
        activeTask?.cancel()
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=\(apiKey)") else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 3.5
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let ctxBlock = recentContext.isEmpty ? "" : "Recent conversation context:\n" + recentContext.map { "- \($0)" }.joined(separator: "\n") + "\n"
        let prompt = """
        You are a live conversation assistant for a Vietnamese learner (works across voice rooms, calls, and chat apps).
        \(ctxBlock)Latest sentence heard: "\(sentence)".
        Return ONLY a JSON array of 3 short, natural replies directly answering the conversation (under 10 words each):
        [{"en":"...","ph":"easy Vietnamese phonetic","vi":"short Vietnamese meaning"}]
        """

        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt]]]]
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        activeTask = URLSession.shared.dataTask(with: request) { data, response, _ in
            guard let data = data,
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = root["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  var raw = parts.first?["text"] as? String else { return }

            raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard let jsonData = raw.data(using: .utf8),
                  let arr = try? JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] else { return }

            let replies = arr.prefix(3).compactMap { obj -> QuickReply? in
                let en = (obj["en"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let ph = (obj["ph"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let vi = (obj["vi"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return en.isEmpty ? nil : QuickReply(english: en, phonetic: ph, vietnamese: vi)
            }
            if !replies.isEmpty {
                DispatchQueue.main.async {
                    completion(replies)
                }
            }
        }
        activeTask?.resume()
    }
}
