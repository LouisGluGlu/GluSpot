import AppKit
import ImageIO
import SwiftUI

/// 专辑块 (desktop spec § Layouts): the current queue's albums as one endless mosaic, the playing album's
/// place grown large with its neighbours filled in around it. The phone's `WallView` on AppKit: covers
/// are layers on one world layer, moved by springs, so panning redraws nothing.
///
/// - A mouse drag pans, without bounds, and carries on with the flick.
/// - A click on the playing album leaves for the player page; a click on another changes the song.
/// - A pinch, or a mouse-wheel turn either way, pushes in on the playing album and leaves for the player
///   page. Trackpad two-finger scrolling does nothing here: only the mouse drag moves the wall.
struct MacAlbumWall: NSViewRepresentable {
    let albums: [WallAlbum]
    let current: Song?
    /// How it comes in: from the cover shrinking (start close in) or growing (start further in).
    let entry: WallEntry
    let tap: (WallAlbum) -> Void
    let leave: () -> Void

    func makeNSView(context: Context) -> MacWallView { MacWallView(albums, entry: entry) }
    func updateNSView(_ v: MacWallView, context: Context) {
        v.tap = tap
        v.leave = leave
        v.set(albums)
        v.now(current)
    }
    static func dismantleNSView(_ v: MacWallView, coordinator: ()) { v.stop() }

    /// One album per tile; a song's plays make its album larger, a song not yet played counts once.
    static func albums(_ player: Player) -> [WallAlbum] {
        let plays = Dictionary(player.history.entries.map { ($0.song.id, $0.count) }, uniquingKeysWith: max)
        var seen = Set<String>()
        let entries = player.queue.filter { !$0.artworkUrl.isEmpty && seen.insert($0.id).inserted }
            .map { PlayHistory.Entry(song: $0, playedAt: .distantPast, count: plays[$0.id] ?? 1, firstAt: .distantPast) }
        return WallAlbum.gather(entries)
    }
}

enum WallEntry { case button, shrink, grow }

@MainActor
final class MacWallView: NSView {
    /// A spring with no overshoot (Android's ratio 1, stiffness 110), stepped exactly.
    private struct Spring {
        var x: CGFloat, v: CGFloat = 0, to: CGFloat
        var w = CGFloat(110).squareRoot()
        mutating func step(_ dt: CGFloat) {
            let a = x - to, b = v + w * a, e = exp(-w * dt)
            x = to + (a + b * dt) * e
            v = (b - w * (a + b * dt)) * e
        }
        mutating func snap(_ n: CGFloat) { x = n; v = 0; to = n }
        func still(_ eps: CGFloat) -> Bool { abs(x - to) < eps && abs(v) < eps * 20 }
    }
    /// A spring that overshoots a little: the zoom settling into the wall.
    private struct Bouncy {
        var x: CGFloat, v: CGFloat = 0, to: CGFloat
        mutating func step(_ dt: CGFloat) {
            // Stiffness 170, damping ratio 0.55.
            let k: CGFloat = 170, c = 2 * 0.55 * k.squareRoot()
            var t = dt
            while t > 0 { let h = min(t, 1 / 240); v += (-k * (x - to) - c * v) * h; x += v * h; t -= h }
        }
        mutating func snap(_ n: CGFloat) { x = n; v = 0; to = n }
        func still(_ eps: CGFloat) -> Bool { abs(x - to) < eps && abs(v) < eps * 20 }
    }
    private final class Riser {
        let tile: WallTile, area: WallArea
        var g = Spring(x: 0, to: 0)
        let box = CALayer(), shade = CAGradientLayer(), title = CATextLayer(), artist = CATextLayer()
        var fills: [(WallFill, CALayer)] = []
        init(_ t: WallTile, _ a: WallArea) { tile = t; area = a }
    }

    var tap: (WallAlbum) -> Void = { _ in }
    var leave: () -> Void = {}

