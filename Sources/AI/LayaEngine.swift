import CoreML
import Foundation

/// Native port of laya-coreml's sequential noul path. Only the two option logits are used.
final class LayaEngine {
    let tokenizer: LayaTokenizer
    private let model: MLModel
    private let host: Data
    private let tensorStart: Int
    private let embeddingOffset: Int
    private let typeOffset: Int

    init() throws {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("Laya"),
              FileManager.default.fileExists(atPath: root.appendingPathComponent("model.mlmodelc").path) else {
            throw CocoaError(.fileNoSuchFile)
        }
        tokenizer = try LayaTokenizer(root: root)
        host = try Data(contentsOf: root.appendingPathComponent("host_weights.safetensors"), options: .alwaysMapped)
        let headerLength = Int(host.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).littleEndian })
        let header = try JSONSerialization.jsonObject(with: host.subdata(in: 8..<(8 + headerLength))) as! [String: Any]
        tensorStart = 8 + headerLength
        embeddingOffset = ((header["encoder.embeddings.tok_embeddings.weight"] as! [String: Any])["data_offsets"] as! [Int])[0]
        typeOffset = ((header["type_emb.weight"] as! [String: Any])["data_offsets"] as! [Int])[0]
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndNeuralEngine
        model = try MLModel(contentsOf: root.appendingPathComponent("model.mlmodelc"), configuration: config)
    }

    func probability(question: String, state: String, candidate: String? = nil) throws -> Double {
        var ids = [2] + tokenizer.encode("noul question: " + question) + [1]
        var markers: [Int] = []
        for option in ["false: no, the statement does not hold", "true: yes, the statement holds"] {
            markers.append(ids.count)
            ids += [4] + tokenizer.encode(" " + option)
        }
        ids += [1]
        guard ids.count < 95 else { throw CocoaError(.coderInvalidValue) }
        let room = 95 - ids.count
        if let candidate {
            let context = Array(tokenizer.encode(state).prefix(room / 2))
            ids += context
            ids += tokenizer.encode(candidate).prefix(room - context.count)
        } else { ids += tokenizer.encode(state).prefix(room) }
        ids += [1]
        let embeddings = try MLMultiArray(shape: [1,768,1,96], dataType: .float16)
        let types = try MLMultiArray(shape: [1,768,1,1], dataType: .float16)
        let full = try MLMultiArray(shape: [1,96,1,96], dataType: .float16)
        let local = try MLMultiArray(shape: [1,96,1,96], dataType: .float16)
        let map = try MLMultiArray(shape: [1,96,1,32], dataType: .float16)
        host.withUnsafeBytes { raw in
            let output = embeddings.dataPointer.assumingMemoryBound(to: UInt16.self)
            let type = types.dataPointer.assumingMemoryBound(to: UInt16.self)
            for channel in 0..<768 {
                type[channel] = raw.loadUnaligned(fromByteOffset: tensorStart + typeOffset + (2 * 768 + channel) * 2, as: UInt16.self)
                for token in 0..<96 {
                    let id = token < ids.count ? ids[token] : 0
                    output[channel * 96 + token] = raw.loadUnaligned(fromByteOffset: tensorStart + embeddingOffset + (id * 768 + channel) * 2, as: UInt16.self)
                }
            }
        }
        let f = full.dataPointer.assumingMemoryBound(to: Float16.self)
        let l = local.dataPointer.assumingMemoryBound(to: Float16.self)
        for key in 0..<96 {
            for query in 0..<96 {
                f[key * 96 + query] = key < ids.count ? 0 : -10_000
                l[key * 96 + query] = key < ids.count && (abs(key - query) <= 64 || query >= ids.count) ? 0 : -10_000
            }
        }
        let m = map.dataPointer.assumingMemoryBound(to: Float16.self)
        m.initialize(repeating: 0, count: 96 * 32)
        for column in 0..<32 { m[(column < 2 ? markers[column] : 0) * 32 + column] = 1 }
        let input = try MLDictionaryFeatureProvider(dictionary: ["embeddings": embeddings, "type_vectors": types,
            "full_mask": full, "local_mask": local, "marker_map": map])
        let result = try model.prediction(from: input)
        guard let logits = result.featureNames.compactMap({ result.featureValue(for: $0)?.multiArrayValue })
            .first(where: { $0.shape.count == 4 && $0.shape[1].intValue == 1 && $0.count == 32 }) else {
            throw CocoaError(.coderReadCorrupt)
        }
        let difference = logits[1].doubleValue - logits[0].doubleValue
        guard difference.isFinite else { throw CocoaError(.coderReadCorrupt) }
        return 1 / (1 + exp(-difference))
    }
}

