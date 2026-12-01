import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum NetworkError: LocalizedError {
    case missingTMDBToken
    case invalidURL
    case badStatus(Int)
    case invalidResponse
    case insecureURL

    var errorDescription: String? {
        switch self {
        case .missingTMDBToken: "Configura tu token de TMDB en Ajustes."
        case .invalidURL: "La dirección de consulta no es válida."
        case .badStatus(let code): "El servidor respondió con HTTP \(code)."
        case .invalidResponse: "La respuesta del servidor no pudo interpretarse."
        case .insecureURL: "Por seguridad solo se permiten conexiones HTTPS."
        }
    }
}

struct NetworkClient: Sendable {
    func get<Value: Decodable>(from url: URL, bearerToken: String? = nil, timeout: TimeInterval = 12) async throws -> Value {
        try await request(from: url, bearerToken: bearerToken, timeout: timeout)
    }

    func post<Value: Decodable, Body: Encodable>(to url: URL, body: Body, timeout: TimeInterval = 8) async throws -> Value {
        try await request(from: url, body: JSONEncoder().encode(body), timeout: timeout)
    }

    private func request<Value: Decodable>(from url: URL, bearerToken: String? = nil,
                                           body: Data? = nil, timeout: TimeInterval) async throws -> Value {
        guard url.scheme == "https" else { throw NetworkError.insecureURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        let started = Date()
        let host = url.host ?? "sin-host"
        let known = Set(["catalog", "meta", "stream", "subtitles", "manifest.json", "movie", "show", "movies", "shows", "schedule"])
        let resource = url.pathComponents.first(where: { known.contains($0) }) ?? "api"
        let target = "\(host) \(resource)"
        do {
            let (data, response) = try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
                group.addTask { try await URLSession.shared.data(for: request) }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeout))
                    throw URLError(.timedOut)
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw CancellationError() }
                return first
            }
            guard let http = response as? HTTPURLResponse else { throw NetworkError.invalidResponse }
            let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
            Diagnostics.event("red", "\(target) HTTP \(http.statusCode) · \(data.count) B · \(milliseconds) ms")
            guard (200..<300).contains(http.statusCode) else { throw NetworkError.badStatus(http.statusCode) }
            do {
                return try JSONDecoder().decode(Value.self, from: data)
            } catch {
                Diagnostics.event("red", "\(target) esquema JSON incompatible")
                throw error
            }
        } catch {
            if !(error is CancellationError), !Task.isCancelled {
                let failure = error as NSError
                Diagnostics.event("red", "\(target) fallo \(failure.domain):\(failure.code)")
            }
            throw error
        }
    }
}
