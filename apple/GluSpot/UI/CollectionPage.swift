import SwiftUI

/// A list of songs under its cover (Android PlaylistPage): scrolling, the cover shrinks into the bar. A tap
/// plays a song now and leaves the queue; holding one starts choosing.
struct CollectionPage<Menu: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let title: String
    let cover: String
    let songs: [Song]?
    /// A GluSpot list's: songs can be taken out of it.
    var remove: (([Song]) -> Void)? = nil
    @ViewBuilder var menu: Menu
    @State private var adding: [Song]?
    @State private var dropping: [Song]?
    @State private var scroll = PageScroll()
    @State private var chosen: Set<Int>?

    var body: some View {
        GeometryReader { g in
            let inset = g.safeAreaInsets.top, w = min(g.size.width, 560)
            let big = min(300, max(120, min(w - 144, g.size.height * 0.42))), restY = inset + 8
            let dockY = max(0, inset - 49), travel = restY + 8 - dockY + big * 0.6
            let arts = distinct(songs ?? [])
            ZStack(alignment: .topLeading) {
                if arts.count >= 3 { StreamBand(arts: arts, height: restY + big + 40, scroll: scroll, travel: travel).transition(.opacity.animation(.easeInOut(duration: 1.2))) }
                ScrollView { list(big, g.size.height, inset, travel) }
                    .scrollTargetBehavior(HeaderSnap(travel: travel))
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in scroll.y = y }
                    .barsPage()
                CollectionBar(title: title, cover: cover, arts: arts, scroll: scroll, big: big, width: g.size.width, restY: restY + 8, dockY: dockY, travel: travel, inset: inset, choosing: chosen != nil)
                    .ignoresSafeArea(.container, edges: .top)
            }
            .overlay(alignment: .bottom) { if let c = chosen { actions(c) } }
        }
        .navigationTitle(chosen.map { "已选 \($0.count) 首" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(chosen != nil)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .sideSheet(item: Binding(get: { adding.map(SongBatch.init) }, set: { adding = $0?.songs })) { AddToListSheet(songs: $0.songs) }
        .confirmationDialog("从「\(title)」删除 \(dropping?.count ?? 0) 首？", isPresented: Binding(get: { dropping != nil }, set: { if !$0 { dropping = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) { if let d = dropping { remove?(d) }; dropping = nil }
        } message: { Text("从这个歌单里拿掉。是否同步到平台，按「歌单管理 → 同步权限」的设置。") }
        .toolbar {
            if let c = chosen, let songs {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { choose(nil) } }
                ToolbarItem(placement: .topBarTrailing) { Button(c.count == songs.count ? "全不选" : "全选") { choose(c.count == songs.count ? [] : Set(songs.indices)) } }
            } else { ToolbarItemGroup(placement: .topBarTrailing) { menu } }
        }
    }

    private func distinct(_ songs: [Song]) -> [String] {
        var seen: Set<String> = []
        return Array(songs.map(\.artworkUrl).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(42))
    }

    private func choose(_ c: Set<Int>?) { Haptics.tick(); withAnimation(.appleSmooth) { chosen = c } }

    private func list(_ big: CGFloat, _ height: CGFloat, _ inset: CGFloat, _ travel: CGFloat) -> some View {
        LazyVStack(spacing: 0) {
            Color.clear.frame(height: big + 16)
            Text(title).font(.system(size: 22, weight: .bold)).lineLimit(2).multilineTextAlignment(.center).padding(.top, 10).padding(.horizontal, 20)
            if let songs {
                let m = songs.reduce(0) { $0 + $1.durationMs } / 60_000
                Text("\(songs.count) 首 · " + (m >= 60 ? "\(m / 60) 小时 \(m % 60) 分钟" : "\(m) 分钟")).font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 4)
                if !songs.isEmpty {
                    HStack(spacing: 12) {
                        PlayPill(symbol: "play.fill", label: "播放", filled: true) { player.play(songs, at: 0) }
                        PlayPill(symbol: "shuffle", label: "随机播放", filled: false) { player.play(songs.shuffled(), at: 0) }
                    }
                    .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 10)
                }
                ForEach(Array(songs.enumerated()), id: \.offset) { i, song in row(i, song) }
                // However few songs there are, the header can fold all the way.
                Color.clear.frame(height: max(0, height + travel - (inset + big + 176 + 62 * CGFloat(songs.count) + 160)))
            } else { SkeletonRows(count: 8).padding(.top, 24) }
        }
    }

    private func row(_ i: Int, _ song: Song) -> some View {
        let playing = player.current?.id == song.id, ticked = chosen?.contains(i) == true
        return HStack(spacing: 12) {
            if chosen != nil {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle").font(.system(size: 22)).foregroundStyle(ticked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            Cover(url: song.artworkUrl, px: 150, radius: 8).frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).fontWeight(playing ? .semibold : .regular).lineLimit(1).foregroundStyle(playing ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                Text(song.artist).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if model.liked.contains(song.id) { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.tint) }
            Text(PlayerPage.time(song.durationMs)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
        .opacity(song.playable == false ? 0.45 : 1)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(ticked ? AnyShapeStyle(.tint.opacity(0.1)) : AnyShapeStyle(.clear))
        .contentShape(.rect)
        .onTapGesture {
            if let c = chosen { choose(c.symmetricDifference([i])) } else { Haptics.confirm(); player.playNow(song) }
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            if chosen == nil { Haptics.lift(); withAnimation(.appleSmooth) { chosen = [i] } } else { choose(chosen?.symmetricDifference([i])) }
        }
    }

    private func actions(_ c: Set<Int>) -> some View {
        let picked = c.sorted().compactMap { i in songs.flatMap { $0.indices.contains(i) ? $0[i] : nil } }
        return HStack(spacing: 4) {
            action("text.line.first.and.arrowtriangle.forward", "下一首播放") { for s in picked.reversed() { player.playNext(s) } }
            action("text.badge.plus", "加入歌单") { adding = picked }
            if remove != nil { action("trash", "删除", danger: true) { dropping = picked } }
        }
        .disabled(picked.isEmpty)
        .padding(6)
        .glassEffect(.regular, in: .capsule)
        .padding(.bottom, player.current == nil ? 100 : 172)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func action(_ symbol: String, _ label: String, danger: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.confirm(); run(); withAnimation(.appleSmooth) { chosen = nil } } label: {
            VStack(spacing: 2) { Image(systemName: symbol).font(.system(size: 20)); Text(label).font(.system(size: 11)) }
                .foregroundStyle(danger ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                .padding(.horizontal, 18).padding(.vertical, 8).contentShape(.rect)
        }
        .buttonStyle(CardPress())
    }
}

private struct StreamBand: View {
    let arts: [String]
    let height: CGFloat
    let scroll: PageScroll
    let travel: CGFloat
    var body: some View {
        let away = min(1, max(0, scroll.y / travel * 1.25))
        CoverStream(arts: arts, height: height).frame(height: height)
            .mask(LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.62), location: 0.35),
                                         .init(color: .black.opacity(0.3), location: 0.72), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .opacity(1 - away).offset(y: -height * 0.18 * away)
            .ignoresSafeArea(.container, edges: .top).allowsHitTesting(false)
    }
}

private struct CollectionBar: View {
    let title: String
    let cover: String
    let arts: [String]
    let scroll: PageScroll
    let big: CGFloat
    let width: CGFloat
    let restY: CGFloat
    let dockY: CGFloat
    let travel: CGFloat
    let inset: CGFloat
    let choosing: Bool

    var body: some View {
        let p = min(1, max(0, scroll.y / travel)), size = big + (34 - big) * p, x0 = (width - big) / 2
        ZStack(alignment: .topLeading) {
            BarGlass().frame(height: inset + 12).opacity(choosing ? 1 : min(1, max(0, (p - 0.55) / 0.45)))
            if !choosing {
                // It rides up with the list (never slower, so the title never runs into it) and stops in the bar.
                MainCover(own: cover, songs: arts, size: size, corner: 22 - 14 * p, spread: 1 - p * 1.6)
                    .offset(x: x0 + (76 - x0) * p, y: p < 1 ? max(dockY, restY - scroll.y) : dockY)
                Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1).frame(height: 34).padding(.leading, 120).padding(.trailing, 70)
                    .offset(y: dockY).opacity(min(1, max(0, (p - 0.75) / 0.25)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// An album; back returns to the artist.
struct AlbumPage: View {
    @Environment(AppModel.self) private var model
    let album: Album
    @State private var songs: [Song]?
    var body: some View {
        CollectionPage(title: album.name, cover: album.artworkUrl, songs: songs) { EmptyView() }
            .task { if songs == nil { do { songs = try await model.api.album(album.id) } catch { if !Task.isCancelled { songs = []; model.report(error) } } } }
    }
}
