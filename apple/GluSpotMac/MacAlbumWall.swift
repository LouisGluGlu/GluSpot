import SwiftUI

/// 专辑块: albums from the play history as one gapless mosaic, the most played larger (Android Mosaic).
/// While the history is short the queue's covers fill in; with fewer than four different covers they are
/// shown side by side instead of repeating one. Hover names the album; click plays its most played song.
struct MacAlbumWall: View {
    @Environment(Player.self) private var player
    let cols: Int
    @State private var hovered: Int?

    var body: some View {
        let albums = Self.albums(player)
        GeometryReader { g in
            if albums.count < 4 {
                VStack(spacing: 18) {
                    HStack(spacing: 18) {
                        ForEach(Array(albums.enumerated()), id: \.offset) { i, a in tile(a, i, side: min(220, g.size.width / 4)) }
                    }
                    Text("多听几首，这里会拼成专辑墙").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let cell = g.size.width / CGFloat(cols)
                let tiles = Mosaic.layout(albums.map(\.count), cols: cols, seed: albums.count)
                let rows = (tiles.map { $0.row + $0.span }.max() ?? 0)
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(tiles.enumerated()), id: \.offset) { k, t in
                            tile(albums[t.index], k, side: cell * CGFloat(t.span), radius: 0)
                                .offset(x: cell * CGFloat(t.col), y: cell * CGFloat(t.row))
                        }
                    }
                    .frame(width: g.size.width, height: cell * CGFloat(rows), alignment: .topLeading)
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func tile(_ a: WallAlbum, _ k: Int, side: CGFloat, radius: CGFloat = 14) -> some View {
        CoverImage(url: a.art, px: side > 300 ? 600 : 300, radius: radius)
            .frame(width: side, height: side)
            .overlay(alignment: .bottomLeading) {
                if hovered == k {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.top.title).font(.callout.weight(.semibold)).lineLimit(1)
                        Text("\(a.top.artist) · 播放 \(a.count) 次").font(.caption).lineLimit(1).opacity(0.85)
                    }
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                }
            }
            .brightness(hovered == k ? 0.05 : 0)
            .contentShape(.rect)
            .onHover { if $0 { hovered = k } else if hovered == k { hovered = nil } }
            .onTapGesture { player.playNow(a.top) }
            .help("\(a.top.title) · \(a.top.artist)")
    }

    /// History albums first; the queue's songs added (once each) until there are enough to tile.
    static func albums(_ player: Player) -> [WallAlbum] {
        var entries = player.history.entries
        if WallAlbum.gather(entries).count < 24 {
            let known = Set(entries.map(\.song.id))
            for s in player.queue.prefix(48) where !known.contains(s.id) {
                entries.append(PlayHistory.Entry(song: s, playedAt: .distantPast, count: 1, firstAt: .distantPast))
            }
        }
        return WallAlbum.gather(entries.filter { !$0.song.artworkUrl.isEmpty })
    }
}
