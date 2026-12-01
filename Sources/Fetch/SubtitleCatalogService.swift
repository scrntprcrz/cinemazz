import Foundation

struct VideoFingerprint: Sendable {
    var name: String?
    var size: Int64?
    var hash: String?

    static let blockLength = 65_536

    static func hash(size: Int64, head: Data, tail: Data) -> String? {
        guard size >= Int64(blockLength * 2), head.count == blockLength, tail.count == blockLength else { return nil }
        var value = UInt64(size)
        for block in [head, tail] {
            block.withUnsafeBytes { bytes in
                for offset in stride(from: 0, to: blockLength, by: MemoryLayout<UInt64>.size) {
                    value &+= UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
                }
            }
        }
        return String(format: "%016llx", value)
    }

    static func validHash(_ hash: String?) -> String? {
        guard let hash, hash.count == 16, hash.allSatisfy(\.isHexDigit) else { return nil }
        return hash.lowercased()
    }
}

enum SubtitleMatch: Int, Hashable, Sendable {
    case hash, release, title
    var label: String {
        switch self {
        case .hash: "Mismo archivo"
        case .release: "Versión compatible"
        case .title: "Por título"
        }
    }
}

struct SubtitleCandidate: Identifiable, Hashable, Sendable {
    let id: String
    let url: URL
    let name: String
    let provider: String
    let language: MediaLanguage?
    let languageLabel: String
    let match: SubtitleMatch
}

struct SubtitleCatalogService: Sendable {
    func results(media: MediaItem, season: Int?, episode: TVEpisode?, fingerprint: VideoFingerprint,
                 manifests: String, source: StreamSource, preferences: LanguagePreferences) async -> [SubtitleCandidate] {
        let videoID = ProductionID(media.imdbID, kind: media.kind, season: season, episode: episode?.episodeNumber)?.videoID
        let defaults = [AddonEndpoint.openSubtitles, AddonEndpoint.magnetioSubtitles]
        var endpoints = Array((defaults + AddonEndpoint.list(manifests)
            .filter { !defaults.contains($0) }).prefix(10))
        if let manifest = media.addonManifest, !endpoints.contains(manifest) { endpoints.append(manifest) }
        let extras: [String: String] = [
            "videoHash": VideoFingerprint.validHash(fingerprint.hash),
            "videoSize": fingerprint.size.flatMap { $0 > 0 ? String($0) : nil },
            "filename": fingerprint.name
        ].compactMapValues { $0 }

        async let native = NativeSubtitleProvider().results(media: media)
        let found = await withTaskGroup(of: [SubtitleCandidate].self) { group in
            for endpoint in endpoints {
                let customID = media.kind == .movie ? media.addonID : episode?.videoID
                guard let id = (endpoint == media.addonManifest ? customID ?? videoID : videoID) else { continue }
                group.addTask {
                    guard let manifest = try? await AddonManifestCache.shared.manifest(endpoint),
                          manifest.supports("subtitles", kind: media.kind, id: id),
                          let url = AddonEndpoint.resource(endpoint, ["subtitles", media.kind.rawValue, id], extras: extras) else { return [] }
                    let network = NetworkClient()
                    let response: Response?
                    if let first: Response = try? await network.get(from: url), !first.subtitles.isEmpty {
                        response = first
                    } else if !extras.isEmpty, let plain = AddonEndpoint.resource(endpoint, ["subtitles", media.kind.rawValue, id]) {
                        response = try? await network.get(from: plain)
                    } else {
                        response = nil
                    }
                    let found = (response?.subtitles ?? []).compactMap {
                        $0.candidate(provider: manifest.name, fingerprint: fingerprint, openSubtitles: endpoint == AddonEndpoint.openSubtitles)
                    }
                    Diagnostics.event("subtitulos", "\(endpoint.host ?? manifest.name) · \(id) · \(found.count) resultados")
                    return found
                }
            }
            var combined: [SubtitleCandidate] = []
            for await result in group { combined += result }
            return combined
        }
        var all = (source.providedSubtitles ?? []) + found + (await native)
        if media.id == MediaItem.sample.id, source.isTorrent,
           source.url.flatMap(StreamSource.torrentHash(in:)) == PublicFilms.bunnyHash,
           let url = URL(string: "https://webtorrent.io/torrents/Big%20Buck%20Bunny/Big%20Buck%20Bunny.en.srt") {
            all.append(SubtitleCandidate(id: "bunny-en", url: url, name: "Big Buck Bunny.en.srt",
                                         provider: "WebTorrent", language: .english, languageLabel: "Inglés", match: .release))
        }
        return Self.ordered(all, preferences: preferences)
    }

