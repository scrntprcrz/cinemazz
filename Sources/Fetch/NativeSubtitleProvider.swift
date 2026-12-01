import Foundation

/// YIFY's movie listing adapter, following Magnetio's IMDb-based subtitle lookup.
struct NativeSubtitleProvider: Sendable {
    func results(media: MediaItem) async -> [SubtitleCandidate] {
        guard media.kind == .movie, let imdb = ProductionID.normalizedIMDb(media.imdbID),
              let url = URL(string: "https://yifysubtitles.ch/movie-imdb/\(imdb)") else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("cinemazz/1.3", forHTTPHeaderField: "User-Agent")
        guard let (body, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200, body.count < 2_000_000,
              let html = String(data: body, encoding: .utf8) else { return [] }
        let found = Self.parse(html)
        Diagnostics.event("subtitulos", "YIFY nativo \(imdb) · \(found.count) resultados")
        return found
    }

    static func parse(_ html: String) -> [SubtitleCandidate] {
        guard let rows = try? NSRegularExpression(pattern: #"<tr\b[^>]*>([\s\S]*?)</tr>"#, options: .caseInsensitive) else { return [] }
        return rows.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { row in
            guard let range = Range(row.range(at: 1), in: html) else { return nil }
            let text = String(html[range])
            func first(_ pattern: String) -> String? {
                guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                      let range = Range(match.range(at: 1), in: text) else { return nil }
                return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let name = first(#"<span[^>]*class="[^"]*sub-lang[^"]*"[^>]*>\s*([^<]+?)\s*</span>"#),
                  let slug = first(#"<a[^>]+href="/subtitles/([A-Za-z0-9_-]+)""#),
                  let url = URL(string: "https://yifysubtitles.ch/subtitle/\(slug).zip") else { return nil }
            let language = MediaLanguage.infer(code: nil, title: name)
            return SubtitleCandidate(id: "yify:" + slug, url: url, name: slug, provider: "YIFY",
                                     language: language, languageLabel: language?.label ?? name, match: .title)
        }
    }
}
