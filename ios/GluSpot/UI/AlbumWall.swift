import AVFoundation
import SwiftUI

/// 专辑块 over the whole screen: a wall of covers that goes on in every direction. The playing album is a
/// grown block of it. Pinching in carries that block (or the one in the middle) to the full width, where
/// its page opens; pinching out shows more of the wall.
struct AlbumWallPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(Bars.self) private var bars
    @State private var albums: [WallAlbum]?
    @State private var opened: WallAlbum?

    var body: some View {
        ZStack {
            Color.black
            if let albums, !albums.isEmpty {
                Wall(albums: albums, current: player.current, playing: player.playing, video: model.motionCover, covered: model.playerUp || opened != nil,
                     tap: { a, i in
                         Haptics.confirm()
                         // Plays and stays here.
                         if a.songs.count > 1 { withAnimation(.appleBouncy) { opened = a } } else { player.play(albums.map(\.top), at: i) }
                     },
                     enter: { a, i in
                         Haptics.threshold()
                         if a.songs.contains(where: { $0.song.id == player.current?.id }) { player.resume() }
                         else if a.songs.count > 1 { player.play(a.songs.map(\.song), at: 0) } else { player.play(albums.map(\.top), at: i) }
                         model.wantsPlayer = true
                     },
                     scrolled: { bars.scrolled($0, atEnd: false) })
            }
            if let a = opened {
                Color.black.opacity(0.55).transition(.opacity).onTapGesture { withAnimation(.appleSnappy) { opened = nil } }
                GeometryReader { g in panel(a, g.size).frame(maxWidth: .infinity, maxHeight: .infinity) }.transition(.scale(scale: 0.82).combined(with: .opacity))
            }
        }
        .ignoresSafeArea()
        .onAppear { model.wallUp = true }
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .task(id: player.history.entries.first?.id) {
            // The wall is made afresh only when a new song joined.
            let entries = player.history.entries
            let made = await Task.detached { Array(WallAlbum.gather(entries).prefix(300)) }.value
            if albums?.map(\.songs.count).reduce(0, +) != made.map(\.songs.count).reduce(0, +) { albums = made }
        }
        .onDisappear { model.wallUp = false; bars.settle(0) }
    }

    /// Clear of the status bar above and the bars below (Android): in landscape the bars are one row.
    private func panel(_ a: WallAlbum, _ size: CGSize) -> some View {
        let wide = size.width > size.height, bottom: CGFloat = wide ? 92 : 100
        let high = max(140, size.height - bottom - 48), cover = min(size.width * (wide ? 0.34 : 0.36), high - 32 - 70, 280)
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Cover(url: a.art, px: 500, radius: 16).aspectRatio(1, contentMode: .fit)
                Text(a.top.album).font(.system(size: 15, weight: .bold)).lineLimit(2).padding(.top, 6)
                Text("\(a.songs.count) 首 · \(a.count) 次").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(width: cover)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(a.songs.enumerated()), id: \.element.id) { i, e in
                        let on = e.song.id == player.current?.id
                        Button { Haptics.confirm(); player.play(a.songs.map(\.song), at: i) } label: {
                            HStack {
                                Text(e.song.title).font(.system(size: 15, weight: on ? .semibold : .regular)).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)).lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Text("\(e.count) 次").font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 9)
                            .background(on ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(420, high - 28))
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: 720)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.top, 36)
        .padding(.bottom, bottom)
    }
}

private struct Wall: UIViewRepresentable {
    let albums: [WallAlbum]
    let current: Song?
    let playing: Bool
    let video: (Song) async -> URL?
    let covered: Bool
    let tap: (WallAlbum, Int) -> Void
    let enter: (WallAlbum, Int) -> Void
    let scrolled: (CGFloat) -> Void

    func makeUIView(context: Context) -> WallView { WallView(albums) }
    func updateUIView(_ v: WallView, context: Context) {
        v.tap = tap
        v.enter = enter
        v.scrolled = scrolled
        v.video = video
        v.set(albums)
        v.covered = covered
        v.now(current, playing)
    }
    static func dismantleUIView(_ v: WallView, coordinator: ()) { v.stop() }
}