    static func ordered(_ all: [SubtitleCandidate], preferences: LanguagePreferences) -> [SubtitleCandidate] {
        let ranked = all.sorted {
            let l = $0.language?.rank(in: preferences.subtitles) ?? 100
            let r = $1.language?.rank(in: preferences.subtitles) ?? 100
            return (l, $0.match.rawValue, $0.provider, $0.name, $0.id) < (r, $1.match.rawValue, $1.provider, $1.name, $1.id)
        }
        var providerPositions: [String: Int] = [:]
        let diversified = ranked.enumerated().map { index, item in
            let key = "\(item.languageLabel)|\(item.match.rawValue)|\(item.provider)"
            let position = providerPositions[key, default: 0]
            providerPositions[key] = position + 1
            return (item: item, providerPosition: position, original: index)
        }.sorted {
            let left = ($0.item.language?.rank(in: preferences.subtitles) ?? 100, $0.item.match.rawValue, $0.providerPosition, $0.original)
            let right = ($1.item.language?.rank(in: preferences.subtitles) ?? 100, $1.item.match.rawValue, $1.providerPosition, $1.original)
            return left < right
        }.map(\.item)
        var seen = Set<URL>()
        // Keep the most compatible entries per language while leaving room for fallback languages.
        var perLanguage: [String: Int] = [:]
        return Array(diversified.filter {
            guard seen.insert($0.url).inserted, perLanguage[$0.languageLabel, default: 0] < 20 else { return false }
            perLanguage[$0.languageLabel, default: 0] += 1
            return true
        }.prefix(80))
    }

    func load(_ url: URL) async throws -> SubtitleDocument {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("cinemazz/1.3", forHTTPHeaderField: "User-Agent")
        if url.host == "yifysubtitles.ch", url.path.hasPrefix("/subtitle/"), url.pathExtension == "zip" {
            let slug = url.deletingPathExtension().lastPathComponent
            request.setValue("https://yifysubtitles.ch/subtitles/\(slug)", forHTTPHeaderField: "Referer")
            request.setValue("application/zip,application/octet-stream,*/*", forHTTPHeaderField: "Accept")
        }
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https", (200..<300).contains(http.statusCode),
              http.expectedContentLength <= 2_000_000 else { throw SubtitleDocument.Failure.unsupported }
        var body = Data()
        for try await byte in bytes {
            guard body.count < 2_000_000 else { throw SubtitleDocument.Failure.unsupported }
            body.append(byte)
        }
        return try SubtitleArchive.document(body)
    }

    static func releaseMatches(_ name: String?, _ video: String?) -> Bool {
        guard let name, let video else { return false }
        func words(_ text: String) -> [String] {
            var value = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            if let range = value.range(of: #"\.(srt|vtt|ass|ssa|mkv|mp4|mov|m4v)$"#, options: .regularExpression) {
                value.removeSubrange(range)
            }
            return value.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        let a = words(name), b = words(video)
        if a.count >= 3 && a == b { return true }
        let technical = Set(["web", "bluray", "bdrip", "webrip", "webdl", "hdtv", "x264", "x265", "hevc", "1080p", "2160p", "720p"])
        let common = Set(a).intersection(b)
        let version = common.intersection(technical)
        // Two technical tags and the same release-group suffix avoid treating a shared title as a version.
        return a.count >= 5 && b.count >= 5 && version.count >= 2 && a.last == b.last
            && common.count >= min(Set(a).count, Set(b).count) - 1
    }

    private struct Response: Decodable { let subtitles: [Entry] }

    private struct Entry: Decodable {
        let id: String?
        let url: String?
        let lang: String?
        let m: String?
        let subtitleFileName: String?
        let movieReleaseName: String?
        let videoHash: String?

        func candidate(provider: String, fingerprint: VideoFingerprint, openSubtitles: Bool) -> SubtitleCandidate? {
            guard let address = url.flatMap(URL.init(string:)), address.scheme == "https", address.host != nil else { return nil }
            let language = MediaLanguage.infer(code: lang)
            let name = subtitleFileName ?? movieReleaseName ?? ""
            let match: SubtitleMatch
            if let hash = VideoFingerprint.validHash(fingerprint.hash),
               VideoFingerprint.validHash(videoHash) == hash || (openSubtitles && m == "h") {
                match = .hash
            } else if SubtitleCatalogService.releaseMatches(movieReleaseName, fingerprint.name) ||
                        SubtitleCatalogService.releaseMatches(subtitleFileName, fingerprint.name) {
                match = .release
            } else {
                match = .title
            }
            let languageLabel = language?.label ?? lang.flatMap { Locale(identifier: "es").localizedString(forIdentifier: $0) }?.capitalized
                ?? lang?.uppercased() ?? "Idioma sin indicar"
            return SubtitleCandidate(id: provider + ":" + (id ?? address.absoluteString), url: address,
                                     name: name.isEmpty ? languageLabel : name, provider: provider,
                                     language: language, languageLabel: languageLabel, match: match)
        }
    }
}
