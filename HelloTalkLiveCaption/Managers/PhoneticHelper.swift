import Foundation

/// Generates instant, Vietnamese-friendly pronunciation guides for translated replies
/// (English -> easy Vietnamese syllable guide; CJK -> Google NMT romanization/Pinyin/Romaji fallback).
final class PhoneticHelper {
    static let shared = PhoneticHelper()

    private let commonEnglishWords: [String: String] = [
        "i": "ai", "you": "diu", "we": "uy", "they": "đây", "he": "hi", "she": "si", "it": "ít",
        "am": "em", "is": "i-dờ", "are": "a", "was": "uơ-dờ", "were": "uơ", "be": "bi",
        "have": "hép", "has": "hét", "had": "hét", "do": "đu", "does": "đơ-dờ", "did": "đít",
        "can": "khen", "could": "cút", "will": "uyn", "would": "út", "should": "sút", "may": "mây",
        "hello": "hơ-lâu", "hi": "hai", "hey": "hây", "yes": "dét", "no": "nâu", "okay": "âu-kê", "ok": "âu-kê",
        "please": "pờ-li-dờ", "thank": "thăngk", "thanks": "thăngk-xờ", "sorry": "xo-ri", "excuse": "ích-xờ-kiu",
        "me": "mi", "my": "mai", "your": "do", "our": "ao-ơ", "this": "đít", "that": "đát", "these": "đi-dờ", "those": "đâu-dờ",
        "the": "đơ", "a": "ơ", "an": "ân", "and": "en", "or": "o", "but": "bất", "so": "xâu", "if": "íp",
        "in": "in", "on": "on", "at": "ét", "to": "tu", "for": "pho", "from": "phờ-rom", "with": "uých", "without": "uých-ao",
        "into": "in-tu", "about": "ơ-bao", "of": "ợp", "by": "bai", "as": "ét", "like": "lai-kờ",
        "what": "oát", "where": "oe", "when": "oen", "why": "oai", "who": "hu", "how": "hao", "which": "uých",
        "good": "gút", "great": "gờ-rết", "nice": "nai-xờ", "fine": "phai", "well": "oeo", "bad": "bét",
        "morning": "mo-ning", "afternoon": "áp-tơ-nun", "evening": "i-vờ-ning", "night": "nai", "today": "tu-đây",
        "tomorrow": "tu-mo-râu", "yesterday": "dét-tơ-đây", "now": "nao", "here": "hia", "there": "đe",
        "speak": "xờ-píc", "talk": "thóc", "say": "xây", "tell": "teo", "hear": "hia", "listen": "lít-xần",
        "understand": "ăn-đơ-xờ-ten", "know": "nâu", "think": "thing-kờ", "want": "oăn", "need": "nít", "love": "lớp",
        "learn": "lơn", "learning": "lơ-ning", "study": "xờ-ta-đi", "practice": "pờ-rác-tịt", "english": "ing-lịt",
        "vietnamese": "việt-na-mi", "vietnam": "việt-nam", "china": "chai-nơ", "japan": "giơ-pen", "korea": "kơ-ri-ơ",
        "friend": "phờ-ren", "friends": "phờ-ren-dờ", "people": "pi-pồ", "everyone": "ép-ri-oăn",
        "name": "nêm", "work": "uớc", "job": "gióp", "home": "hôm", "time": "tham", "day": "đây",
        "one": "oăn", "two": "tu", "three": "thơ-ri", "four": "pho", "five": "phai", "more": "mo", "less": "lét",
        "send": "xen", "give": "gíp", "take": "tếch", "make": "mếch", "go": "gâu", "come": "căm", "see": "xi", "look": "lúc",
        "wait": "uết", "repeat": "ri-pít", "again": "ơ-ghen", "slowly": "xờ-lâu-li", "clearly": "cờ-lia-li",
        "divide": "đi-vai", "collection": "cờ-léc-shần", "smaller": "xờ-mo-lơ", "small": "xờ-mo", "pieces": "pi-xịt",
        "loud": "lao", "clear": "cờ-lia", "voice": "voi-xờ", "room": "rum", "helloTalk": "hơ-lâu-thóc",
        "mean": "min", "meaning": "mi-ning", "word": "uớt", "sentence": "xen-tần-xờ", "question": "quét-chần",
        "really": "ri-ơ-li", "very": "ve-ri", "much": "mắt-chờ", "many": "me-ni", "some": "xăm", "any": "e-ni",
        "pronunciation": "pờ-rơ-năn-xi-ây-shần", "vocabulary": "vâu-khe-biu-le-ri", "translate": "tơ-ren-xờ-lết",
        "translation": "tơ-ren-xờ-lây-shần", "conversation": "con-vơ-xây-shần", "interesting": "in-tơ-rết-ting",
        "actually": "ác-chu-ơ-li", "definitely": "đe-phơ-nịt-li", "different": "đíp-phơ-rần",
        "together": "tu-ghe-đơ", "remember": "ri-mem-bơ", "favorite": "phây-vơ-rịt", "country": "căn-tơ-ri",
        "weather": "ue-đơ", "something": "xăm-thing", "anything": "e-ni-thing", "everything": "ép-ri-thing",
        "wonderful": "uăn-đơ-phun", "important": "im-po-tần", "comfortable": "căm-phơ-tơ-bồ",
        "beautiful": "biu-ti-phun", "especially": "ịt-xờ-pe-shờ-li", "usually": "diu-du-ơ-li",
        "probably": "pờ-ro-bơ-bờ-li", "experience": "ích-xờ-pia-ri-ần", "example": "ích-xam-pồ",
        "because": "bi-co-dờ", "friendliness": "phờ-ren-li-nịt", "schedule": "xờ-ke-diu",
        "culture": "căn-chơ", "native": "nây-tịp", "fluent": "phờ-lu-ần", "accent": "ác-xần"
    ]

