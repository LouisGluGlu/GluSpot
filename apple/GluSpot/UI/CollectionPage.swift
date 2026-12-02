import SwiftUI

/// Behind a playlist's cover: its songs' covers drifting by in three rows, the middle one the other way
/// (Android CoverStream). Layers moved by Core Animation, so nothing is redrawn.
private struct CoverStream: UIViewRepresentable {
    let arts: [String]
    let height: CGFloat

    func makeUIView(context: Context) -> StreamView { StreamView(arts, height) }
    // The page's first layout can come before its size is known: the rows follow the height they are given.
    func updateUIView(_ v: StreamView, context: Context) { v.fit(height) }

    final class StreamView: UIView {
        private var rows: [CALayer] = []
        private let arts: [String]
        private var side: CGFloat = 0
        private let per: Int
        private let still = UIAccessibility.isReduceMotionEnabled
        private var job: Task<Void, Never>?
        /// Covers already loaded, by their place in `arts`, so a new size keeps them.
        private var loaded: [Int: CGImage] = [:]

        init(_ arts: [String], _ height: CGFloat) {
            self.arts = arts
            per = max(8, min(14, arts.count))
            super.init(frame: .zero)
            clipsToBounds = true
            isUserInteractionEnabled = false
            fit(height)
            // The list's own covers are asked for first.
            job = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(900))
                for (n, art) in arts.prefix(42).enumerated() {
                    if Task.isCancelled { return }
                    guard let u = Art.sized(art, 200), let (d, _) = try? await URLSession.shared.data(from: u),
                          let image = await UIImage(data: d)?.byPreparingForDisplay() else { continue }
                    self?.show(image, n)
                }
            }
            NotificationCenter.default.addObserver(self, selector: #selector(drift), name: UIApplication.willEnterForegroundNotification, object: nil)
        }
        required init?(coder: NSCoder) { nil }
        deinit { job?.cancel() }

        /// Lays the three rows out for `height`; covers already there come back at once.
        func fit(_ height: CGFloat) {
            let s = max(1, (height - 20) / 3)
            guard abs(s - side) > 0.5 else { return }
            side = s
            rows.forEach { $0.removeFromSuperlayer() }
            rows = []
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for r in 0..<3 {
                let row = CALayer()
                row.frame = CGRect(x: 0, y: CGFloat(r) * (side + 10), width: 0, height: side)
                // Three times over, so the end of one run is the start of the next.
                for i in 0..<(per * 3) {
                    let c = CALayer()
                    c.frame = CGRect(x: CGFloat(i) * (side + 10), y: 0, width: side, height: side)
                    c.cornerRadius = 14
                    c.cornerCurve = .continuous
                    c.masksToBounds = true
                    c.contentsGravity = .resizeAspectFill
                    let image = loaded[((i % per) * 3 + r) % arts.count]
                    c.contents = image
                    c.opacity = image == nil ? 0 : 1
                    row.addSublayer(c)
                }
                layer.addSublayer(row)
                rows.append(row)
            }
            CATransaction.commit()
            if window != nil { drift() }
        }

        private func show(_ image: UIImage, _ n: Int) {
            loaded[n] = image.cgImage
            for (r, row) in rows.enumerated() {
                for (i, c) in (row.sublayers ?? []).enumerated() where ((i % per) * 3 + r) % arts.count == n {
                    c.contents = image.cgImage
                    c.opacity = 1
                    let fade = CABasicAnimation(keyPath: "opacity"), grow = CABasicAnimation(keyPath: "transform.scale")
                    fade.fromValue = 0
                    grow.fromValue = 0.82
                    for a in [fade, grow] {
                        a.duration = 1.1
                        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                        c.add(a, forKey: a.keyPath)
                    }
                }
            }
        }

        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { drift() } else { rows.forEach { $0.removeAllAnimations() } } }

        @objc private func drift() {
            if still { return }
            let loop = (side + 10) * CGFloat(per)
            for (r, row) in rows.enumerated() {
                let a = CABasicAnimation(keyPath: "transform.translation.x"), shift = CGFloat(r) * 0.37 * (side + 10)
                a.fromValue = r == 1 ? -(loop + shift) : -shift
                a.toValue = r == 1 ? -shift : -(loop + shift)
                a.duration = Double(per) * 5.2
                a.repeatCount = .infinity
                row.add(a, forKey: "drift")
            }
        }
    }
}

/// A list's main picture: its cover with two of its songs' standing out behind it, or four songs' as one.
struct MainCover: View {
    let own: String
    let songs: [String]
    let size: CGFloat
    let corner: CGFloat
    let spread: CGFloat

    var body: some View {
        let s = min(1, max(0, spread))
        let rest = songs.filter { $0 != own }
        let behind = Array((own.isEmpty && rest.count > 4 ? Array(rest.dropFirst(4)) : rest).prefix(2))
        ZStack {
            ForEach(Array(behind.enumerated()).reversed(), id: \.offset) { i, art in
                let dir: CGFloat = i == 0 ? 1 : -1
                Cover(url: art, px: 400, radius: corner).frame(width: size, height: size).scaleEffect(0.86)
                    .rotationEffect(.degrees(dir * 8 * s)).offset(x: dir * size * 0.17 * s, y: -size * 0.015 * s)
                    .opacity(min(1, s * 3)).shadow(color: .black.opacity(0.25 * s), radius: 10, y: 4)
            }
            Group {
                if !own.isEmpty || songs.count < 4 { Cover(url: own.isEmpty ? songs.first ?? "" : own, px: 600, radius: corner) }
                else {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) { Cover(url: songs[0], radius: 0); Cover(url: songs[1], radius: 0) }
                        HStack(spacing: 0) { Cover(url: songs[2], radius: 0); Cover(url: songs[3], radius: 0) }
                    }
                    .clipShape(.rect(cornerRadius: corner, style: .continuous))
                }
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.12 + 0.2 * s), radius: 4 + 14 * s, y: 2 + 6 * s)
        }
        .frame(width: size, height: size)
    }
}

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
