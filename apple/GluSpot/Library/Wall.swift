import Foundation

/// One cover of the album mosaic: song `index` at a grid cell, `span` cells wide and high.
struct MosaicTile: Equatable { var index: Int, col: Int, row: Int, span: Int }

struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(bitPattern: Int64(seed)) }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum Mosaic {
    /// Covers sized by plays (most first in `counts`), each in the first place it fits; holes are filled by
    /// going through the songs again, so it is one gapless picture.
    static func layout(_ counts: [Int], cols: Int, seed: Int) -> [MosaicTile] {
        guard !counts.isEmpty, cols > 0 else { return [] }
        let top = Float(max(1, counts.max() ?? 1))
        let spans = counts.enumerated().map { i, c in
            let share = Float(c) / top
            return cols >= 6 && i < 2 && share >= 0.5 ? 3 : cols >= 4 && i < cols * 2 && share >= 0.25 ? 2 : 1
        }
        var random = SeededRandom(seed)
        let order = counts.indices.shuffled(using: &random)
        var grid: [[Bool]] = [], tiles: [MosaicTile] = [], from = 0
        for i in order {
            let span = spans[i]
            // Rows full to the brim are never looked at again.
            while from < grid.count, !grid[from].contains(false) { from += 1 }
            var r = from, placed = false
            while !placed {
                for c in 0...(cols - span) where !(r..<(r + span)).contains(where: { y in y < grid.count && (c..<(c + span)).contains { grid[y][$0] } }) {
                    while grid.count < r + span { grid.append([Bool](repeating: false, count: cols)) }
                    for y in r..<(r + span) { for x in c..<(c + span) { grid[y][x] = true } }
                    tiles.append(MosaicTile(index: i, col: c, row: r, span: span))
                    placed = true
                    break
                }
                r += 1
            }
        }
        var k = 0
        for r in grid.indices { for c in 0..<cols where !grid[r][c] { tiles.append(MosaicTile(index: order[k % order.count], col: c, row: r, span: 1)); k += 1 } }
        return tiles
    }
}

/// One album on the wall: the songs of it that were listened to, most played first.
struct WallAlbum: Equatable, Identifiable {
    var songs: [PlayHistory.Entry]
    var count: Int { songs.reduce(0) { $0 + $1.count } }
    var top: Song { songs[0].song }
    var art: String { songs.first { !$0.song.artworkUrl.isEmpty }?.song.artworkUrl ?? "" }
    var id: String { top.id }

