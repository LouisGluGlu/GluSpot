import SwiftUI

/// A playlist going somewhere: its covers, from where, to where (global coordinates).
struct PieceTrip: Identifiable {
    let id = UUID()
    let arts: [String]
    let from: CGRect
    let to: CGRect
    /// Taken back: the covers leave the bin (`from`) and settle into the list's place (`to`).
    var back = false
    let done: () -> Void
}

/// Lists 撤回 brought back, by id; each 撤回 is a new one.
struct Returning: Equatable {
    let id = UUID()
    let ids: [String]
}

/// A playlist taken apart: its covers leave one by one from where it was, each on its own arc, turning and
/// shrinking, and fall into the target (the bin, or another playlist). A tap of the motor as each lands.
/// (Android PieceFlight.)
struct PieceFlight: View {
    static let duration = 1.7
    let trip: PieceTrip
    let land: () -> Void
    @State private var start = Date()
    @State private var landed = 0
    @State private var finished = false

    private var arts: [String] {
        var seen: Set<String> = []
        let l = trip.arts.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(14)
        let base = l.isEmpty ? [""] : Array(l)
        return base.count < 5 ? (0..<5).map { base[$0 % base.count] } : base
    }

    var body: some View {
        let arts = arts
        GeometryReader { g in
            let origin = g.frame(in: .global).origin
            TimelineView(.animation) { tl in
                let t = min(1, tl.date.timeIntervalSince(start) / Self.duration)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(arts.enumerated()), id: \.offset) { i, a in
                        let p = min(1, max(0, (t - 0.55 * Double(i) / Double(arts.count)) / 0.45))
                        // Taken back, the same path is flown the other way: out of the bin, into the list's place.
                        let q = trip.back ? 1 - p : p, e = q * q * (3 - 2 * q)
                        let home = trip.back ? trip.to : trip.from, away = trip.back ? trip.from : trip.to
                        let sx = home.minX + home.width * (0.22 + 0.56 * Double((i * 37) % 100) / 100)
                        let sy = home.minY + home.height * (0.18 + 0.5 * Double((i * 61) % 100) / 100)
                        let side: Double = i % 2 == 0 ? 1 : -1, lift = sin(p * .pi) * (70 + Double(i * 29 % 60))
                        let x = sx + (away.midX - sx) * e + side * lift * 0.45 - origin.x, y = sy + (away.midY - sy) * e - lift - origin.y
                        Cover(url: a, px: 200, radius: 14).frame(width: 72, height: 72)
                            .scaleEffect(1 + 0.12 * sin(p * .pi) - 0.82 * e)
                            .rotation3DEffect(.degrees(40 * sin(p * .pi)), axis: (1, 0, 0), perspective: 0.6)
                            .rotationEffect(.degrees(side * (14 + 260 * e)))
                            .shadow(color: .black.opacity(0.3 * (1 - e)), radius: 10 * (1 - e))
                            .opacity(p >= 1 ? 0 : trip.back ? min(1, (1 - p) / 0.12) : 1 - 0.5 * max(0, e - 0.6) / 0.4)
                            .position(x: x, y: y)
                    }
                }
                .onChange(of: t) { _, now in
                    // Each piece takes 45 % of the time; they leave evenly over the rest.
                    let n = arts.indices.filter { now >= 0.55 * Double($0) / Double(arts.count) + 0.45 }.count
                    while landed < n { landed += 1; land() }
                    if now >= 1, !finished { finished = true; trip.done() }
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

/// The bin: it opens as a playlist nears, and jumps at each piece that falls in.
struct Bin: View {
    let hot: Bool
    let open: Bool
    let jumps: Int
    @State private var jump = 0.0

    var body: some View {
        ZStack {
            Circle().fill(hot ? AnyShapeStyle(Color(Rgb(hex: 0xE5484D))) : AnyShapeStyle(.regularMaterial))
            VStack(spacing: 1) {
                // The lid lifts and tilts open.
                RoundedRectangle(cornerRadius: 1.5).frame(width: 20, height: 3)
                    .rotationEffect(.degrees(open ? -28 : 0), anchor: .leading).offset(y: open ? -4 : 0)
                UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4).frame(width: 16, height: 18)
            }
            .foregroundStyle(hot ? .white : .primary)
        }
        .frame(width: 56, height: 56)
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .scaleEffect((hot ? 1.3 : open ? 1.1 : 1) + jump * 0.12)
        .animation(.compose(0.55, 400), value: hot)
        .animation(.compose(0.5, 320), value: open)
        .onChange(of: jumps) { jump = 1; withAnimation(.compose(0.4, 500)) { jump = 0 } }
    }
}

/// While a link is read: the services circling, the one being read drawn into the middle, rings going out.
struct Orbit: View {
    let reading: String
    private static let shown = ["汽水音乐", "网易云音乐", "QQ 音乐", "酷狗音乐", "酷我音乐", "Apple Music", "Spotify"]
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSince(start)
            GeometryReader { g in
                let w = g.size.width, c = CGPoint(x: w / 2, y: g.size.height / 2)
                ZStack {
                    RadialGradient(colors: [Color.accentColor.opacity(0.22), .clear], center: .center, startRadius: 0, endRadius: g.size.height * 0.62)
                    ForEach(0..<3, id: \.self) { k in
                        let q = (t / 1.5 + Double(k) / 3).truncatingRemainder(dividingBy: 1)
                        Circle().stroke(Color.accentColor.opacity((1 - q) * 0.22), lineWidth: 1.5).frame(width: (34 + q * 92) * 2, height: (34 + q * 92) * 2).position(c)
                    }
                    ForEach(Array(Self.shown.enumerated()), id: \.offset) { i, p in
                        let mine = reading == p, a = (t / 26 + Double(i) / Double(Self.shown.count)) * 2 * .pi, depth = sin(a)
                        Marks(platforms: [PlatformMarks.code(p)]).scaleEffect(2.3 * (mine ? 1.35 : 0.82 + 0.18 * depth))
                            .opacity(mine ? 1 : (0.62 + 0.38 * (depth + 1) / 2) * 0.35)
                            .position(x: c.x + (mine ? 0 : cos(a) * w * 0.37), y: c.y + (mine ? 0 : depth * 62))
                            .zIndex(mine ? 2 : depth)
                            .animation(.compose(0.8, 120), value: mine)
                    }
                    // A service not in the circle: the cat turns in the middle instead.
                    if !Self.shown.contains(reading) { CatLoader().frame(width: 84, height: 84).position(c) }
                }
            }
        }
        .frame(height: 210)
        .clipped()
    }
}