    private var albums: [WallAlbum]
    private let entry: WallEntry
    private let seed = Int(Date().timeIntervalSince1970)
    private var plane = WallPlane([], cols: 6, seed: 0)
    private var cell: CGFloat = 60, cells = 4, limit: CGFloat = 1.5
    private let world = CALayer()
    private var shown: [WallTile.Key: (tile: WallTile, layer: CALayer, shade: CALayer)] = [:]
    private var risers: [Riser] = []
    private var eyeX = Spring(x: 0, to: 0), eyeY = Spring(x: 0, to: 0), zoom = Bouncy(x: 1, to: 1)
    private var fling = CGPoint.zero
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var laid = CGSize.zero
    private var seen = CGRect.null
    private var song: Song?
    private var dragging = false
    private var moved: CGFloat = 0
    private var lastDrag: (p: CGPoint, t: TimeInterval)?
    /// Leaving: the zoom pushes in on the playing album, then the page takes over.
    private var leaving = false
    private var entered = false
    private static let images: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.totalCostLimit = 80 << 20; return c }()

    init(_ a: [WallAlbum], entry: WallEntry) {
        albums = a
        self.entry = entry
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        world.anchorPoint = .zero
        layer?.addSublayer(world)
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func stop() { link?.invalidate(); link = nil; risers.forEach(close) }

    func set(_ a: [WallAlbum]) {
        guard a != albums else { return }
        albums = a
        rebuild()
    }

    override func layout() { super.layout(); if bounds.size != laid, bounds.width > 0 { laid = bounds.size; rebuild() } }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    private func rebuild() {
        guard bounds.width > 0 else { return }
        let cols = min(16, max(4, Int(bounds.width / 96))), shorter = min(bounds.width, bounds.height)
        cell = (bounds.width / CGFloat(cols)).rounded(.up)
        cells = min(5, max(3, Int((shorter * 0.5 / cell).rounded())))
        limit = min(1.6, max(1.25, shorter * 0.84 / (CGFloat(cells) * cell)))
        plane = WallPlane(albums.map(\.count), cols: cols, seed: seed)
        shown.values.forEach { $0.layer.removeFromSuperlayer() }
        shown = [:]
        risers.forEach(close)
        risers = []
        seen = .null
        follow(jump: true)
        arrive()
        place()
        wake()
    }

    /// First layout: the wall starts in on the playing album and springs out to rest, with a bounce.
    private func arrive() {
        guard !entered else { return }
        entered = true
        switch entry {
        case .button: zoom.snap(1.12)
        case .shrink: zoom.snap(limit)
        case .grow: zoom.snap(limit * 1.25)
        }
        zoom.to = 1
        for r in risers { r.g.snap(1) }
    }

    // MARK: what plays

    private var mine: Int? { song.flatMap { s in albums.firstIndex { $0.songs.contains { $0.song.id == s.id } } } }

    func now(_ s: Song?) {
        let changed = s?.id != song?.id
        song = s
        if changed { follow(jump: false) }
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

    /// The playing album's place grows, the old one closes, and the wall comes to it (never under a drag).
    private func follow(jump: Bool) {
        guard laid.width > 0 else { return }
        guard let m = mine else { raise(nil); return }
        let t = risers.first { $0.tile.album == m && ($0.g.x > 0.3 || $0.g.to > 0) }?.tile ?? nearest(m)
        raise(t)
        if let t, !dragging {
            let c = mid(t)
            if jump { eyeX.snap(c.x); eyeY.snap(c.y) } else { eyeX.to = c.x; eyeY.to = c.y }
            fling = .zero
        }
        wake()
    }

    private func raise(_ t: WallTile?) {
        for r in risers where r.tile.key != t?.key { r.g.to = 0 }
        guard let t else { wake(); return }
        let r = risers.first { $0.tile.key == t.key } ?? make(t)
        r.g.to = 1
        wake()
    }

    private func make(_ t: WallTile) -> Riser {
        let r = Riser(t, WallPlane.area(t, cells)), side = cell * CGFloat(r.area.cells)
        for f in WallPlane.fills(r.area, plane.visible(r.area.col, r.area.row, r.area.col + r.area.cells - 1, r.area.row + r.area.cells - 1), albums: albums.count) {
            let l = cover(f.album, 200)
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
        fill(r.box, t.album, 800)
        r.shade.frame = r.box.bounds
        r.shade.colors = [NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.66).cgColor]
        // Flipped view: the gradient runs top to bottom in layer space.
        r.shade.startPoint = CGPoint(x: 0.5, y: 0)
        r.shade.endPoint = CGPoint(x: 0.5, y: 1)
        r.shade.locations = [0.62, 1]
        let e = albums[t.album].songs.first { $0.song.id == song?.id }?.song ?? albums[t.album].top
        for (l, text, size, weight, y, alpha) in [(r.title, e.title, 17.0, NSFont.Weight.bold, side - 54, 1.0), (r.artist, e.artist, 13.0, .regular, side - 30, 0.75)] {
            l.string = text
            l.font = NSFont.systemFont(ofSize: size, weight: weight)
            l.fontSize = size
            l.foregroundColor = NSColor.white.withAlphaComponent(alpha).cgColor
            l.truncationMode = .end
            // The block is drawn larger while the zoom comes in.
            l.contentsScale = scale * 1.6
            l.frame = CGRect(x: 14, y: y, width: side - 28, height: size * 1.4)
            r.shade.addSublayer(l)
        }
        r.box.addSublayer(r.shade)
        world.addSublayer(r.box)
        risers.append(r)
        return r
    }

    private func close(_ r: Riser) {
        r.box.removeFromSuperlayer()
        r.fills.forEach { $0.1.removeFromSuperlayer() }
    }

    // MARK: covers

    private func cover(_ album: Int, _ px: Int) -> CALayer {
        let l = CALayer()
        l.contentsGravity = .resizeAspectFill
        l.masksToBounds = true
        l.isOpaque = true
        l.backgroundColor = NSColor(white: 0.13, alpha: 1).cgColor
        fill(l, album, px)
        return l
    }

    private func fill(_ l: CALayer, _ album: Int, _ px: Int) {
        guard albums.indices.contains(album), let url = Art.sized(albums[album].art, px) else { return }
        let key = url.absoluteString as NSString
        if let i = Self.images.object(forKey: key) { l.contents = i; return }
        Task { [weak l] in
            guard let (d, _) = try? await URLSession.shared.data(from: url), l != nil, let i = Self.thumbnail(d, px) else { return }
            Self.images.setObject(i, forKey: key, cost: px * px * 4)
            guard let l else { return }
            l.contents = i
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0
            a.duration = 0.3
            l.add(a, forKey: "in")
        }
    }

    nonisolated private static func thumbnail(_ d: Data, _ px: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                   kCGImageSourceThumbnailMaxPixelSize: px,
                                                                   kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    // MARK: motion

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else { wake() }
    }

    private func wake() {
        guard link == nil, window != nil else { return }
        last = 0
        let l = displayLink(target: Ticker(self), selector: #selector(Ticker.tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    /// The link holds this, not the view.
    private final class Ticker: NSObject {
        weak var view: MacWallView?
        init(_ v: MacWallView) { view = v }
        @MainActor @objc func tick(_ l: CADisplayLink) { if let view { view.step(l) } else { l.invalidate() } }
    }

    private func step(_ l: CADisplayLink) {
        let dt = last == 0 ? 1 / 120 : min(0.05, l.timestamp - last)
        last = l.timestamp
        if !dragging {
            if fling != .zero {
                let k = pow(0.998, dt * 1000)
                eyeX.snap(eyeX.x - fling.x * dt / zoom.x)
                eyeY.snap(eyeY.x - fling.y * dt / zoom.x)
                fling = CGPoint(x: fling.x * k, y: fling.y * k)
                if hypot(fling.x, fling.y) < 8 { fling = .zero }
            } else { eyeX.step(dt); eyeY.step(dt) }
        }
        zoom.step(dt)
        for r in risers { r.g.step(dt) }
        for r in risers where r.g.to == 0 && r.g.x < 0.01 { close(r) }
        risers.removeAll { $0.g.to == 0 && $0.g.x < 0.01 }
        place()
        if leaving, zoom.x >= limit * 0.97 { leaving = false; leave() }
        let rest = !dragging && fling == .zero && eyeX.still(0.3) && eyeY.still(0.3) && zoom.still(0.001) && risers.allSatisfy { $0.g.still(0.002) }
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
                let l = cover(t.album, t.span > 1 ? 500 : 200)
                l.frame = CGRect(x: CGFloat(t.col) * cell, y: CGFloat(t.row) * cell, width: cell * CGFloat(t.span), height: cell * CGFloat(t.span))
                let s = CALayer()
                s.frame = l.bounds
                s.backgroundColor = NSColor.black.cgColor
                l.addSublayer(s)
                world.addSublayer(l)
                shown[t.key] = (t, l, s)
            }
        }
        for s in shown.values where s.shade.opacity != dark { s.shade.opacity = dark }
        for r in risers {
            let g = min(1, max(0, r.g.x)), small = CGFloat(r.tile.span) / CGFloat(r.area.cells), k = small + (1 - small) * g
            r.box.position = CGPoint(x: (CGFloat(r.area.col) + CGFloat(r.tile.col - r.area.col) * (1 - g)) * cell,
                                     y: (CGFloat(r.area.row) + CGFloat(r.tile.row - r.area.row) * (1 - g)) * cell)
            r.box.setAffineTransform(CGAffineTransform(scaleX: k, y: k))
            r.shade.opacity = Float(min(1, max(0, (g - 0.55) / 0.45)))
            for x in r.fills { x.1.opacity = Float(g) }
        }
        CATransaction.commit()
    }

    // MARK: leaving

    /// In on the playing album until its block fills the view the way the cover does, then the page.
    private func goBack() {
        guard !leaving else { return }
        if let m = mine, let t = risers.first(where: { $0.tile.album == m })?.tile ?? nearest(m) {
            raise(t)
            let c = mid(t)
            eyeX.to = c.x; eyeY.to = c.y
            fling = .zero
        }
        leaving = true
        zoom.to = limit
        wake()
    }

    // MARK: pointer

    private func album(at p: CGPoint) -> Int? {
        let x = Int(((eyeX.x + (p.x - bounds.midX) / zoom.x) / cell).rounded(.down)), y = Int(((eyeY.x + (p.y - bounds.midY) / zoom.x) / cell).rounded(.down))
        let up = risers.filter { $0.g.x > 0.5 }
        return up.first { $0.area.has(x, y) }?.tile.album ?? up.lazy.flatMap(\.fills).first { $0.0.col == x && $0.0.row == y }?.0.album
            ?? plane.visible(x, y, x, y).first?.album
    }

    override func mouseDown(with e: NSEvent) {
        // A press holds the wall still.
        fling = .zero
        eyeX.snap(eyeX.x)
        eyeY.snap(eyeY.x)
        moved = 0
        lastDrag = (convert(e.locationInWindow, from: nil), e.timestamp)
    }

    override func mouseDragged(with e: NSEvent) {
        guard !leaving else { return }
        dragging = true
        let p = convert(e.locationInWindow, from: nil)
        if let l = lastDrag {
            let d = CGPoint(x: p.x - l.p.x, y: p.y - l.p.y), dt = max(0.001, e.timestamp - l.t)
            moved += hypot(d.x, d.y)
            eyeX.snap(eyeX.x - d.x / zoom.x)
            eyeY.snap(eyeY.x - d.y / zoom.x)
            // Velocity, smoothed, for the flick when the button comes up.
            fling = CGPoint(x: fling.x * 0.6 + d.x / dt * 0.4, y: fling.y * 0.6 + d.y / dt * 0.4)
        }
        lastDrag = (p, e.timestamp)
        place()
        wake()
    }

    override func mouseUp(with e: NSEvent) {
        let wasDrag = dragging && moved > 4
        dragging = false
        // A pause before letting go means no flick.
        if let l = lastDrag, e.timestamp - l.t > 0.08 { fling = .zero }
        if hypot(fling.x, fling.y) < 60 { fling = .zero }
        lastDrag = nil
        if !wasDrag {
            fling = .zero
            let p = convert(e.locationInWindow, from: nil)
            if let a = album(at: p), albums.indices.contains(a) {
                if a == mine { goBack() } else { Haptics.confirm(); tap(albums[a]) }
            }
        }
        wake()
    }

    // MARK: zoom into a block

    /// Zoom about a point of the view: the wall under the pointer stays under it.
    private func zoom(to z: CGFloat, about p: CGPoint) {
        let wx = eyeX.x + (p.x - bounds.midX) / zoom.x, wy = eyeY.x + (p.y - bounds.midY) / zoom.x
        zoom.snap(z)
        eyeX.snap(wx - (p.x - bounds.midX) / z)
        eyeY.snap(wy - (p.y - bounds.midY) / z)
    }

    /// Into the album at `p` (switching to it first when it is not the one playing), then the page.
    private func enter(at p: CGPoint) {
        guard !leaving else { return }
        guard let a = album(at: p), albums.indices.contains(a) else { goBack(); return }
        if a == mine { goBack(); return }
        Haptics.confirm()
        // Grow the block that was aimed at, not the nearest one to wherever the eye is.
        let x = Int(((eyeX.x + (p.x - bounds.midX) / zoom.x) / cell).rounded(.down)), y = Int(((eyeY.x + (p.y - bounds.midY) / zoom.x) / cell).rounded(.down))
        if let t = plane.visible(x, y, x, y).first(where: { $0.album == a }) {
            raise(t)
            let c = mid(t)
            eyeX.to = c.x; eyeY.to = c.y
        }
        fling = .zero
        leaving = true
        zoom.to = limit
        tap(albums[a])
        wake()
    }

    override func magnify(with e: NSEvent) {
        guard !leaving else { return }
        let p = convert(e.locationInWindow, from: nil)
        switch e.phase {
        case .began:
            fling = .zero
        case .changed:
            // The zoom follows the fingers about the pointer; past a threshold either way it carries on into
            // the album under the pointer by itself.
            let z = min(limit * 1.1, max(0.6, zoom.x * (1 + e.magnification)))
            zoom(to: z, about: p)
            if z >= 1.3 || z <= 0.72 { enter(at: p) }
            place()
            wake()
        default:
            // Let go before the threshold: back to rest.
            zoom.to = 1
            wake()
        }
    }

    override func scrollWheel(with e: NSEvent) {
        guard !leaving else { return }
        if e.hasPreciseScrollingDeltas {
            // Two fingers on the trackpad (and their momentum) pan the wall like a drag.
            guard !dragging else { return }
            if e.phase == .began { fling = .zero }
            eyeX.snap(eyeX.x - e.scrollingDeltaX / zoom.x)
            eyeY.snap(eyeY.x - e.scrollingDeltaY / zoom.x)
            place()
            wake()
        } else if e.scrollingDeltaY != 0 {
            // A mouse wheel notch either way goes into the album under the pointer.
            enter(at: convert(e.locationInWindow, from: nil))
        }
    }
}
