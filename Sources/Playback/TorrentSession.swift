import CineTorrent
import Foundation

struct TorrentFile: Identifiable, Sendable {
    let index: Int32
    let path: String
    let offset: Int64
    let size: Int64
    let isPadding: Bool

    var id: Int32 { index }
    var name: String { (path as NSString).lastPathComponent }
    var suffix: String { (path as NSString).pathExtension.lowercased() }
    var isVideo: Bool { ["mp4", "m4v", "mov", "mkv", "webm", "avi", "ts", "m2ts", "mpg", "wmv"].contains(suffix) }
    var mimeType: String {
        switch suffix {
        case "mkv": "video/x-matroska"
        case "mov": "video/quicktime"
        case "webm": "video/webm"
        case "avi": "video/x-msvideo"
        case "ts", "m2ts": "video/mp2t"
        default: "video/mp4"
        }
    }
}

struct TorrentStatus: Sendable {
    var contiguous: Int64 = 0
    var verified: Int64 = 0
    var total: Int64 = 0
    var peerBytes: Int64 = 0
    var webSeedBytes: Int64 = 0
    var peers: Int32 = 0
    var rate: Int32 = 0

    var progress: Double { total > 0 ? min(1, Double(verified) / Double(total)) : 0 }
}

enum TorrentError: LocalizedError {
    case invalidMagnet, metadataTimeout, noVideo, missingFile, downloadTimeout, engineFailure, network, stopped, insufficientSpace

    var errorDescription: String? {
        switch self {
        case .invalidMagnet: "El magnet o su archivo torrent no es válido."
        case .metadataTimeout: "No llegaron los metadatos de esta fuente después de consultar pares, trackers y caché."
        case .noVideo: "El torrent no contiene un archivo de video compatible."
        case .missingFile: "El archivo indicado por la fuente no existe en el torrent."
        case .downloadTimeout: "No llegaron suficientes piezas para reproducir. Prueba otra fuente."
        case .engineFailure: "El motor de descarga no pudo continuar con esta fuente."
        case .network: "El receptor de video local no pudo iniciarse."
        case .stopped: "La descarga se cerró."
        case .insufficientSpace: "Esta fuente supera el espacio disponible para su descarga."
        }
    }
}