/// Covers are layers on one world layer: moving it redraws nothing.
@MainActor
private final class WallView: UIView, UIGestureRecognizerDelegate {
    /// A spring with no overshoot (Android's ratio 1, stiffness 110), stepped exactly.
    private struct Spring {
        var x: CGFloat, v: CGFloat = 0, to: CGFloat
        private static let w = CGFloat(110).squareRoot()
        mutating func step(_ dt: CGFloat) {
            let a = x - to, b = v + Self.w * a, e = exp(-Self.w * dt)
            x = to + (a + b * dt) * e
            v = (b - Self.w * (a + b * dt)) * e
        }
        mutating func snap(_ n: CGFloat) { x = n; v = 0; to = n }
        func still(_ eps: CGFloat) -> Bool { abs(x - to) < eps && abs(v) < eps * 20 }
    }
    private final class Riser {
        let tile: WallTile, area: WallArea
        var g = Spring(x: 0, to: 0)
        /// The fingers lead it.
        var led = false
        let box = CALayer(), shade = CAGradientLayer(), title = CATextLayer(), artist = CATextLayer()
        var fills: [(WallFill, CALayer)] = []
        var screen: AVPlayerLayer?
        var loop: NSObjectProtocol?
        init(_ t: WallTile, _ a: WallArea) { tile = t; area = a }
    }
    private struct Place: Hashable { var album: Int, px: Int }

    var tap: (WallAlbum, Int) -> Void = { _, _ in }
    var enter: (WallAlbum, Int) -> Void = { _, _ in }
    var scrolled: (CGFloat) -> Void = { _ in }
    var video: (Song) async -> URL? = { _ in nil }
    var covered = false { didSet { if oldValue, !covered, zoom.x > 1 { zoom.to = 1; wake() }; risers.forEach { covered ? $0.screen?.player?.pause() : $0.screen?.player?.play() } } }