    func formatPronunciation(targetText: String, language: SourceLanguage, remoteTransliteration: String?) -> String {
        let remote = remoteTransliteration?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch language {
        case .english:
            return pronounceEnglishSentence(targetText)
        case .auto:
            if let detected = AutoLanguageDetector.detectScriptSignal(in: targetText)?.language, detected != .english {
                return remote.isEmpty ? targetText : remote
            }
            return remote.isEmpty ? pronounceEnglishSentence(targetText) : remote
        case .chinese, .japanese, .korean, .thai:
            return remote.isEmpty ? targetText : remote
        case .french, .german, .spanish:
            return remote.isEmpty ? targetText : remote
        }
    }

    func pronounceEnglishSentence(_ sentence: String) -> String {
        let tokens = sentence.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return "" }
        let mapped = tokens.map { token -> String in
            let clean = token.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters)
            guard !clean.isEmpty else { return "" }
            if let hit = commonEnglishWords[clean] {
                return hit
            }
            return approximateEnglishWord(clean)
        }.filter { !$0.isEmpty }
        return mapped.joined(separator: " ")
    }

    private func approximateEnglishWord(_ word: String) -> String {
        var s = word.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
        guard !s.isEmpty else { return word }

        // Handle common multi-syllable suffixes cleanly with hyphens so unknown words read naturally
        let suffixRules: [(String, String)] = [
            ("ation", "-ây-shần"), ("ition", "-i-shần"), ("tion", "-shần"), ("sion", "-giần"),
            ("cious", "-shớt"), ("tious", "-shớt"), ("ment", "-mần"), ("ness", "-nịt"),
            ("able", "-ơ-bồ"), ("ible", "-ơ-bồ"), ("ally", "-ơ-li"), ("ful", "-phun"),
            ("less", "-lịt"), ("ing", "-ing"), ("ly", "-li")
        ]
        var tail = ""
        for (suf, pho) in suffixRules where s.count > suf.count + 2 && s.hasSuffix(suf) {
            s = String(s.dropLast(suf.count))
            tail = pho
            break
        }

        if s.count > 3 && s.hasSuffix("e") && !s.hasSuffix("ee") && !s.hasSuffix("le") {
            s = String(s.dropLast())
        }

        let replacements: [(String, String)] = [
            ("ough", "âu"), ("igh", "ai"), ("qu", "qu"), ("ph", "ph"),
            ("sh", "s"), ("ch", "ch"), ("th", "th"), ("wh", "u"), ("kn", "n"), ("wr", "r"),
            ("ee", "i"), ("ea", "i"), ("oo", "u"), ("ou", "ao"), ("ow", "âu"),
            ("ai", "ây"), ("ay", "ây"), ("oa", "âu"), ("oi", "oi"), ("oy", "oi"),
            ("au", "o"), ("aw", "o"), ("ar", "a"), ("or", "o"), ("er", "ơ"), ("ir", "ơ"), ("ur", "ơ"),
            ("ck", "c"), ("ng", "ng"), ("c", "k"), ("j", "gi"), ("w", "u"), ("y", "i"),
            ("a", "a"), ("e", "e"), ("i", "i"), ("o", "o"), ("u", "u")
        ]
        for (src, dst) in replacements {
            s = s.replacingOccurrences(of: src, with: dst)
        }
        return (s + tail).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
