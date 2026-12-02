import AVFoundation
import UniformTypeIdentifiers

/// Exact seeking in a FLAC that is still on the server. AVPlayer either guesses the place (up to two
/// seconds off) or, asked to be precise, downloads everything up to it. A FLAC frame says which sample it
/// starts with, so a few small range requests find the right frame, and playing begins there: the player
/// is given the stream's header followed by the file from that frame on.
enum Flac {
    struct Info: Equatable, Sendable {
        var streamInfo: Data
        var audioStart: Int
        var length: Int
        var rate: Int
        var block: Int
        var samples: Int
    }
    struct Frame: Equatable, Sendable { var offset: Int, sample: Int }

    /// The metadata in a file's first bytes; nil when this is not a FLAC, or says too little to seek in.
    static func info(_ head: Data, length: Int) -> Info? {
        let b = [UInt8](head)
        guard b.count > 42, b[0...3].elementsEqual("fLaC".utf8) else { return nil }
        var i = 4, found: Data?
        while i + 4 <= b.count {
            let n = Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            if b[i] & 127 == 0, n == 34, i + 38 <= b.count { found = Data(b[(i + 4)..<(i + 38)]) }
            let last = b[i] & 128 != 0
            i += 4 + n
            if !last { continue }
            guard let found else { return nil }
            let s = [UInt8](found)
            let block = Int(s[0]) << 8 | Int(s[1]), most = Int(s[2]) << 8 | Int(s[3])
            let rate = Int(s[10]) << 12 | Int(s[11]) << 4 | Int(s[12]) >> 4
            let samples = Int(s[13] & 15) << 32 | Int(s[14]) << 24 | Int(s[15]) << 16 | Int(s[16]) << 8 | Int(s[17])
            guard rate > 0, samples > 0, block > 0, block == most, i < length else { return nil }
            return Info(streamInfo: found, audioStart: i, length: length, rate: rate, block: block, samples: samples)
        }
        // A large picture: where the sound starts is past these bytes.
        return nil
    }

    /// Where `info` would need more bytes to finish reading the metadata; nil when it has them all.
    static func missing(_ head: Data) -> Int? {
        let b = [UInt8](head)
        var i = 4
        while i + 4 <= b.count {
            let last = b[i] & 128 != 0
            i += 4 + (Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]))
            if last { return nil }
        }
        return i + 4
    }

    /// Every frame whose header lies whole in `data`, which starts at `base` in the file.
    static func frames(_ data: Data, base: Int, _ info: Info) -> [Frame] {
        let b = [UInt8](data)
        var out: [Frame] = []
        var i = 0
        while i + 16 < b.count {
            if b[i] == 0xFF, b[i + 1] & 0xFE == 0xF8, let s = sample(b, i, info), (s < info.samples), (s > (out.last?.sample ?? -1)) {
                out.append(Frame(offset: base + i, sample: s))
                i += 16
            } else { i += 1 }
        }
        return out
    }

    private static let crc: [UInt8] = (0..<256).map { k in
        var c = UInt8(k)
        for _ in 0..<8 { c = c & 128 != 0 ? (c << 1) ^ 7 : c << 1 }
        return c
    }

    /// The first sample of the frame whose header is at `i`; nil when it is not one (its checksum says so).
    private static func sample(_ b: [UInt8], _ i: Int, _ info: Info) -> Int? {
        guard b[i + 3] & 1 == 0, b[i + 2] >> 4 != 0, b[i + 2] & 15 != 15, b[i + 3] >> 4 < 11 else { return nil }
        let x = b[i + 4]
        var n = 1, v = Int(x)
        if x >= 0xC0 {
            n = (~x).leadingZeroBitCount
            guard n <= 7 else { return nil }
            v = Int(x) & (0x7F >> n)
            for k in 1..<n { guard b[i + 4 + k] & 0xC0 == 0x80 else { return nil }; v = v << 6 | Int(b[i + 4 + k] & 63) }
        } else if x >= 0x80 { return nil }
        var e = i + 4 + n
        switch b[i + 2] >> 4 { case 6: e += 1; case 7: e += 2; default: break }
        switch b[i + 2] & 15 { case 12: e += 1; case 13, 14: e += 2; default: break }
        guard e < b.count else { return nil }
        var c: UInt8 = 0
        for k in i..<e { c = crc[Int(c ^ b[k])] }
        guard c == b[e] else { return nil }
        return b[i + 1] & 1 == 1 ? v : v * info.block
    }

    /// The frame holding `target`, found by narrowing in on it with `read(offset, count)`.
    static func locate(_ target: Int, _ info: Info, window: Int = 64 << 10, read: (Int, Int) async throws -> Data) async throws -> Frame? {
        var lo = Frame(offset: info.audioStart, sample: 0), hi = Frame(offset: info.length, sample: info.samples)
        let want = min(max(0, target), info.samples - 1)
        for _ in 0..<12 {
            if hi.sample - lo.sample <= info.block || hi.offset - lo.offset <= 16 { return lo }
            let share = Double(want - lo.sample) / Double(max(1, hi.sample - lo.sample))
            let guess = lo.offset + Int(share * Double(hi.offset - lo.offset)) - window / 2
            let at = max(lo.offset, min(guess, hi.offset - 1))
            let found = frames(try await read(at, min(window, info.length - at)), base: at, info)
            if found.isEmpty { return nil }
            for f in found { if f.sample <= want { if f.sample >= lo.sample { lo = f } } else if f.sample < hi.sample { hi = f; break } }
        }
        return nil
    }

    /// What goes in front of the file's tail: the stream's description, with what is left of it as its length.
    static func prefix(_ info: Info, from f: Frame) -> Data {
        var s = [UInt8](info.streamInfo)
        let left = info.samples - f.sample
        s[13] = s[13] & 0xF0 | UInt8(left >> 32 & 15)
        for k in 0..<4 { s[14 + k] = UInt8(left >> (24 - 8 * k) & 255) }
        // The checksum was of the whole sound.
        for k in 18..<34 { s[k] = 0 }
        return Data("fLaC".utf8) + Data([0x80, 0, 0, 34]) + Data(s)
    }
}

