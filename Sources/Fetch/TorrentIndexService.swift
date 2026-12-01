import Foundation

/// Swift providers based on Magnetio's structured JSON and RSS/Torznab source flow.
struct TorrentIndexService: Sendable {
    private let network = NetworkClient()

    func sources(for media: MediaItem, episode: TVEpisode?, season: Int?, feeds: String) async -> [StreamSource] {
        let endpoints = feeds.split(whereSeparator: \.isNewline).compactMap { URL(string: String($0).trimmingCharacters(in: .whitespaces)) }
            .filter { $0.scheme == "https" && $0.host != nil }
        let lookup = ProductionID(media.imdbID, kind: media.kind, season: season, episode: episode?.episodeNumber)
        return await withTaskGroup(of: (Int, String, [StreamSource]).self) { tasks in
            if let lookup {
                let providers = NativeVideoProviders()
                if media.kind == .movie {
                    tasks.addTask { (0, "YTS", await providers.yts(lookup.imdb)) }
                } else {
                    tasks.addTask { (0, "EZTV", await providers.eztv(lookup)) }
                }
                tasks.addTask { (1, "Knaben", await providers.knaben(media, lookup: lookup)) }
            }
            for (index, url) in endpoints.prefix(5).enumerated() {
                tasks.addTask { (index + 2, "RSS/Torznab", await feed(url, media: media, episode: episode, season: season)) }
            }
            var output: [(Int, [StreamSource])] = []
            for await (index, provider, values) in tasks {
                if !Task.isCancelled {
                    Diagnostics.event("indexador", "\(provider) \(lookup?.videoID ?? media.catalogIdentity) · \(values.count) candidatos")
                }
                output.append((index, values))
            }
            return output.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }

    private func feed(_ address: URL, media: MediaItem, episode: TVEpisode?, season: Int?) async -> [StreamSource] {
        guard media.kind == .movie || (episode != nil && season != nil) else { return [] }
        var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
        if address.lastPathComponent.lowercased() == "api" {
            let kind = media.kind == .movie ? "movie" : "tvsearch"
            let names = Set(["t", "q", "imdbid", "season", "ep"])
            var fields = (parts?.queryItems ?? []).filter { !names.contains($0.name) }
            fields += [URLQueryItem(name: "t", value: kind), URLQueryItem(name: "q", value: media.title)]
            if let imdb = media.imdbID { fields.append(URLQueryItem(name: "imdbid", value: String(imdb.dropFirst(2)))) }
            if let season, let episode {
                fields += [URLQueryItem(name: "season", value: String(season)), URLQueryItem(name: "ep", value: String(episode.episodeNumber))]
            }
            parts?.queryItems = fields
        }
        guard let url = parts?.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), data.count < 3_000_000 else { return [] }
        let delegate = IndexFeedParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { return [] }
        return delegate.items.prefix(200).compactMap { item in
            let name = item["title"] ?? ""
            guard Self.matches(name, title: media.title, year: media.kind == .movie ? media.year : nil,
                               season: season, episode: episode?.episodeNumber) else { return nil }
            let magnet = item["magneturl"].flatMap(URL.init(string:)) ?? item["link"].flatMap(URL.init(string:)).flatMap {
                $0.scheme == "magnet" ? $0 : nil
            } ?? item["infohash"].flatMap { StreamSource.magnet(hash: $0, label: name) }
            guard let magnet, StreamSource.isValidMagnet(magnet) else { return nil }
            let quality = ReleaseInfo.resolution(in: name)
            return StreamSource(id: StreamSource.identifier(for: magnet), name: quality ?? address.host ?? "BitTorrent", description: name,
                                url: magnet, release: ReleaseInfo(name: name, quality: quality, bytes: item["size"].flatMap(Int64.init),
                                                                 seeders: item["seeders"].flatMap(Int.init),
                                                                 audio: ReleaseInfo.languages(in: name)))
        }
    }

    static func matches(_ release: String, title: String, year: String?, season: Int?, episode: Int?) -> Bool {
        func clean(_ input: String) -> [String] {
            input.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let words = clean(release)
        let wanted = clean(title)
        guard !wanted.isEmpty, Array(words.prefix(wanted.count)) == wanted else { return false }
        if let season, let episode {
            let marker = String(format: "s%02de%02d", season, episode)
            return release.range(of: "(?i)\\b\(marker)(?!\\d)", options: .regularExpression) != nil
        }
        if let year, year.count == 4 { return words.dropFirst(wanted.count).contains(year) }
        return true
    }
}

private final class IndexFeedParser: NSObject, XMLParserDelegate {
    var items: [[String: String]] = []
    private var current: [String: String]?
    private var field: String?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let key = name.split(separator: ":").last.map(String.init) ?? name
        if key == "item" { current = [:] }
        guard current != nil else { return }
        if key == "attr", let name = attributes["name"], let value = attributes["value"] {
            current?[name.lowercased()] = value
        } else if key == "enclosure", let url = attributes["url"], url.hasPrefix("magnet:") {
            current?["magneturl"] = url
        } else if ["title", "link", "magneturl", "infohash", "seeders", "size"].contains(key.lowercased()) {
            field = key.lowercased()
            text = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { if field != nil { text += string } }
    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if field != nil { text += String(decoding: data, as: UTF8.self) }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "item", let value = current {
            items.append(value)
            current = nil
        } else if let field, name.split(separator: ":").last?.lowercased() == field {
            current?[field] = text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.field = nil
        }
    }
}
