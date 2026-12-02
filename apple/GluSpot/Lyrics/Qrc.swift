import Compression
import Foundation

/// QQ's online QRC (Android Qrc.kt): DES per FIPS 46-3 with QQ's differences (little-endian words, two
/// changed S-box entries, a shifted half key, a fixed key) around a zlib stream with zero padding.
enum Qrc {
    struct Malformed: Error { var why: String }
    private static let mostEncrypted = 128 << 10, mostText = 2 << 20
    private static let key = Array("!@#)(*$%123ZXC!@!@#)(NHL".utf8)
    private static let ip: [UInt8] = [58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4, 62, 54, 46, 38, 30, 22, 14, 6, 64, 56, 48, 40, 32, 24, 16, 8, 57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35, 27, 19, 11, 3, 61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7]
    private static let fp: [UInt8] = [40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31, 38, 6, 46, 14, 54, 22, 62, 30, 37, 5, 45, 13, 53, 21, 61, 29, 36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11, 51, 19, 59, 27, 34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25]
    private static let e: [UInt8] = [32, 1, 2, 3, 4, 5, 4, 5, 6, 7, 8, 9, 8, 9, 10, 11, 12, 13, 12, 13, 14, 15, 16, 17, 16, 17, 18, 19, 20, 21, 20, 21, 22, 23, 24, 25, 24, 25, 26, 27, 28, 29, 28, 29, 30, 31, 32, 1]
    private static let p: [UInt8] = [16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10, 2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25]
    private static let pc1: [UInt8] = [57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18, 10, 2, 59, 51, 43, 35, 27, 19, 11, 3, 60, 52, 44, 36, 63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22, 14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4]
    private static let pc2: [UInt8] = [14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10, 23, 19, 12, 4, 26, 8, 16, 7, 27, 20, 13, 2, 41, 52, 31, 37, 47, 55, 30, 40, 51, 45, 33, 48, 44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32]
    private static let shifts: [UInt64] = [1, 1, 2, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 2, 1]
    private static let sbox: [[UInt64]] = {
        var s: [[UInt64]] = [
            [14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7, 0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8, 4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0, 15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13],
            [15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10, 3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5, 0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15, 13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9],
            [10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8, 13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1, 13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7, 1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12],
            [7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15, 13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9, 10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4, 3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14],
            [2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9, 14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6, 4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14, 11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3],
            [12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11, 10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8, 9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6, 4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13],
            [4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1, 13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6, 1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2, 6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12],
            [13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7, 1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2, 7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8, 2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11],
        ]
        // QQ's protocol changes S2[1,7] and S4[3,5].
        s[1][23] = 15
        s[3][53] = 10
        return s
    }()

    private static func permute(_ v: UInt64, _ bits: UInt64, _ positions: [UInt8]) -> UInt64 {
        var r: UInt64 = 0
        for p in positions { r = r << 1 | (v >> (bits - UInt64(p))) & 1 }
        return r
    }

    private static func schedule(_ key: UInt64) -> [UInt64] {
        let selected = permute(key, 64, pc1), half: UInt64 = 0xFFFFFFF
        var left = selected >> 28, right = selected & half
        return shifts.map { s in
            left = (left << s | left >> (28 - s)) & half
            right = (right << s | right >> (28 - s)) & half
            return permute(left << 28 | (right << 1) & half, 56, pc2)
        }
    }

    private static func block(_ v: UInt64, _ keys: [UInt64]) -> UInt64 {
        let state = permute(v, 64, ip)
        var left = state >> 32, right = state & 0xFFFFFFFF
        for k in keys {
            let x = permute(right, 32, e) ^ k
            var sub: UInt64 = 0
            for box in 0..<8 {
                let six = Int(x >> UInt64(42 - 6 * box) & 63)
                sub = sub << 4 | sbox[box][((six >> 4) & 2 | six & 1) * 16 + (six >> 1) & 15]
            }
            (left, right) = (right, left ^ permute(sub, 32, p))
        }
        return permute(right << 32 | left, 64, fp)
    }