    private var albums: [WallAlbum]
    private let seed = Int(Date().timeIntervalSince1970)
    private var plane = WallPlane([], cols: 6, seed: 0)
    private var cell: CGFloat = 60, cells = 4, limit: CGFloat = 1.5
    private let world = CALayer()
    private var shown: [WallTile.Key: (tile: WallTile, layer: CALayer, shade: CALayer)] = [:]
    private var risers: [Riser] = []
    private var eyeX = Spring(x: 0, to: 0), eyeY = Spring(x: 0, to: 0), zoom = Spring(x: 1, to: 1)
    private var fling = CGPoint.zero
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var laid = CGSize.zero
    private var seen = CGRect.null
    private var song: Song?
    private var playing = false
    private var touching = false
    private static let images: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 80 << 20; return c }()
    private var loading: Set<String> = []

    init(_ a: [WallAlbum]) {
        albums = a
        super.init(frame: .zero)
        clipsToBounds = true
        backgroundColor = .black
        world.anchorPoint = .zero
        layer.addSublayer(world)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned)), pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
        pan.maximumNumberOfTouches = 1
        let t = UITapGestureRecognizer(target: self, action: #selector(tapped))
        for g in [pan, pinch, t] { g.delegate = self; addGestureRecognizer(g) }
    }
    required init?(coder: NSCoder) { nil }

    func stop() { link?.invalidate(); link = nil; risers.forEach(close) }

    func set(_ a: [WallAlbum]) {
        guard a != albums else { return }
        albums = a
        rebuild()
    }

    override func layoutSubviews() { super.layoutSubviews(); if bounds.size != laid, bounds.width > 0 { laid = bounds.size; rebuild() } }

    private func rebuild() {
        guard bounds.width > 0 else { return }
        let cols = min(14, max(4, Int(bounds.width / 56))), shorter = min(bounds.width, bounds.height)
        cell = (bounds.width / CGFloat(cols)).rounded(.up)
        cells = min(5, max(3, Int((shorter * 0.5 / cell).rounded())))
        limit = min(1.6, max(1.25, shorter * 0.84 / (CGFloat(cells) * cell)))
        plane = WallPlane(albums.map(\.count), cols: cols, seed: seed)
        shown.values.forEach { $0.layer.removeFromSuperlayer() }
        shown = [:]
        risers.forEach(close)
        risers = []
        seen = .null
        follow()
        place()
        wake()
    }

    // MARK: what plays

    private var mine: Int? { song.flatMap { s in albums.firstIndex { $0.songs.contains { $0.song.id == s.id } } } }

    func now(_ s: Song?, _ on: Bool) {
        let changed = s?.id != song?.id
        song = s
        playing = on
        if changed { follow() }
    }

    private func mid(_ t: WallTile) -> CGPoint {
        let a = WallPlane.area(t, cells)
        return CGPoint(x: (CGFloat(a.col) + CGFloat(a.cells) / 2) * cell, y: (CGFloat(a.row) + CGFloat(a.cells) / 2) * cell)
    }

    private func nearest(_ album: Int) -> WallTile? {
        let cx = Int((eyeX.x / cell).rounded(.down)), cy = Int((eyeY.x / cell).rounded(.down))
        func far(_ t: WallTile) -> CGFloat { let m = mid(t); return hypot(m.x - eyeX.x, m.y - eyeY.x) }
        for reach in [8, 16, 40, 90] {
            if let t = plane.visible(cx - reach, cy - reach, cx + reach, cy + reach).filter({ $0.album == album }).min(by: { far($0) < far($1) }) { return t }
        }
        return nil
    }

    /// The playing album's place grows, the old one closes, and the wall comes to it (never under a finger).
    private func follow() {
        guard laid.width > 0 else { return }
        guard let m = mine else { raise(nil); return }
        let t = risers.first { $0.tile.album == m && $0.g.x > 0.3 }?.tile ?? nearest(m)
        raise(t)
        if let t, !touching { let c = mid(t); eyeX.to = c.x; eyeY.to = c.y; fling = .zero }
        wake()
    }

    @discardableResult private func raise(_ t: WallTile?, led: Bool = false) -> Riser? {
        for r in risers where r.tile.key != t?.key { r.led = false; r.g.to = 0 }
        guard let t else { wake(); return nil }
        let r = risers.first { $0.tile.key == t.key } ?? make(t)
        r.led = led
        if !led { r.g.to = 1 }
        wake()
        return r
    }

    private func make(_ t: WallTile) -> Riser {
        let r = Riser(t, WallPlane.area(t, cells)), side = cell * CGFloat(r.area.cells)
        for f in WallPlane.fills(r.area, plane.visible(r.area.col, r.area.row, r.area.col + r.area.cells - 1, r.area.row + r.area.cells - 1), albums: albums.count) {
            let l = cover(f.album, 150)
            l.frame = CGRect(x: CGFloat(f.col) * cell, y: CGFloat(f.row) * cell, width: cell, height: cell)
            l.zPosition = 1
            world.addSublayer(l)
            r.fills.append((f, l))
        }
        r.box.anchorPoint = .zero
        r.box.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        r.box.zPosition = 2
        r.box.masksToBounds = true
        r.box.contentsGravity = .resizeAspectFill
        fill(r.box, t.album, 600)
        r.shade.frame = r.box.bounds
        r.shade.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.66).cgColor]
        r.shade.locations = [0.62, 1]
        let e = albums[t.album].songs.first { $0.song.id == song?.id }?.song ?? albums[t.album].top
        for (l, text, size, weight, y, alpha) in [(r.title, e.title, 16.0, UIFont.Weight.bold, side - 50, 1.0), (r.artist, e.artist, 12.0, .regular, side - 28, 0.75)] {
            l.string = text
            l.font = UIFont.systemFont(ofSize: size, weight: weight)
            l.fontSize = size
            l.foregroundColor = UIColor.white.withAlphaComponent(alpha).cgColor
            l.truncationMode = .end
            // The block is drawn larger under a pinch.
            l.contentsScale = traitCollection.displayScale * 1.5
            l.frame = CGRect(x: 12, y: y, width: side - 24, height: size * 1.4)
            r.shade.addSublayer(l)
        }
        r.box.addSublayer(r.shade)
        world.addSublayer(r.box)
        risers.append(r)
        // A moving cover plays in the playing album's block.
        if t.album == mine, let s = song, !UIAccessibility.isReduceMotionEnabled {
            Task { [weak self, weak r] in
                guard let url = await self?.video(s), let self, let r, self.risers.contains(where: { $0 === r }), r.screen == nil else { return }
                let p = AVPlayer(url: url), l = AVPlayerLayer(player: p)
                p.isMuted = true
                p.preventsDisplaySleepDuringVideoPlayback = false
                l.videoGravity = .resizeAspectFill
                l.frame = r.box.bounds
                r.box.insertSublayer(l, below: r.shade)
                r.screen = l
                r.loop = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: p.currentItem, queue: .main) { [weak p] _ in
                    Task { @MainActor in await p?.seek(to: .zero); p?.play() }
                }
                if !self.covered { p.play() }
            }
        }
        return r
    }

    private func close(_ r: Riser) {
        r.box.removeFromSuperlayer()
        r.fills.forEach { $0.1.removeFromSuperlayer() }
        r.screen?.player?.replaceCurrentItem(with: nil)
        if let o = r.loop { NotificationCenter.default.removeObserver(o) }
    }

    // MARK: covers

    private func cover(_ album: Int, _ px: Int) -> CALayer {
        let l = CALayer()
        l.contentsGravity = .resizeAspectFill
        l.masksToBounds = true
        l.isOpaque = true
        l.backgroundColor = UIColor(white: 0.13, alpha: 1).cgColor
        fill(l, album, px)
        return l
    }

    private func fill(_ l: CALayer, _ album: Int, _ px: Int) {
        guard albums.indices.contains(album), let url = Art.sized(albums[album].art, px) else { return }
        let key = url.absoluteString as NSString
        if let i = Self.images.object(forKey: key) { l.contents = i.cgImage; return }
        Task { [weak l] in
            guard let (d, _) = try? await URLSession.shared.data(from: url), l != nil,
                  let i = await UIImage(data: d)?.byPreparingThumbnail(ofSize: CGSize(width: px, height: px)) else { return }
            Self.images.setObject(i, forKey: key, cost: px * px * 4)
            guard let l else { return }
            l.contents = i.cgImage
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0
            a.duration = 0.3
            l.add(a, forKey: "in")
        }
    }

    // MARK: motion

    private func wake() {
        guard link == nil else { return }
        last = 0
        let l = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    /// The link holds this, not the view.
    private final class Ticker: NSObject {
        weak var view: WallView?
        init(_ v: WallView) { view = v }
        @MainActor @objc func tick(_ l: CADisplayLink) { if let view { view.step(l) } else { l.invalidate() } }
    }

    private func step(_ l: CADisplayLink) {
        let dt = last == 0 ? 1 / 120 : min(0.05, l.timestamp - last)
        last = l.timestamp
        if !touching {
            if fling != .zero {
                let k = pow(0.998, dt * 1000)
                let move = CGPoint(x: fling.x * dt, y: fling.y * dt)
                eyeX.snap(eyeX.x - move.x / zoom.x)
                eyeY.snap(eyeY.x - move.y / zoom.x)
                scrolled(-move.y)
                fling = CGPoint(x: fling.x * k, y: fling.y * k)
                if hypot(fling.x, fling.y) < 8 { fling = .zero }
            } else { eyeX.step(dt); eyeY.step(dt) }
            zoom.step(dt)
        }
        for r in risers where !r.led { r.g.step(dt) }
        for r in risers where !r.led && r.g.to == 0 && r.g.x < 0.01 { close(r) }
        risers.removeAll { !$0.led && $0.g.to == 0 && $0.g.x < 0.01 }
        place()
        let rest = !touching && fling == .zero && eyeX.still(0.3) && eyeY.still(0.3) && zoom.still(0.001) && risers.allSatisfy { !$0.led && $0.g.still(0.002) }
        if rest { link?.invalidate(); link = nil }
    }

    private func place() {
        guard laid.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let z = zoom.x, hw = bounds.width / z / 2, hh = bounds.height / z / 2
        world.setAffineTransform(CGAffineTransform(a: z, b: 0, c: 0, d: z, tx: bounds.width / 2 - eyeX.x * z, ty: bounds.height / 2 - eyeY.x * z))
        func f(_ v: CGFloat) -> Int { Int((v / cell).rounded(.down)) }
        let view = CGRect(x: f(eyeX.x - hw), y: f(eyeY.x - hh), width: f(eyeX.x + hw), height: f(eyeY.x + hh))
        let dark = Float(0.28 * (risers.map(\.g.x).max() ?? 0))
        if view != seen {
            seen = view
            let tiles = plane.visible(Int(view.minX) - 1, Int(view.minY) - 1, Int(view.size.width) + 1, Int(view.size.height) + 1)
            let keys = Set(tiles.map(\.key))
            for (k, s) in shown where !keys.contains(k) { s.layer.removeFromSuperlayer(); shown[k] = nil }
            for t in tiles where shown[t.key] == nil && albums.indices.contains(t.album) {
                let l = cover(t.album, t.span > 1 ? 400 : 150)
                l.frame = CGRect(x: CGFloat(t.col) * cell, y: CGFloat(t.row) * cell, width: cell * CGFloat(t.span), height: cell * CGFloat(t.span))
                let s = CALayer()
                s.frame = l.bounds
                s.backgroundColor = UIColor.black.cgColor
                l.addSublayer(s)
                world.addSublayer(l)
                shown[t.key] = (t, l, s)
            }
        }
        for s in shown.values where s.shade.opacity != dark { s.shade.opacity = dark }
        for r in risers {
            let g = min(1, max(0, r.g.x)), small = CGFloat(r.tile.span) / CGFloat(r.area.cells), k = small + (1 - small) * g
            r.box.position = CGPoint(x: (CGFloat(r.area.col) + CGFloat(r.tile.col - r.area.col) * (1 - g)) * cell, y: (CGFloat(r.area.row) + CGFloat(r.tile.row - r.area.row) * (1 - g)) * cell)
            r.box.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
            r.shade.opacity = Float(min(1, max(0, (g - 0.55) / 0.45)))
            for x in r.fills { x.1.opacity = Float(g) }
        }
        CATransaction.commit()
    }

    // MARK: fingers

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { o.view === self && !(g is UITapGestureRecognizer) }

    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
        super.touchesBegan(t, with: e)
        // A touch holds the wall still.
        fling = .zero
        eyeX.snap(eyeX.x)
        eyeY.snap(eyeY.x)
    }

    private var pinchOn = false
    private var afterPinch = false

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        switch g.state {
        case .began:
            touching = true
            fling = .zero
            afterPinch = pinchOn
            g.setTranslation(.zero, in: self)
        case .changed:
            let d = g.translation(in: self)
            g.setTranslation(.zero, in: self)
            if pinchOn { afterPinch = true }
            if afterPinch { return }
            eyeX.snap(eyeX.x - d.x / zoom.x)
            eyeY.snap(eyeY.x - d.y / zoom.x)
            scrolled(-d.y)
        default:
            touching = pinchOn
            if !afterPinch, g.state == .ended { fling = g.velocity(in: self) }
            bars()
        }
        wake()
    }
    private func bars() { if hypot(fling.x, fling.y) < 60 { fling = .zero } }

    private var z0: CGFloat = 1, from = CGPoint.zero, spot = CGPoint.zero
    private var goal: Riser?
    private var fired = false

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began:
            pinchOn = true
            touching = true
            fired = false
            goal = nil
            z0 = zoom.x
            fling = .zero
            spot = g.location(in: self)
            from = CGPoint(x: eyeX.x, y: eyeY.x)
        case .changed:
            if fired { return }
            let z2 = min(limit, max(0.65, z0 * g.scale)), z = zoom.x, p = CGPoint(x: eyeX.x, y: eyeY.x)
            if z2 > 1, goal == nil {
                from = p
                var t: WallTile?
                if playing, let m = mine {
                    t = risers.first { r in r.tile.album == m && hypot(mid(r.tile).x - p.x, mid(r.tile).y - p.y) < max(bounds.width, bounds.height) }?.tile ?? nearest(m)
                } else { let x = Int((p.x / cell).rounded(.down)), y = Int((p.y / cell).rounded(.down)); t = plane.visible(x, y, x, y).first }
                goal = raise(t, led: true)
            }
            if z2 > 1, let goal {
                // One parameter carries it all: the zoom, the block's growth and its way to the middle.
                let q = min(1, max(0, (z2 - 1) / (limit - 1))), e = q * q * (3 - 2 * q), m = mid(goal.tile)
                eyeX.snap(from.x + (m.x - from.x) * e)
                eyeY.snap(from.y + (m.y - from.y) * e)
                goal.g.snap(max(goal.g.x, e))
            } else if g.numberOfTouches > 1 {
                // Below rest: what is under the fingers stays under them.
                let at = g.location(in: self), c = CGPoint(x: at.x - bounds.midX, y: at.y - bounds.midY)
                eyeX.snap(p.x + c.x / z - c.x / z2 - (at.x - spot.x) / z2)
                eyeY.snap(p.y + c.y / z - c.y / z2 - (at.y - spot.y) / z2)
                spot = at
            }
            zoom.snap(z2)
            if z2 >= limit - 0.001, let goal {
                fired = true
                if albums.indices.contains(goal.tile.album) {
                    let i = playing ? mine ?? goal.tile.album : goal.tile.album
                    enter(albums[i], i)
                }
            }
        default:
            pinchOn = false
            touching = false
            let g = goal
            goal = nil
            g?.led = false
            if fired { g?.g.to = 1; zoom.to = limit; break }
            if g != nil || zoom.x > 1 {
                // Let go early: back to where it was, together.
                zoom.to = 1
                eyeX.to = from.x
                eyeY.to = from.y
                if let m = mine { raise(risers.first { $0.tile.album == m }?.tile ?? nearest(m)) } else { raise(nil) }
            }
        }
        wake()
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self), x = Int(((eyeX.x + (p.x - bounds.midX) / zoom.x) / cell).rounded(.down)), y = Int(((eyeY.x + (p.y - bounds.midY) / zoom.x) / cell).rounded(.down))
        let up = risers.filter { $0.g.x > 0.5 }
        let album = up.first { $0.area.has(x, y) }?.tile.album ?? up.lazy.flatMap(\.fills).first { $0.0.col == x && $0.0.row == y }?.0.album ?? plane.visible(x, y, x, y).first?.album
        if let album, albums.indices.contains(album) { tap(albums[album], album) }
    }
}

/// A video playing silently in a loop over the still cover, fading in on its first frame.
struct LoopVideo: UIViewRepresentable {
    let url: URL
    let playing: Bool

    final class Box: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        let player = AVQueuePlayer()
        var looper: AVPlayerLooper?
        private var ready: NSKeyValueObservation?
        init(_ url: URL) {
            super.init(frame: .zero)
            alpha = 0
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            guard let l = layer as? AVPlayerLayer else { return }
            l.player = player
            l.videoGravity = .resizeAspectFill
            ready = l.observe(\.isReadyForDisplay) { [weak self] l, _ in
                let on = l.isReadyForDisplay
                Task { @MainActor [weak self] in if on { UIView.animate(withDuration: 0.7) { self?.alpha = 1 } } }
            }
        }
        required init?(coder: NSCoder) { nil }
    }
    func makeUIView(context: Context) -> Box { Box(url) }
    func updateUIView(_ v: Box, context: Context) { playing ? v.player.play() : v.player.pause() }
    static func dismantleUIView(_ v: Box, coordinator: ()) { v.looper?.disableLooping(); v.player.pause(); v.player.removeAllItems() }
}