    private static let edition = Rx(#"(?i)\s*-\s*(single|ep)$"#)
    private static func albumKey(_ a: String) -> String { SourceMatch.norm(edition.replace(Hans.of(SourceMatch.coreTitle(a)), "")) }
    /// The picture itself, whatever size or host it is asked from.
    private static func artKey(_ url: String) -> String {
        let bare = url.components(separatedBy: "?")[0], path = bare.components(separatedBy: "://").last ?? ""
        return path.firstIndex(of: "/").map { String(path[path.index(after: $0)...]) } ?? path
    }

    /// Two songs share an album when their pictures are the same, or its name is and they have an artist in
    /// common. Chained: a song linking two groups joins them.
    static func gather(_ entries: [PlayHistory.Entry]) -> [WallAlbum] {
        var parent = Array(entries.indices), seen: [String: Int] = [:]
        func root(_ i: Int) -> Int { var x = i; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
        for (i, e) in entries.enumerated() {
            var keys: [String] = []
            let art = artKey(e.song.artworkUrl), album = albumKey(e.song.album)
            if !art.isEmpty { keys.append("art:" + art) }
            if !album.isEmpty {
                keys += e.song.artist.split(whereSeparator: { "/,、&".contains($0) }).map { SourceMatch.norm(Hans.of(String($0))) }.filter { !$0.isEmpty }.map { "album:\(album)|\($0)" }
            }
            for k in keys { if let first = seen[k] { parent[root(i)] = root(first) } else { seen[k] = i } }
        }
        var groups: [Int: [PlayHistory.Entry]] = [:], order: [Int] = []
        for i in entries.indices { let r = root(i); if groups[r] == nil { order.append(r) }; groups[r, default: []].append(entries[i]) }
        func down<T>(_ l: [T], _ by: (T) -> Int) -> [T] {
            l.enumerated().map { ($0.offset, by($0.element), $0.element) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.2)
        }
        return down(order.compactMap { groups[$0] }.map { WallAlbum(songs: down($0, \.count)) }, \.count)
    }
}

/// A cover placed on the endless wall, in cells.
struct WallTile: Equatable { var strip: Int, block: Int, n: Int, album: Int, col: Int, row: Int, span: Int
    struct Key: Hashable { var strip: Int, block: Int, n: Int }
    var key: Key { Key(strip: strip, block: block, n: n) }
}
/// A place on the wall grown to `cells` × `cells` about its own middle.
struct WallArea: Equatable { var col: Int, row: Int, cells: Int
    func has(_ x: Int, _ y: Int) -> Bool { x >= col && x < col + cells && y >= row && y < row + cells }
}
struct WallFill: Equatable { var col: Int, row: Int, album: Int }

/// The endless plane: vertical strips side by side without end, each a column of whole mosaics, every one
/// shuffled differently and made as it is first seen (Android WallPlane).
final class WallPlane {
    private struct Slot: Hashable { var strip: Int, i: Int }
    private let counts: [Int], seed: Int
    let cols: Int
    private var blocks: [Slot: (tiles: [MosaicTile], rows: Int)] = [:]

    init(_ counts: [Int], cols: Int, seed: Int) { self.counts = counts; self.cols = cols; self.seed = seed }

    private func block(_ strip: Int, _ i: Int) -> (tiles: [MosaicTile], rows: Int) {
        let s = Slot(strip: strip, i: i)
        if let b = blocks[s] { return b }
        let t = Mosaic.layout(counts, cols: cols, seed: seed &+ i &* 7919 &+ strip &* 104_729), b = (tiles: t, rows: t.map { $0.row + $0.span }.max() ?? 1)
        blocks[s] = b
        return b
    }

    /// The covers touching columns c0...c1 and rows r0...r1.
    func visible(_ c0: Int, _ r0: Int, _ c1: Int, _ r1: Int) -> [WallTile] {
        if counts.isEmpty { return [] }
        func floorDiv(_ a: Int) -> Int { Int((Double(a) / Double(cols)).rounded(.down)) }
        var out: [WallTile] = []
        for s in floorDiv(c0)...floorDiv(c1) {
            var i = 0, top = 0
            while top > r0 { i -= 1; top -= block(s, i).rows }
            while top <= r1 {
                let b = block(s, i)
                if top + b.rows > r0 {
                    for (n, t) in b.tiles.enumerated() {
                        let c = s * cols + t.col, r = top + t.row
                        if c <= c1, c + t.span > c0, r <= r1, r + t.span > r0 { out.append(WallTile(strip: s, block: i, n: n, album: t.index, col: c, row: r, span: t.span)) }
                    }
                }
                top += b.rows
                i += 1
            }
        }
        return out
    }

    static func area(_ t: WallTile, _ cells: Int) -> WallArea {
        let n = max(cells, t.span)
        return WallArea(col: t.col - (n - t.span) / 2, row: t.row - (n - t.span) / 2, cells: n)
    }

    /// What is left of neighbours partly under the grown place, laid again in whole one-cell covers.
    static func fills(_ a: WallArea, _ tiles: [WallTile], albums: Int) -> [WallFill] {
        var out: [WallFill] = []
        for t in tiles where t.span > 1 {
            let cells = (0..<t.span).flatMap { y in (0..<t.span).map { x in (x: t.col + x, y: t.row + y) } }
            let left = cells.filter { !a.has($0.x, $0.y) }
            if left.isEmpty || left.count == cells.count { continue }
            for (k, c) in left.enumerated() { out.append(WallFill(col: c.x, row: c.y, album: k == 0 ? t.album : (t.album + 7 * k + 3) % albums)) }
        }
        return out
    }
}
