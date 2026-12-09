import Foundation
import Compression
import ZapCore

/// Encode / decode a `Match` for transport inside an MSMessage URL. Trivia
/// matches are small, but we keep Pinline's LZFSE+base64 scheme (with a raw
/// base64 fallback) so the wire format is consistent across the suite and has
/// headroom if rounds/answers grow.
///
/// Wire format: compressed payloads are prefixed `z.` then base64; legacy
/// raw-JSON base64 (no prefix) still decodes.
public enum MatchPayloadCodec {
    private static let compressedPrefix = "z."

    public static func encode(_ match: Match) -> String {
        guard let json = try? JSONEncoder().encode(match) else { return "" }
        if let compressed = compress(json), compressed.count < json.count {
            return compressedPrefix + compressed.base64EncodedString()
        }
        return json.base64EncodedString()
    }

    /// A real match (25 rounds max, two players) is well under 20 KB encoded;
    /// the payload arrives from another person, so refuse anything larger
    /// before base64-decoding or inflating it.
    static let maxEncodedBytes = 128_000

    public static func decode(_ string: String) -> Match? {
        guard string.utf8.count <= maxEncodedBytes else { return nil }
        if string.hasPrefix(compressedPrefix) {
            let base64 = String(string.dropFirst(compressedPrefix.count))
            guard let compressed = Data(base64Encoded: base64),
                  let json = decompress(compressed),
                  let match = try? JSONDecoder().decode(Match.self, from: json) else { return nil }
            return match
        }
        guard let data = Data(base64Encoded: string),
              let match = try? JSONDecoder().decode(Match.self, from: data) else { return nil }
        return match
    }

    private static func compress(_ input: Data) -> Data? {
        guard !input.isEmpty else { return Data() }
        let capacity = input.count + 1024
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { dst.deallocate() }
        let written = input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            guard let base = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return compression_encode_buffer(dst, capacity, base, input.count, nil, COMPRESSION_LZFSE)
        }
        guard written > 0 else { return nil }
        return Data(bytes: dst, count: written)
    }

    private static func decompress(_ input: Data) -> Data? {
        guard !input.isEmpty else { return Data() }
        let capacity = max(input.count * 8, 64 * 1024)
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { dst.deallocate() }
        let written = input.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            guard let base = src.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
            return compression_decode_buffer(dst, capacity, base, input.count, nil, COMPRESSION_LZFSE)
        }
        guard written > 0 else { return nil }
        return Data(bytes: dst, count: written)
    }
}
