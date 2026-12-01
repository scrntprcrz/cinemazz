import Foundation
import zlib

enum SubtitleArchive {
    static func document(_ data: Data) throws -> SubtitleDocument {
        guard data.starts(with: [0x50, 0x4b, 0x03, 0x04]) else { return try SubtitleDocument(data: data) }
        let bytes = [UInt8](data)
        func number(_ offset: Int, _ length: Int) -> Int? {
            guard offset >= 0, length <= 4, offset <= bytes.count - length else { return nil }
            return (0..<length).reduce(0) { $0 | Int(bytes[offset + $1]) << ($1 * 8) }
        }
        guard bytes.count >= 22,
              let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1)
                .first(where: { number($0, 4) == 0x06054b50 }),
              let count = number(end + 10, 2), count <= 150,
              let central = number(end + 16, 4) else { throw SubtitleDocument.Failure.unsupported }
        var offset = central
        for _ in 0..<count {
            guard number(offset, 4) == 0x02014b50,
                  let flags = number(offset + 8, 2), flags & 1 == 0,
                  let method = number(offset + 10, 2),
                  let checksum = number(offset + 16, 4),
                  let size = number(offset + 20, 4), let expanded = number(offset + 24, 4),
                  let nameLength = number(offset + 28, 2),
                  let extra = number(offset + 30, 2), let comment = number(offset + 32, 2),
                  let local = number(offset + 42, 4),
                  offset + 46 + nameLength + extra + comment <= bytes.count else { throw SubtitleDocument.Failure.unsupported }
            let name = String(decoding: bytes[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)
            offset += 46 + nameLength + extra + comment
            guard ["srt", "vtt", "ass", "ssa"].contains((name as NSString).pathExtension.lowercased()),
                  expanded > 0, expanded <= 2_000_000, size > 0, size <= 2_000_000,
                  number(local, 4) == 0x04034b50,
                  let localName = number(local + 26, 2), let localExtra = number(local + 28, 2) else { continue }
            let start = local + 30 + localName + localExtra
            guard start <= bytes.count - size else { throw SubtitleDocument.Failure.unsupported }
            let compressed = Array(bytes[start..<(start + size)])
            let body: Data
            if method == 0 {
                body = Data(compressed)
            } else if method == 8 {
                var output = [UInt8](repeating: 0, count: expanded)
                var stream = z_stream()
                guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                    throw SubtitleDocument.Failure.unsupported
                }
                defer { inflateEnd(&stream) }
                let status = compressed.withUnsafeBytes { input in
                    output.withUnsafeMutableBytes { buffer in
                        stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                        stream.avail_in = uInt(size)
                        stream.next_out = buffer.bindMemory(to: Bytef.self).baseAddress
                        stream.avail_out = uInt(expanded)
                        return inflate(&stream, Z_FINISH)
                    }
                }
                guard status == Z_STREAM_END, stream.total_out == expanded else { throw SubtitleDocument.Failure.unsupported }
                body = Data(output)
            } else { continue }
            let actual = body.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
            guard actual == checksum, body.count == expanded else { throw SubtitleDocument.Failure.unsupported }
            if let document = try? SubtitleDocument(data: body) { return document }
        }
        throw SubtitleDocument.Failure.unsupported
    }
}
