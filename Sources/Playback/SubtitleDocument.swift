import Foundation

struct SubtitleDocument: Sendable {
    struct Cue: Equatable, Sendable {
        let start: Double
        let end: Double
        let text: String
    }

    enum Failure: LocalizedError {
        case unsupported
        var errorDescription: String? { "El subtítulo no se pudo leer como SRT, WebVTT o ASS/SSA de texto." }
    }

    let cues: [Cue]

    init(data: Data) throws {
        let utf16BOMs = [Data([0xff, 0xfe]), Data([0xfe, 0xff])]
        let value: String?
        if utf16BOMs.contains(where: { data.starts(with: $0) }) {
            value = String(data: data, encoding: .utf16)
        } else {
            value = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
                ?? String(data: data, encoding: .isoLatin1)
        }
        guard let value else { throw Failure.unsupported }
        let text = value.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{feff}", with: "")
        let lines = text.components(separatedBy: "\n")
        let values = text.localizedCaseInsensitiveContains("[Events]") ? Self.parseASS(lines) : Self.parseSRT(lines)
        guard !values.isEmpty else { throw Failure.unsupported }
        cues = Array(values.sorted { $0.start < $1.start }.prefix(30_000))
    }

    func text(at position: Double, delay: Double) -> String {
        guard position.isFinite, delay.isFinite else { return "" }
        let instant = position - delay
        var results: [String] = []
        for cue in cues {
            if cue.start > instant { break }
            if cue.end > instant { results.append(cue.text) }
        }
        return results.suffix(3).joined(separator: "\n")
    }

    private static func parseSRT(_ lines: [String]) -> [Cue] {
        var result: [Cue] = []
        var window: (Double, Double)?
        var text: [String] = []
        func commit() {
            if let window, !text.isEmpty, let cue = makeCue(start: window.0, end: window.1, text: text.joined(separator: "\n")) {
                result.append(cue)
            }
            window = nil
            text.removeAll()
        }
        for line in lines {
            let parts = line.components(separatedBy: "-->")
            if parts.count == 2, let start = time(parts[0]), let end = time(parts[1]) {
                commit()
                window = (start, end)
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                commit()
            } else if window != nil {
                text.append(line)
            }
        }
        commit()
        return result
    }

    private static func parseASS(_ lines: [String]) -> [Cue] {
        var active = false
        var fields = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        var result: [Cue] = []
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { active = line.lowercased() == "[events]" }
            guard active else { continue }
            if line.lowercased().hasPrefix("format:") {
                let titles = line.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                if titles.last == "text" { fields = titles }
            } else if line.lowercased().hasPrefix("dialogue:") {
                let values = line.dropFirst(9).split(separator: ",", maxSplits: fields.count - 1, omittingEmptySubsequences: false)
                guard values.count == fields.count, let startIndex = fields.firstIndex(of: "start"), let endIndex = fields.firstIndex(of: "end"),
                      let start = time(String(values[startIndex])), let end = time(String(values[endIndex])) else { continue }
                let text = values.last.map(String.init) ?? ""
                if let cue = makeCue(start: start, end: end, text: text.replacingOccurrences(of: "\\N", with: "\n")
                    .replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\h", with: " ")) {
                    result.append(cue)
                }
            }
        }
        return result
    }

    private static func time(_ raw: String) -> Double? {
        guard let value = raw.split(whereSeparator: \.isWhitespace).first else { return nil }
        let components = value.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(components.count) else { return nil }
        let numbers = components.compactMap { Double($0) }
        guard numbers.count == components.count, numbers.allSatisfy({ $0.isFinite && (0...10_000).contains($0) }),
              (numbers.last ?? 60) < 60 else { return nil }
        return numbers.reduce(0) { $0 * 60 + $1 }
    }

    private static func makeCue(start: Double, end: Double, text: String) -> Cue? {
        guard start < end else { return nil }
        let clean = text
            .replacingOccurrences(of: #"<[^>]+>|\{\\[^}]+\}"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return Cue(start: start, end: end, text: String(clean.prefix(1_500)))
    }
}
