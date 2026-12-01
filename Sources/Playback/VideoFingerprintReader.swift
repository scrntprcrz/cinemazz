import Foundation

struct VideoFingerprintReader {
    static func remote(_ url: URL) async -> VideoFingerprint? {
        let first = Int64(VideoFingerprint.blockLength)
        guard let (head, size) = try? await part(url, 0..<first), size >= first * 2,
              let (tail, tailSize) = try? await part(url, (size - first)..<size), size == tailSize else { return nil }
        return VideoFingerprint(name: url.lastPathComponent, size: size, hash: VideoFingerprint.hash(size: size, head: head, tail: tail))
    }

    private static func part(_ url: URL, _ range: Range<Int64>) async throws -> (Data, Int64) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 3
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let expected = "bytes \(range.lowerBound)-\(range.upperBound - 1)/"
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https", http.statusCode == 206,
              let header = http.value(forHTTPHeaderField: "Content-Range"), header.hasPrefix(expected),
              let size = Int64(header.dropFirst(expected.count)) else { throw NetworkError.invalidResponse }
        var data = Data()
        data.reserveCapacity(VideoFingerprint.blockLength)
        for try await byte in bytes {
            guard data.count < VideoFingerprint.blockLength else { throw NetworkError.invalidResponse }
            data.append(byte)
        }
        guard data.count == VideoFingerprint.blockLength else { throw NetworkError.invalidResponse }
        return (data, size)
    }

    static func torrent(_ session: TorrentSession, size: Int64) async -> String? {
        let length = Int64(VideoFingerprint.blockLength)
        guard size >= length * 2 else { return nil }
        return await withTaskGroup(of: String?.self) { tasks in
            tasks.addTask {
                async let head = bytes(session, from: 0)
                async let tail = bytes(session, from: size - length)
                guard let a = try? await head, let b = try? await tail else { return nil }
                return VideoFingerprint.hash(size: size, head: a, tail: b)
            }
            tasks.addTask {
                try? await Task.sleep(for: .seconds(2))
                return nil
            }
            let hash = await tasks.next() ?? nil
            tasks.cancelAll()
            return hash
        }
    }

    private static func bytes(_ session: TorrentSession, from start: Int64) async throws -> Data {
        var data = Data()
        while data.count < VideoFingerprint.blockLength {
            let offset = start + Int64(data.count)
            data += try await session.read(offset: offset, maxLength: VideoFingerprint.blockLength - data.count)
        }
        return data
    }
}