    /// Eight bytes with each half's bytes the other way round.
    private static func word(_ b: ArraySlice<UInt8>) -> UInt64 {
        let a = Array(b)
        return [3, 2, 1, 0, 7, 6, 5, 4].reduce(0) { $0 << 8 | UInt64(a[$1]) }
    }

    private static let schedules: [[UInt64]] = {
        let s = (0..<3).map { schedule(word(key[($0 * 8)..<($0 * 8 + 8)])) }
        return [s[2].reversed(), s[1], s[0].reversed()]
    }()

    static func decrypt(_ text: String) throws -> String {
        let hex = Array(text.trimmed.utf8)
        guard !hex.isEmpty, hex.count <= 2 * mostEncrypted, hex.count % 16 == 0 else { throw Malformed(why: "length") }
        func digit(_ c: UInt8) -> UInt8? {
            switch c { case 48...57: c - 48; case 97...102: c - 87; case 65...70: c - 55; default: nil }
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        for i in stride(from: 0, to: hex.count, by: 2) {
            guard let a = digit(hex[i]), let b = digit(hex[i + 1]) else { throw Malformed(why: "hex") }
            bytes.append(a << 4 | b)
        }
        for i in stride(from: 0, to: bytes.count, by: 8) {
            var v = word(bytes[i..<(i + 8)])
            for s in schedules { v = block(v, s) }
            let o = (0..<8).map { UInt8(v >> UInt64(56 - 8 * $0) & 255) }
            for (k, at) in [3, 2, 1, 0, 7, 6, 5, 4].enumerated() { bytes[i + k] = o[at] }
        }
        return try inflate(bytes)
    }

    /// A zlib stream that must end inside the data, followed by nothing but zeros.
    private static func inflate(_ b: [UInt8]) throws -> String {
        guard b.count > 6, b[0] & 15 == 8, (Int(b[0]) << 8 | Int(b[1])) % 31 == 0, b[1] & 32 == 0 else { throw Malformed(why: "zlib") }
        var out = [UInt8](), used = 0
        var chunk = [UInt8](repeating: 0, count: 64 << 10)
        let status: compression_status = b.withUnsafeBufferPointer { src in
            chunk.withUnsafeMutableBufferPointer { dst in
                let s = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
                defer { s.deallocate() }
                guard let from = src.baseAddress, let to = dst.baseAddress,
                      compression_stream_init(s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return COMPRESSION_STATUS_ERROR }
                defer { compression_stream_destroy(s) }
                s.pointee.src_ptr = from + 2
                s.pointee.src_size = src.count - 2
                while true {
                    s.pointee.dst_ptr = to
                    s.pointee.dst_size = dst.count
                    let r = compression_stream_process(s, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    let n = dst.count - s.pointee.dst_size
                    out += dst[0..<n]
                    used = src.count - s.pointee.src_size
                    if r != COMPRESSION_STATUS_OK { return r }
                    if n == 0 || out.count > mostText { return COMPRESSION_STATUS_ERROR }
                }
            }
        }
        guard status == COMPRESSION_STATUS_END, out.count <= mostText else { throw Malformed(why: "truncated") }
        // The decoder may read past the end: the checksum is looked for from where it stopped, backwards.
        var x: UInt32 = 1, y: UInt32 = 0
        for c in out { x = (x + UInt32(c)) % 65521; y = (y + x) % 65521 }
        let sum = y << 16 | x
        let tail = (0..<4).map { UInt8(sum >> UInt32(24 - 8 * $0) & 255) }
        let ends = stride(from: b.count - 4, through: 2, by: -1).first { Array(b[$0..<($0 + 4)]) == tail && b[($0 + 4)...].allSatisfy { $0 == 0 } }
        guard ends != nil, used > 0 else { throw Malformed(why: "checksum") }
        let text = String(decoding: out, as: UTF8.self)
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}