/// The pinned tokenizer uses space replacement, Metaspace splitting and ranked BPE merges.
final class LayaTokenizer {
    private let vocab: [String: Int]
    private var merges: [UInt64: (rank: Int, token: Int)] = [:]
    private struct AddedToken: Decodable { let id: Int; let content: String; let lstrip: Bool; let rstrip: Bool }
    private let added: [AddedToken]
    private let addedPattern: NSRegularExpression
    private var cache: [String: [Int]] = [:]

    init(root: URL) throws {
        added = try JSONDecoder().decode([AddedToken].self, from: Data(contentsOf: root.appendingPathComponent("added-tokens.json")))
            .sorted { $0.content.count > $1.content.count }
        addedPattern = try NSRegularExpression(pattern: added.map {
            ($0.lstrip ? "\\s*" : "") + NSRegularExpression.escapedPattern(for: $0.content) + ($0.rstrip ? "\\s*" : "")
        }.joined(separator: "|"))
        vocab = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: root.appendingPathComponent("vocab.json")))
        let data = try Data(contentsOf: root.appendingPathComponent("merges.bin"), options: .mappedIfSafe)
        guard data.count % 12 == 0 else { throw CocoaError(.coderReadCorrupt) }
        merges.reserveCapacity(data.count / 12)
        data.withUnsafeBytes { raw in
            for offset in stride(from: 0, to: data.count, by: 12) {
                let left = raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian
                let right = raw.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self).littleEndian
                let token = raw.loadUnaligned(fromByteOffset: offset + 8, as: UInt32.self).littleEndian
                merges[(UInt64(left) << 32) | UInt64(right)] = (offset / 12, Int(token))
            }
        }
    }

    func encode(_ text: String) -> [Int] {
        guard !text.isEmpty else { return [] }
        let source = text as NSString
        let matches = addedPattern.matches(in: text, range: NSRange(location: 0, length: source.length))
        var output: [Int] = [], offset = 0
        for match in matches {
            if match.range.location > offset { output += encodeOrdinary(source.substring(with: NSRange(location: offset, length: match.range.location - offset))) }
            let tokenText = source.substring(with: match.range)
            if let token = added.first(where: { tokenText.contains($0.content) }) { output.append(token.id) }
            offset = NSMaxRange(match.range)
        }
        if offset < source.length { output += encodeOrdinary(source.substring(from: offset)) }
        return output
    }

    private func encodeOrdinary(_ text: String) -> [Int] {
        var normalized = text.replacingOccurrences(of: " ", with: "▁")
        if !normalized.hasPrefix("▁") { normalized = "▁" + normalized }
        var pieces: [String] = []
        var piece = ""
        for scalar in normalized.unicodeScalars {
            if scalar == "▁", !piece.isEmpty { pieces.append(piece); piece = "" }
            piece.unicodeScalars.append(scalar)
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces.flatMap { part -> [Int] in
            if let hit = cache[part] { return hit }
            var tokens = part.unicodeScalars.flatMap { scalar -> [Int] in
                if let id = vocab[String(scalar)] { return [id] }
                return String(scalar).utf8.map { vocab[String(format: "<0x%02X>", $0)] ?? 3 }
            }
            while tokens.count > 1 {
                var best: (index: Int, rank: Int, token: Int)?
                for i in 0..<(tokens.count - 1) {
                    if let merge = merges[(UInt64(tokens[i]) << 32) | UInt64(tokens[i + 1])],
                       best == nil || merge.rank < best!.rank { best = (i, merge.rank, merge.token) }
                }
                guard let best else { break }
                tokens.replaceSubrange(best.index...best.index + 1, with: [best.token])
            }
            if cache.count > 4_000 { cache.removeAll(keepingCapacity: true) }
            cache[part] = tokens
            return tokens
        }
    }
}
