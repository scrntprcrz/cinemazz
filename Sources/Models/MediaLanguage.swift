import Foundation

enum MediaLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case latinAmerican, spanishSpain, english, unspecifiedSpanish
    var id: Self { self }

    static let preferred: [Self] = [.latinAmerican, .spanishSpain, .english]

    var label: String {
        switch self {
        case .latinAmerican: "Español latino"
        case .spanishSpain: "Español de España"
        case .english: "Inglés"
        case .unspecifiedSpanish: "Español"
        }
    }

    var short: String {
        switch self {
        case .latinAmerican: "LAT"
        case .spanishSpain: "ES"
        case .english: "EN"
        case .unspecifiedSpanish: "Español"
        }
    }

    static func infer(code: String?, title: String = "") -> Self? {
        let tag = (code ?? "").lowercased().replacingOccurrences(of: "_", with: "-")
        if tag == "eng" || tag == "en" || tag.hasPrefix("en-") { return .english }
        let name = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let words = Set(name.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let latamRegions = ["419", "mx", "ar", "bo", "cl", "co", "cr", "cu", "do", "ec", "gt", "hn",
                            "ni", "pa", "pe", "pr", "py", "sv", "uy", "ve", "us"]
        let region = tag.split(separator: "-").last.map(String.init)
        if ["spl", "pob-es", "lat", "latam"].contains(tag) ||
            (tag.hasPrefix("es-") && region.map(latamRegions.contains) == true) ||
            !words.isDisjoint(with: ["latino", "latina", "latam", "latinoamericano", "latinoamericana", "lat"]) ||
            name.contains("es-419") || name.contains("es-mx") || name.contains("🇲🇽") || name.contains("🇦🇷") {
            return .latinAmerican
        }
        let genericSpanish = Self.isGenericSpanishDescription(tag + " " + name)
        if tag == "es-es" || tag == "castellano" || tag == "castilian" || name.contains("es-es") ||
            !words.isDisjoint(with: ["castellano", "espana", "spain"]) ||
            (words.contains("castilian") && !genericSpanish) {
            return .spanishSpain
        }
        if !words.isDisjoint(with: ["english", "ingles", "eng"]) {
            return .english
        }
        if genericSpanish || ["es", "spa", "esp", "spn"].contains(tag) || !words.isDisjoint(with: ["spanish", "espanol", "spa"]) {
            return .unspecifiedSpanish
        }
        return nil
    }

    static func isGenericSpanishDescription(_ name: String) -> Bool {
        name.range(of: #"(?i)spanish\s*;\s*castilian"#, options: .regularExpression) != nil
    }

    func rank(in order: [Self]) -> Int {
        if let index = order.firstIndex(of: self) { return 2 * index }
        if self == .unspecifiedSpanish {
            // A generic Spanish tag stays below both known Spanish variants.
            return max(order.firstIndex(of: .latinAmerican) ?? 0, order.firstIndex(of: .spanishSpain) ?? 0) * 2 + 1
        }
        return order.count * 2 + 2
    }
}

struct LanguagePreferences: Codable, Equatable, Sendable {
    var audio = MediaLanguage.preferred
    var subtitles = MediaLanguage.preferred

    static func sanitized(_ order: [MediaLanguage]) -> [MediaLanguage] {
        var seen = Set<MediaLanguage>()
        return (order + MediaLanguage.preferred).filter { MediaLanguage.preferred.contains($0) && seen.insert($0).inserted }
    }
}

struct ReleaseInfo: Hashable, Sendable {
    var name: String?
    var quality: String?
    var bytes: Int64?
    var seeders: Int?
    var audio: [MediaLanguage] = []
    var subtitles: [MediaLanguage] = []
    var videoHash: String?
    var filename: String?

    static func languages(in text: String, advertised: String? = nil) -> [MediaLanguage] {
        let name = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let words = Set(name.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        var values = Set<MediaLanguage>()
        if let declared = MediaLanguage.infer(code: advertised) { values.insert(declared) }
        if !words.isDisjoint(with: ["latino", "latam", "lat", "latinoamericano"]) || name.contains("es-419") || name.contains("es-mx") || name.contains("🇲🇽") || name.contains("🇦🇷") {
            values.insert(.latinAmerican)
        }
        if !words.isDisjoint(with: ["castellano", "espana", "spain"]) ||
            (words.contains("castilian") && !MediaLanguage.isGenericSpanishDescription(name)) ||
            name.contains("es-es") || name.contains("🇪🇸") {
            values.insert(.spanishSpain)
        }
        if !words.isDisjoint(with: ["english", "eng", "ingles"]) || name.contains("🇬🇧") || name.contains("🇺🇸") { values.insert(.english) }
        if !words.isDisjoint(with: ["spa", "esp", "spanish", "espanol"]), values.isDisjoint(with: [.latinAmerican, .spanishSpain]) {
            values.insert(.unspecifiedSpanish)
        }
        if !values.isDisjoint(with: [.latinAmerican, .spanishSpain]) { values.remove(.unspecifiedSpanish) }
        return values.sorted { $0.rank(in: MediaLanguage.preferred) < $1.rank(in: MediaLanguage.preferred) }
    }

    static func tracks(filename: String?, label: String) -> (audio: [MediaLanguage], subtitles: [MediaLanguage]) {
        let text = filename ?? label
        let marker = #"(?i)(?:^|[.\s_\[(])(?:sub|subs|subtitles|subt[ií]tulos)(?=$|[.\s_:=-])"#
        if let cut = text.range(of: marker, options: .regularExpression) {
            return (languages(in: String(text[..<cut.lowerBound])),
                    languages(in: String(text[cut.upperBound...])))
        }
        return (languages(in: [text, label].joined(separator: " ")), [])
    }

    static func resolution(in text: String) -> String? {
        text.range(of: #"(?i)\b(?:2160p|1080p|720p|480p|4k)\b"#, options: .regularExpression).map { String(text[$0]).lowercased() }
    }
}
