import Foundation
import Network

/// A private byte-range endpoint for AVFoundation and VLC inside the app.
final class TorrentHTTPServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "cinemazz.TorrentHTTP")
    private let session: TorrentSession
    private let file: TorrentFile
    private let listener: NWListener
    private let path: String
    private var starting: CheckedContinuation<URL, Error>?
    private var clients: [UUID: NWConnection] = [:]
    private var waitingForHeader = Set<UUID>()

    init(session: TorrentSession, file: TorrentFile) throws {
        self.session = session
        self.file = file
        path = "/\(UUID().uuidString)/video.\(file.suffix)"
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            starting = continuation
            listener.stateUpdateHandler = { [weak self] state in
                guard let self, let pending = self.starting else { return }
                switch state {
                case .ready:
                    self.starting = nil
                    if let port = self.listener.port,
                       let url = URL(string: "http://127.0.0.1:\(port.rawValue)\(self.path)") {
                        pending.resume(returning: url)
                    } else {
                        pending.resume(throwing: TorrentError.network)
                    }
                case .failed, .cancelled:
                    self.starting = nil
                    pending.resume(throwing: TorrentError.network)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
        queue.async {
            for client in self.clients.values { client.cancel() }
            self.clients.removeAll()
            self.waitingForHeader.removeAll()
        }
    }

    private func accept(_ client: NWConnection) {
        guard clients.count < 10 else { client.cancel(); return }
        let id = UUID()
        clients[id] = client
        waitingForHeader.insert(id)
        client.start(queue: queue)
        let job = Task {
            do {
                let header = try await Self.receiveHeader(from: client)
                queue.async { self.waitingForHeader.remove(id) }
                try await respond(to: header, over: client)
            } catch {
                // A disconnected decoder or a stalled swarm ends this HTTP request.
            }
            client.cancel()
            queue.async {
                self.waitingForHeader.remove(id)
                self.clients.removeValue(forKey: id)
            }
        }
        client.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled: job.cancel()
            default: break
            }
        }
        queue.asyncAfter(deadline: .now() + 8) { [weak self, weak client] in
            if self?.waitingForHeader.contains(id) == true { client?.cancel() }
        }
    }

    private func respond(to header: String, over client: NWConnection) async throws {
        let lines = header.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count == 3, first[1] == path, first[0] == "GET" || first[0] == "HEAD" else {
            try await Self.send(Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), to: client)
            return
        }
        let requested = lines.first(where: { $0.lowercased().hasPrefix("range:") })
        guard let bounds = ByteRange.resolve(requested, size: file.size) else {
            let error = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(file.size)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            try await Self.send(Data(error.utf8), to: client)
            return
        }
        var response = requested == nil ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 206 Partial Content\r\n"
        response += "Accept-Ranges: bytes\r\nContent-Type: \(file.mimeType)\r\n"
        response += "Content-Length: \(bounds.upperBound - bounds.lowerBound)\r\nConnection: close\r\n"
        if requested != nil {
            response += "Content-Range: bytes \(bounds.lowerBound)-\(bounds.upperBound - 1)/\(file.size)\r\n"
        }
        try await Self.send(Data((response + "\r\n").utf8), to: client)
        guard first[0] == "GET" else { return }
        var position = bounds.lowerBound
        while position < bounds.upperBound {
            try Task.checkCancellation()
            let data = try await session.read(offset: position, maxLength: Int(min(bounds.upperBound - position, 256 * 1024)))
            try await Self.send(data, to: client)
            position += Int64(data.count)
        }
    }

    private static func receiveHeader(from client: NWConnection) async throws -> String {
        var header = Data()
        let delimiter = Data([13, 10, 13, 10])
        while header.count < 16_384 {
            let remaining = 16_384 - header.count
            let data: Data = try await withCheckedThrowingContinuation { continuation in
                client.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, _, error in
                    if let data, !data.isEmpty { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? TorrentError.network) }
                }
            }
            header.append(data)
            if let boundary = header.range(of: delimiter), let text = String(data: header[..<boundary.lowerBound], encoding: .utf8) {
                return text
            }
        }
        throw TorrentError.network
    }

    private static func send(_ data: Data, to client: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            client.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }
}

enum ByteRange {
    static func resolve(_ header: String?, size: Int64) -> Range<Int64>? {
        guard size > 0 else { return nil }
        guard let header else { return 0..<size }
        let expression = header.dropFirst("range:".count).trimmingCharacters(in: .whitespaces)
        guard expression.lowercased().hasPrefix("bytes=") else { return nil }
        let values = expression.dropFirst("bytes=".count).split(separator: "-", omittingEmptySubsequences: false)
        guard values.count == 2 else { return nil }
        if values[0].isEmpty {
            guard let suffix = Int64(values[1]), suffix > 0 else { return nil }
            return max(0, size - suffix)..<size
        }
        guard let first = Int64(values[0]), first >= 0, first < size else { return nil }
        if values[1].isEmpty { return first..<size }
        guard let last = Int64(values[1]), last >= first else { return nil }
        return first..<(min(last, size - 1) + 1)
    }
}
