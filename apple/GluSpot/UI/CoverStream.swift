import SwiftUI

#if os(iOS)
/// Behind a playlist's cover: its songs' covers drifting by in three rows, the middle one the other way
/// (Android CoverStream). Layers moved by Core Animation, so nothing is redrawn.
struct CoverStream: UIViewRepresentable {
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

#else
/// Behind a playlist's cover on the Mac: the phone's three drifting rows of its songs' covers, as layers
/// Core Animation moves, so nothing is redrawn while they drift.
struct CoverStream: NSViewRepresentable {
    let arts: [String]
    let height: CGFloat

    func makeNSView(context: Context) -> StreamView { StreamView(arts, height) }
    func updateNSView(_ v: StreamView, context: Context) { v.fit(height) }

    final class StreamView: NSView {
        private var rows: [CALayer] = []
        private let arts: [String]
        private var side: CGFloat = 0
        private let per: Int
        private let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        private var job: Task<Void, Never>?
        private var loaded: [Int: CGImage] = [:]

        init(_ arts: [String], _ height: CGFloat) {
            self.arts = arts
            per = max(8, min(14, arts.count))
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            fit(height)
            job = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                for (n, art) in arts.prefix(42).enumerated() {
                    if Task.isCancelled { return }
                    guard let image = await CoverDecoder.load(art, 200) else { continue }
                    self?.show(image, n)
                }
            }
        }
        required init?(coder: NSCoder) { nil }
        deinit { job?.cancel() }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func fit(_ height: CGFloat) {
            let s = max(1, (height - 20) / 3)
            guard abs(s - side) > 0.5, let host = layer else { return }
            side = s
            rows.forEach { $0.removeFromSuperlayer() }
            rows = []
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for r in 0..<3 {
                let row = CALayer()
                row.frame = CGRect(x: 0, y: CGFloat(r) * (side + 10), width: 0, height: side)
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
                host.addSublayer(row)
                rows.append(row)
            }
            CATransaction.commit()
            if window != nil { drift() }
        }

        private func show(_ image: CGImage, _ n: Int) {
            loaded[n] = image
            for (r, row) in rows.enumerated() {
                for (i, c) in (row.sublayers ?? []).enumerated() where ((i % per) * 3 + r) % arts.count == n {
                    c.contents = image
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

        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { drift() } else { rows.forEach { $0.removeAllAnimations() } } }

        private func drift() {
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
#endif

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