/// One remote FLAC: reads its description once, then makes a player item for any moment in it.
final class FlacSource: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let info: Flac.Info
    private let url: URL
    private let queue = DispatchQueue(label: "app.gluspot.ios.flac")
    private static let session = URLSession(configuration: .ephemeral)
    /// On `queue`: what each item's made-up address stands for, and the requests being answered.
    private var parts: [String: (prefix: Data, start: Int)] = [:]
    private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]

    private init(url: URL, info: Flac.Info) { self.url = url; self.info = info }

    static func open(_ url: URL) async -> FlacSource? {
        guard let first = try? await fetch(url, 0, 64 << 10) else { return nil }
        var head = first.data
        // Metadata can be large (a picture): only the block headers are read past the first bytes.
        for _ in 0..<8 {
            guard let more = Flac.missing(head), more < first.length else { break }
            if more > 16 << 20 { return nil }
            guard let d = try? await fetch(url, head.count, more + (4 << 10) - head.count) else { return nil }
            head += d.data
        }
        return Flac.info(head, length: first.length).map { FlacSource(url: url, info: $0) }
    }

    private static func fetch(_ url: URL, _ offset: Int, _ count: Int) async throws -> (data: Data, length: Int) {
        var r = URLRequest(url: url, timeoutInterval: 12)
        r.setValue("bytes=\(offset)-\(offset + count - 1)", forHTTPHeaderField: "Range")
        let (d, resp) = try await session.data(for: r)
        guard let h = resp as? HTTPURLResponse, h.statusCode == 206, let total = h.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last,
              let length = Int(total) else { throw URLError(.badServerResponse) }
        return (d, length)
    }

    /// An item that starts at the frame holding `ms`, and when that frame starts.
    func item(at ms: Int) async -> (item: AVPlayerItem, startMs: Int)? {
        let target = Int(Double(ms) * Double(info.rate) / 1000)
        guard let f = try? await Flac.locate(target, info, read: { try await Self.fetch(self.url, $0, $1).data }) else { return nil }
        let name = UUID().uuidString
        queue.sync {
            // What the item before this one was still fetching would only slow this one down.
            tasks.values.forEach { $0.cancel() }
            tasks = [:]
            parts = [name: (prefix: Flac.prefix(info, from: f), start: f.offset)]
        }
        guard let made = URL(string: "gluspot-flac://\(name)/a.flac") else { return nil }
        let asset = AVURLAsset(url: made)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return (AVPlayerItem(asset: asset), Int(Double(f.sample) * 1000 / Double(info.rate)))
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard let name = request.request.url?.host?.uppercased(), let part = parts[name] else { return false }
        let total = part.prefix.count + info.length - part.start
        if let c = request.contentInformationRequest {
            c.contentType = UTType("org.xiph.flac")?.identifier ?? "org.xiph.flac"
            c.contentLength = Int64(total)
            c.isByteRangeAccessSupported = true
        }
        guard let want = request.dataRequest else { request.finishLoading(); return true }
        let end = want.requestsAllDataToEndOfResource ? total : min(total, Int(want.requestedOffset) + want.requestedLength)
        let start = Int(want.requestedOffset), url = url
        let perSecond = Double(info.length) / (Double(info.samples) / Double(info.rate))
        tasks[ObjectIdentifier(request)] = Task { [weak self] in
            var at = start, sent = 0
            do {
                while at < end, !Task.isCancelled {
                    let piece: Data
                    if at < part.prefix.count { piece = part.prefix.subdata(in: at..<min(end, part.prefix.count)) }
                    else { piece = try await Self.fetch(url, part.start + at - part.prefix.count, min(512 << 10, end - at)).data }
                    if Task.isCancelled || piece.isEmpty { break }
                    want.respond(with: piece)
                    at += piece.count
                    sent += piece.count
                    // Well ahead of the music, the rest comes at a few times its speed instead of all at once.
                    if Double(sent) > perSecond * 40 { try await Task.sleep(for: .seconds(Double(piece.count) / (perSecond * 4))) }
                }
                if !Task.isCancelled { request.finishLoading() }
            } catch { if !Task.isCancelled { request.finishLoading(with: error) } }
            self?.queue.async { self?.tasks[ObjectIdentifier(request)] = nil }
        }
        return true
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel()
    }
}
