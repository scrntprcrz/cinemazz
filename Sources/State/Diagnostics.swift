import Foundation
import OSLog

final class Diagnostics: @unchecked Sendable {
    static let shared = Diagnostics()
    static let file = URL.cachesDirectory.appendingPathComponent("cinemazz-Diagnostico.log")
    private let queue = DispatchQueue(label: "cinemazz.Diagnostics")
    private let logger = Logger(subsystem: "com.example.cinemazz", category: "diagnostics")
    private let date = ISO8601DateFormatter()

    static func event(_ area: String, _ message: String) {
        shared.write(area, message)
    }

    private func write(_ area: String, _ message: String) {
        let line = String(message.prefix(350)).replacingOccurrences(of: "\n", with: " ")
        logger.info("[\(area, privacy: .public)] \(line, privacy: .public)")
        queue.async { [self] in
            let bytes = Data("\(date.string(from: .now)) [\(area)] \(line)\n".utf8)
            if let file = try? FileHandle(forWritingTo: Self.file) {
                defer { try? file.close() }
                if let size = try? file.seekToEnd(), size >= 450_000,
                   let previous = try? Data(contentsOf: Self.file) {
                    let tail = previous.suffix(220_000)
                    let start = tail.firstIndex(of: 10).map { tail.index(after: $0) } ?? tail.startIndex
                    try? (Data(tail[start...]) + bytes).write(to: Self.file, options: .atomic)
                } else {
                    try? file.write(contentsOf: bytes)
                }
            } else {
                try? bytes.write(to: Self.file, options: .atomic)
            }
        }
    }

    static func latest() async -> String {
        await withCheckedContinuation { continuation in
            shared.queue.async {
                let content = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                continuation.resume(returning: content.split(separator: "\n").suffix(9).joined(separator: "\n"))
            }
        }
    }
}
