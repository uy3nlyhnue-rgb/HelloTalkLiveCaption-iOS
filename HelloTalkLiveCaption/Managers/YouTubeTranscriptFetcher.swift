import Foundation

struct SubtitleCue: Equatable {
    let startSec: Double
    let endSec: Double
    let english: String
    var vietnamese: String = ""
}

/// Fetches synchronized English captions from any YouTube video so users can watch YouTube
/// inside the app on Soundcore R50i NC Bluetooth earbuds with 100% accurate, zero-mic bilingual subtitles.
final class YouTubeTranscriptFetcher {
    static let shared = YouTubeTranscriptFetcher()
    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8.0
        self.session = URLSession(configuration: cfg)
    }

    /// Extracts 11-character YouTube Video ID from watch, youtu.be, shorts, live, or embed URLs.
    func extractVideoId(from rawInput: String) -> String? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Direct 11-char ID
        if trimmed.range(of: #"^[a-zA-Z0-9_-]{11}$"#, options: .regularExpression) != nil {
            return trimmed
        }

        guard let url = URL(string: trimmed) else { return nil }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = comps.queryItems?.first(where: { $0.name == "v" })?.value,
           v.count >= 11 {
            return String(v.prefix(11))
        }

        let pathParts = url.pathComponents.filter { $0 != "/" }
        if url.host?.contains("youtu.be") == true, let first = pathParts.first, first.count >= 11 {
            return String(first.prefix(11))
        }

        for marker in ["shorts", "live", "embed"] {
            if let idx = pathParts.firstIndex(of: marker), idx + 1 < pathParts.count {
                let candidate = pathParts[idx + 1]
                if candidate.count >= 11 {
                    return String(candidate.prefix(11))
                }
            }
        }
        return nil
    }

    func fetchTranscript(videoId: String, completion: @escaping (Result<(title: String, cues: [SubtitleCue]), Error>) -> Void) {
        guard let watchUrl = URL(string: "https://www.youtube.com/watch?v=\(videoId)&hl=en") else {
            completion(.failure(makeError("Link YouTube không hợp lệ")))
            return
        }

        var req = URLRequest(url: watchUrl)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")

        session.dataTask(with: req) { [weak self] data, _, err in
            guard let self = self else { return }
            if let err = err {
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            guard let data = data, let html = String(data: data, encoding: .utf8) else {
                DispatchQueue.main.async { completion(.failure(self.makeError("Không tải được trang YouTube"))) }
                return
            }

            let title = self.extractVideoTitle(from: html) ?? "YouTube Video"
            guard let captionUrlString = self.extractBestEnglishCaptionUrl(from: html) else {
                DispatchQueue.main.async {
                    completion(.failure(self.makeError("Video này chưa có phụ đề tiếng Anh (hoặc đang tắt CC)")))
                }
                return
            }

            let json3UrlString = captionUrlString.contains("fmt=") ? captionUrlString : "\(captionUrlString)&fmt=json3"
            guard let capUrl = URL(string: json3UrlString) else {
                DispatchQueue.main.async { completion(.failure(self.makeError("URL phụ đề không hợp lệ"))) }
                return
            }

            self.session.dataTask(with: capUrl) { capData, _, capErr in
                if let capErr = capErr {
                    DispatchQueue.main.async { completion(.failure(capErr)) }
                    return
                }
                guard let capData = capData else {
                    DispatchQueue.main.async { completion(.failure(self.makeError("Dữ liệu phụ đề trống"))) }
                    return
                }
                let cues = self.parseJson3Captions(data: capData)
                if cues.isEmpty {
                    DispatchQueue.main.async { completion(.failure(self.makeError("Không đọc được phụ đề của video này"))) }
                } else {
                    DispatchQueue.main.async { completion(.success((title, cues))) }
                }
            }.resume()
        }.resume()
    }

    private func extractVideoTitle(from html: String) -> String? {
        guard let range = html.range(of: #"<title>(.*?)</title>"#, options: .regularExpression) else { return nil }
        let raw = String(html[range])
            .replacingOccurrences(of: "<title>", with: "")
            .replacingOccurrences(of: "</title>", with: "")
            .replacingOccurrences(of: " - YouTube", with: "")
        return decodeHtmlEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractBestEnglishCaptionUrl(from html: String) -> String? {
        // Locate "captionTracks":[...] inside ytInitialPlayerResponse
        guard let markerRange = html.range(of: "\"captionTracks\":") else { return nil }
        let tail = html[markerRange.upperBound...]
        guard let startIdx = tail.firstIndex(of: "[") else { return nil }

        var depth = 0
        var endIdx: String.Index?
        for idx in tail[startIdx...].indices {
            let ch = tail[idx]
            if ch == "[" { depth += 1 }
            else if ch == "]" {
                depth -= 1
                if depth == 0 {
                    endIdx = tail.index(after: idx)
                    break
                }
            }
        }
        guard let finalEnd = endIdx else { return nil }
        let arrayJson = String(tail[startIdx..<finalEnd])
        guard let data = arrayJson.data(using: .utf8),
              let tracks = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }

        // Priority 1: Manual English track ("en", kind != "asr")
        if let manualEn = tracks.first(where: {
            let lang = ($0["languageCode"] as? String ?? "")
            let kind = ($0["kind"] as? String ?? "")
            return lang.hasPrefix("en") && kind != "asr"
        }), let base = manualEn["baseUrl"] as? String {
            return base
        }

        // Priority 2: Auto-generated English track
        if let autoEn = tracks.first(where: {
            ($0["languageCode"] as? String ?? "").hasPrefix("en")
        }), let base = autoEn["baseUrl"] as? String {
            return base
        }

        // Priority 3: Any track auto-translated to English
        if let first = tracks.first, let base = first["baseUrl"] as? String {
            return "\(base)&tlang=en"
        }
        return nil
    }

    func parseJson3Captions(data: Data) -> [SubtitleCue] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = root["events"] as? [[String: Any]] else { return [] }

        var rawCues: [SubtitleCue] = []
        for ev in events {
            guard let tStart = ev["tStartMs"] as? Double,
                  let segs = ev["segs"] as? [[String: Any]] else { continue }
            let dMs = (ev["dDurationMs"] as? Double) ?? 3000.0
            let joined = segs.compactMap { $0["utf8"] as? String }
                .joined()
                .replacingOccurrences(of: "\n", with: " ")
            let cleaned = decodeHtmlEntities(joined).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }

            let startSec = tStart / 1000.0
            let endSec = (tStart + dMs) / 1000.0
            rawCues.append(SubtitleCue(startSec: startSec, endSec: endSec, english: cleaned))
        }
        return rawCues
    }

    private func decodeHtmlEntities(_ str: String) -> String {
        return str
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    private func makeError(_ msg: String) -> NSError {
        NSError(domain: "YouTubeTranscript", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
    }
}