actor TorrentSession {
    private var engine: OpaquePointer?
    private var directory: URL?
    private var files: [TorrentFile] = []
    private var selected: TorrentFile?
    private var webSeedTask: Task<Void, Never>?
    private var webSeedBytes: Int64 = 0
    private var demandedOffset: Int64?
    private let web = URLSession(configuration: .ephemeral)
    private static let metadataLimit = 4 * 1024 * 1024
    private var reportedError = false

    func open(magnet: URL) async throws -> [TorrentFile] {
        try Task.checkCancellation()
        let arguments = URLComponents(url: magnet, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let webSeeds = arguments.filter { $0.name == "ws" }.compactMap { $0.value.flatMap(URL.init(string:)) }
            .filter { $0.scheme == "https" }
        guard let hash = StreamSource.torrentHash(in: magnet) else { throw TorrentError.invalidMagnet }
        let cache = Self.metadataDirectory.appendingPathComponent(hash + ".torrent")
        let fixture = hash == PublicFilms.bunnyHash
            ? Bundle.main.url(forResource: "big-buck-bunny", withExtension: "torrent") : nil
        let metadata = [fixture, cache].compactMap { $0 }.lazy.compactMap { try? Data(contentsOf: $0) }.first
        let temporary = Self.cacheDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        directory = temporary
        let cleanMagnet = sanitize(magnet)
        if let metadata, metadata.count <= Self.metadataLimit {
            engine = metadata.withUnsafeBytes {
                ct_open(cleanMagnet, temporary.path, $0.baseAddress, Int32($0.count))
            }
        }
        var metadataPath = engine != nil ? (fixture == nil ? "caché local" : "muestra incluida") : "pares"
        if engine == nil { engine = ct_open(cleanMagnet, temporary.path, nil, 0) }
        guard let engine else { throw TorrentError.invalidMagnet }
        let start = ContinuousClock.now
        let candidates = metadataPath == "pares" ? Self.metadataURLs(arguments, hash: hash) : []
        var httpSource: String?
        let requests = Task {
            await withTaskGroup(of: (String, Data?).self) { group in
                for address in candidates {
                    group.addTask {
                        var request = URLRequest(url: address)
                        request.timeoutInterval = 6
                        let data = try? await self.fetch(request, expectedRange: nil, byteLimit: Self.metadataLimit)
                        return (address.host ?? "HTTPS", data)
                    }
                }
                for await (host, data) in group {
                    guard !Task.isCancelled, let current = self.engine, current == engine else { break }
                    guard let data else { continue }
                    let accepted = data.withUnsafeBytes { ct_offer_metadata(current, $0.baseAddress, Int32($0.count)) }
                    if accepted {
                        httpSource = host
                        Self.storeMetadata(data, at: cache)
                        break
                    }
                    if ct_file_count(current) == 0 { Diagnostics.event("magnet", "metadatos rechazados de \(host)") }
                }
                group.cancelAll()
            }
        }
        defer { requests.cancel() }
        var count = ct_file_count(engine)
        while count == 0 {
            let elapsed = start.duration(to: .now)
            let connected = (try? status().peers) ?? 0
            guard elapsed < .seconds(32), elapsed < .seconds(16) || connected > 0 else {
                Diagnostics.event("magnet", "agotado tras \(elapsed.components.seconds) s · \(connected) pares")
                throw TorrentError.metadataTimeout
            }
            try await Task.sleep(for: .milliseconds(250))
            guard self.engine != nil else { throw TorrentError.stopped }
            count = ct_file_count(engine)
        }
        if let httpSource { metadataPath = "HTTPS \(httpSource)" }
        if metadataPath == "pares" {
            var bytes = Data(count: Self.metadataLimit)
            let count = bytes.withUnsafeMutableBytes { ct_export_metadata(engine, $0.baseAddress, Int32($0.count)) }
            if count > 0 { bytes.count = Int(count); Self.storeMetadata(bytes, at: cache) }
        }
        Diagnostics.event("magnet", "metadatos vía \(metadataPath) en \(start.duration(to: .now).components.seconds) s")
        guard count <= 25_000 else { throw TorrentError.noVideo }
        files = (0..<count).compactMap { index in
            var path = [CChar](repeating: 0, count: 4096)
            guard ct_file_path(engine, index, &path, Int32(path.count)) else { return nil }
            return TorrentFile(index: index, path: String(cString: path),
                               offset: ct_file_offset(engine, index), size: ct_file_size(engine, index),
                               isPadding: ct_file_is_padding(engine, index))
        }
        if !webSeeds.isEmpty {
            webSeedTask = Task { [weak self] in await self?.fillFromWebSeeds(webSeeds) }
        }
        return files
    }

    func prepare(file: TorrentFile) async throws {
        guard let engine, ct_select(engine, file.index) else { throw TorrentError.missingFile }
        selected = file
        if let directory, let attributes = try? FileManager.default.attributesOfFileSystem(forPath: directory.path),
           let space = attributes[.systemFreeSize] as? NSNumber {
            Diagnostics.event("torrent", "archivo \(file.size) B · espacio disponible \(space) B")
            guard file.size <= space.int64Value else {
                Diagnostics.event("torrent", "fuente omitida por espacio insuficiente")
                throw TorrentError.insufficientSpace
            }
        }
        ct_prioritize(engine, 0, 8 * 1024 * 1024)
        ct_prioritize(engine, max(0, file.size - 1024 * 1024), 1024 * 1024)
        let minimum = min(file.size, 3 * 1024 * 1024)
        let start = ContinuousClock.now
        var activity = start
        var lastVerified: Int64 = 0
        var lastTransferred: Int64 = 0
        while true {
            let current = try status()
            if current.contiguous >= minimum { return }
            let now = ContinuousClock.now
            if current.verified > lastVerified { lastVerified = current.verified; activity = now }
            let transferred = current.peerBytes + current.webSeedBytes
            if transferred > lastTransferred { lastTransferred = transferred; activity = now }
            guard activity.duration(to: now) < .seconds(45) else {
                Diagnostics.event("magnet", "búfer agotado · \(current.verified) B · \(current.peers) pares")
                throw TorrentError.downloadTimeout
            }
            try await Task.sleep(for: .milliseconds(240))
        }
    }

    func status() throws -> TorrentStatus {
        guard let engine else { throw TorrentError.stopped }
        let value = ct_status(engine)
        if value.failed != 0 {
            if !reportedError {
                reportedError = true
                var message = [CChar](repeating: 0, count: 300)
                if ct_error_message(engine, &message, Int32(message.count)) > 0 {
                    Diagnostics.event("torrent", "fallo del motor \(String(cString: message))")
                }
            }
            throw TorrentError.engineFailure
        }
        return TorrentStatus(contiguous: value.contiguous, verified: value.verified, total: selected?.size ?? 0,
                             peerBytes: value.peerBytes, webSeedBytes: webSeedBytes,
                             peers: value.peers, rate: value.rate)
    }

    func read(offset: Int64, maxLength: Int) async throws -> Data {
        let deadline = ContinuousClock.now + .seconds(55)
        var data = Data(count: min(maxLength, 256 * 1024))
        while let engine {
            try Task.checkCancellation()
            let count = data.withUnsafeMutableBytes { buffer in
                ct_read(engine, offset, buffer.baseAddress, Int32(buffer.count))
            }
            if count > 0 {
                data.count = Int(count)
                return data
            }
            guard count == 0, ContinuousClock.now < deadline else { throw TorrentError.downloadTimeout }
            demandedOffset = offset
            ct_prioritize(engine, offset, offset < (selected?.size ?? 0) - 8 * 1024 * 1024 ? 3 * 1024 * 1024 : 512 * 1024)
            try await Task.sleep(for: .milliseconds(85))
        }
        throw TorrentError.stopped
    }

    func close() {
        webSeedTask?.cancel()
        webSeedTask = nil
        web.invalidateAndCancel()
        if let engine {
            ct_close(engine)
            self.engine = nil
        }
        if let directory {
            try? FileManager.default.removeItem(at: directory)
            self.directory = nil
        }
    }

    private static var cacheDirectory: URL {
        URL.cachesDirectory.appendingPathComponent("CineTorrent", isDirectory: true)
    }

    private static var metadataDirectory: URL { cacheDirectory.appendingPathComponent("Metadatos", isDirectory: true) }

    private static func storeMetadata(_ bytes: Data, at path: URL) {
        let manager = FileManager.default
        try? manager.createDirectory(at: metadataDirectory, withIntermediateDirectories: true)
        try? bytes.write(to: path, options: .atomic)
        let files = (try? manager.contentsOfDirectory(at: metadataDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let sorted = files.compactMap { url in
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { (url, $0) }
        }.sorted { $0.1 > $1.1 }
        for (url, _) in sorted.dropFirst(30) { try? manager.removeItem(at: url) }
    }

    static func metadataURLs(_ arguments: [URLQueryItem], hash: String) -> [URL] {
        var urls = arguments.filter { ["xs", "as"].contains($0.name.lowercased()) }.compactMap { $0.value.flatMap(URL.init(string:)) }
            .filter { $0.scheme == "https" && $0.host != nil }
        urls = Array(urls.prefix(3))
        if hash.count == 40, hash.allSatisfy(\.isHexDigit),
           let index = URL(string: "https://itorrents.org/torrent/\(hash.uppercased()).torrent") {
            urls.append(index)
        }
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    /// Called during App initialization, before any playback session can open.
    static func removeAbandonedDownloads() {
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
            do { try manager.removeItem(at: folder); removed += 1 }
            catch { Diagnostics.event("torrent", "no se pudo limpiar una sesión anterior") }
        }
        if removed > 0 { Diagnostics.event("torrent", "limpieza al iniciar · \(removed) sesiones anteriores") }
    }

    private func sanitize(_ magnet: URL) -> String {
        guard var parts = URLComponents(url: magnet, resolvingAgainstBaseURL: false) else { return magnet.absoluteString }
        var used = Set<String>()
        let options = (parts.queryItems ?? []) + (StreamSource.trackers + ["udp://open.demonii.com:1337/announce", "udp://exodus.desync.com:6969/announce"])
            .map { URLQueryItem(name: "tr", value: $0) }
        parts.queryItems = options.filter { item in
            if ["ws", "xs", "as"].contains(item.name) { return false }
            if item.name == "tr" {
                guard let value = item.value, let scheme = URL(string: value)?.scheme else { return false }
                return (scheme == "udp" || scheme == "http") && used.count < 36 && used.insert(value).inserted
            }
            return true
        }
        return parts.string ?? magnet.absoluteString
    }

    private func fillFromWebSeeds(_ seeds: [URL]) async {
        try? await Task.sleep(for: .seconds(3))
        var failed = Set<URL>()
        while !Task.isCancelled {
            guard let engine else { return }
            guard let selected, let status = try? status() else {
                try? await Task.sleep(for: .milliseconds(250))
                continue
            }
            if status.contiguous >= selected.size { return }
            if status.rate > 512 * 1024 && status.contiguous >= 3 * 1024 * 1024 {
                try? await Task.sleep(for: .seconds(1))
                continue
            }
            let length = Int64(ct_piece_length(engine))
            guard length > 0, length <= 16 * 1024 * 1024 else { return }
            let start = selected.offset + (demandedOffset ?? status.contiguous)
            demandedOffset = nil
            let first = Int32(start / length)
            let last = min(Int32((selected.offset + selected.size - 1) / length), first + Int32(max(0, 4 * 1024 * 1024 / length - 1)))
            guard first <= last, let seed = seeds.first(where: { !failed.contains($0) }) else { return }
            let end = Int64(last) * length + Int64(ct_piece_size(engine, last))
            let lower = Int64(first) * length
            do {
                let verifiedInput = try await seedBytes(from: seed, range: lower..<end)
                guard let current = self.engine, !Task.isCancelled else { return }
                for piece in first...last {
                    let size = ct_piece_size(current, piece)
                    let offset = Int(Int64(piece) * length - lower)
                    let accepted = verifiedInput.withUnsafeBytes { buffer in
                        ct_supply_piece(current, piece, buffer.baseAddress?.advanced(by: offset), size)
                    }
                    guard accepted else { throw TorrentError.invalidMagnet }
                }
                webSeedBytes += Int64(verifiedInput.count)
                try? await Task.sleep(for: .milliseconds(300))
            } catch {
                if !Task.isCancelled {
                    failed.insert(seed)
                    print("CineTorrent web seed failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func seedBytes(from seed: URL, range: Range<Int64>) async throws -> Data {
        var output = Data(count: Int(range.upperBound - range.lowerBound))
        var covered: Int64 = 0
        for file in files where file.size > 0 {
            let start = max(range.lowerBound, file.offset)
            let end = min(range.upperBound, file.offset + file.size)
            guard end > start else { continue }
            covered += end - start
            if file.isPadding { continue }
            let url = seed.hasDirectoryPath
                ? file.path.split(separator: "/").reduce(seed) { $0.appendingPathComponent(String($1)) }
                : seed
            let fileRange = (start - file.offset)..<(end - file.offset)
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            request.setValue("bytes=\(fileRange.lowerBound)-\(fileRange.upperBound - 1)", forHTTPHeaderField: "Range")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            let body = try await fetch(request, expectedRange: fileRange, byteLimit: Int(end - start))
            output.replaceSubrange(Int(start - range.lowerBound)..<Int(end - range.lowerBound), with: body)
        }
        guard covered == range.upperBound - range.lowerBound else { throw TorrentError.invalidMagnet }
        return output
    }

    private func fetch(_ request: URLRequest, expectedRange: Range<Int64>?, byteLimit: Int) async throws -> Data {
        let (bytes, response) = try await web.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https",
              (200..<300).contains(http.statusCode), http.expectedContentLength <= byteLimit else {
            throw TorrentError.network
        }
        if let expectedRange {
            let header = "bytes \(expectedRange.lowerBound)-\(expectedRange.upperBound - 1)/"
            guard http.statusCode == 206, http.value(forHTTPHeaderField: "Content-Range")?.hasPrefix(header) == true else {
                throw TorrentError.network
            }
        }
        var result = Data()
        result.reserveCapacity(byteLimit)
        for try await byte in bytes {
            guard result.count < byteLimit else { throw TorrentError.network }
            result.append(byte)
        }
        if expectedRange != nil && result.count != byteLimit { throw TorrentError.network }
        return result
    }
}