enum PlatformMarks { static func code(_ name: String) -> String { ImportCenter.code(name) } }

/// The covers of a list being matched, passing like a reel; each settles with its verdict (Android CoverReel).
struct CoverReel: View {
    let rows: [MatchRow]
    let at: Int
    let size: CGFloat
    @State private var pos = 0.0
    @State private var shownAt = 0

    var body: some View {
        let n = rows.count, mid = Int(pos.rounded())
        ZStack {
            ForEach(max(0, mid - 4)..<min(n, mid + 5), id: \.self) { i in
                let d = Double(i) - pos, e = abs(d), r = rows[i]
                Cover(url: r.art, px: 300, radius: size * 0.17).frame(width: size, height: size)
                    .overlay(alignment: .bottomTrailing) {
                        if r.state != .waiting, r.state != .working {
                            Text(size > 110 ? r.state.label : "")
                                .font(.system(size: 11, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3)
                                .background(verdict(r.state), in: .capsule).padding(size * 0.055).transition(.scale(scale: 0.2).combined(with: .opacity))
                        }
                    }
                    .animation(.compose(0.5, 420), value: r.state)
                    .rotation3DEffect(.degrees(min(40, max(-40, d * -20))), axis: (0, 1, 0), perspective: 0.5)
                    .scaleEffect(1 - 0.17 * min(e, 1) - 0.07 * min(4, max(0, e - 1)))
                    .offset(x: (d < 0 ? -1 : 1) * (min(e, 1) * size * 0.62 + max(0, e - 1) * size * 0.62 * 0.62))
                    .opacity(min(1, max(0, 1.3 - e * 0.27)) * (d > 0.5 ? 0.72 : 1))
                    .shadow(color: .black.opacity(0.25 * min(1, max(0, 1 - e * 0.6))), radius: 12)
                    .zIndex(-e)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: size + 52)
        .clipped()
        .onAppear { pos = Double(at); shownAt = at }
        .onChange(of: at) { _, to in
            // It runs after the song in the middle, a tick for each cover that passes.
            if to != shownAt { shownAt = to; Haptics.detent() }
            withAnimation(.compose(1, 60)) { pos = Double(to) }
        }
    }

    private func verdict(_ s: MatchState) -> Color {
        switch s { case .exact: Color(Rgb(hex: 0x2FB36D)); case .likely: Color(Rgb(hex: 0xE5A100)); case .source: Color(Rgb(hex: 0x00A1D6)); default: Color(Rgb(hex: 0xE5484D)) }
    }
}

/// A ring drawing itself round, then a tick inside.
struct DoneRing: View {
    let size: CGFloat
    let color: Color
    @State private var drawn = 0.0
    var body: some View {
        ZStack {
            Circle().trim(from: 0, to: drawn).stroke(color, style: StrokeStyle(lineWidth: size * 0.08, lineCap: .round)).rotationEffect(.degrees(-90))
            Path { p in
                p.move(to: CGPoint(x: size * 0.3, y: size * 0.52)); p.addLine(to: CGPoint(x: size * 0.44, y: size * 0.66)); p.addLine(to: CGPoint(x: size * 0.7, y: size * 0.38))
            }
            .trim(from: 0, to: max(0, drawn * 2 - 1)).stroke(color, style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .onAppear { withAnimation(.easeOut(duration: 0.7)) { drawn = 1 } }
    }
}

/// The songs stored: their covers fly in from below one after another, a tap for each, and the pile
/// becomes the playlist's cover (Android Flight).
struct ImportFlight: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let finish: (_ open: Bool) -> Void
    @State private var start = Date()
    @State private var landed = 0
    @State private var done = false

    var body: some View {
        let songs = session.rows.filter { !$0.skip }
        let k = min(songs.count, 28)
        let show = (0..<k).map { songs[$0 * songs.count / max(1, k)] }
        let total = songs.count >= 10 ? min(5.6, max(2.4, 1.6 + Double(songs.count) * 0.06)) : 1.2
        ZStack {
            Rectangle().fill(.background.opacity(0.96)).ignoresSafeArea()
            TimelineView(.animation(paused: done)) { tl in
                let t = done ? 1 : min(1, tl.date.timeIntervalSince(start) / total)
                ZStack {
                    ForEach(Array(show.enumerated()), id: \.offset) { i, r in
                        let seat = 0.82 * Double(i) / Double(max(1, show.count)), p = min(1, max(0, (t - seat) / 0.18)), e = 1 - pow(1 - p, 3)
                        let side: Double = i % 2 == 0 ? 1 : -1, rest = Double((i * 47) % 21 - 10) * 0.9
                        Cover(url: r.art, px: 400, radius: 22).frame(width: 168, height: 168)
                            .rotation3DEffect(.degrees(50 * (1 - e)), axis: (1, 0, 0), perspective: 0.5)
                            .rotationEffect(.degrees((side * 46 * (1 - e) + rest) * (done ? 0 : 1)))
                            .scaleEffect(0.55 + 0.45 * e)
                            .shadow(color: .black.opacity(0.3 * e), radius: 14 * e)
                            .offset(x: side * (1 - e) * 190 * (0.5 + Double(i * 29 % 50) / 100) + sin(e * .pi) * side * 24,
                                    y: (1 - e) * 560 - 70 - sin(e * .pi) * 40)
                            .opacity(p <= 0 || (done && show.count - 1 - i > 3) ? 0 : 1)
                            .zIndex(Double(i))
                    }
                    if done {
                        Collage(arts: songs.map(\.art).filter { !$0.isEmpty }).frame(width: 176, height: 176).clipShape(.rect(cornerRadius: 24, style: .continuous))
                            .shadow(radius: 16).offset(y: -70).transition(.scale(scale: 0.92).combined(with: .opacity)).zIndex(40)
                    }
                }
                .onChange(of: t) { _, now in
                    let n = (0..<show.count).filter { now >= 0.82 * Double($0) / Double(show.count) + 0.18 }.count
                    while landed < n { landed += 1; Haptics.nudge() }
                    if now >= 1, !done { Haptics.land(); withAnimation(.compose(0.72, 180)) { done = true } }
                }
                VStack(spacing: 6) {
                    Text(session.list.name).font(.system(size: 20, weight: .bold)).lineLimit(1).padding(.horizontal, 32)
                    let n = min(songs.count, Int(t / 0.97 * Double(songs.count)))
                    Text(done ? "已导入 \(songs.count) 首" : "正在导入 \(n) / \(songs.count)").font(.system(size: 14, weight: done ? .semibold : .regular))
                        .foregroundStyle(done ? Color(Rgb(hex: 0x2FB36D)) : .secondary).contentTransition(.numericText())
                    if done {
                        DoneRing(size: 44, color: Color(Rgb(hex: 0x2FB36D))).padding(.vertical, 8)
                        HStack(spacing: 10) {
                            Button("完成") { finish(false) }.buttonStyle(.bordered).controlSize(.large)
                            Button("打开歌单") { finish(true) }.buttonStyle(.borderedProminent).controlSize(.large)
                        }
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .offset(y: 160)
                .zIndex(50)
            }
        }
    }
}
