import AVKit
import SwiftUI

/// The full-screen player. Sized for the iPhone SE (375 x 667, no bottom safe area) first.
struct PlayerPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lyricMode") private var lyricMode = false
    @State private var controls = true
    @State private var touched = Date()
    @State private var drag: Double?
    @State private var queueOpen = false

    private var plan: SeaPlan {
        var p = player.plan
        if !model.seaChange { p.changeEndMs = nil }
        return p
    }

    var body: some View {
        GeometryReader { g in
            let pair = plan.pair(dark: scheme == .dark)
            let turn = plan.inkTurn(plan.covered(player.positionMs), aspect: g.size.height / max(1, g.size.width))
            let ink = Self.ink(pair, turn)
            VStack(spacing: 0) {
                if controls || !lyricMode { top }
                if lyricMode {
                    LyricView(ink: ink, translation: model.showTranslation)
                } else {
                    Spacer(minLength: 8)
                    Cover(url: player.current?.artworkUrl ?? "", px: 800, radius: 18)
                        .frame(width: min(g.size.width - 64, g.size.height * 0.46), height: min(g.size.width - 64, g.size.height * 0.46))
                        .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
                        .scaleEffect(player.playing ? 1 : 0.9)
                        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: player.playing)
                        .onTapGesture { lyricMode = true }
                    Spacer(minLength: 8)
                }
                if controls || !lyricMode { bottom(ink) }
            }
            .foregroundStyle(ink)
            .animation(.smooth(duration: 0.8), value: turn)
            .background {
                SeaBackground(pair: pair, plan: plan, position: { player.livePositionMs }, moving: player.playing)
                    .animation(.timingCurve(0.6, 0, 0.3, 1, duration: 1.5), value: pair)
            }
        }
        .animation(.smooth(duration: 0.35), value: controls)
        .animation(.smooth(duration: 0.35), value: lyricMode)
        .simultaneousGesture(TapGesture().onEnded { touch() })
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { d in
            touch()
            // Down closes, except over the lyrics, which scroll.
            if !lyricMode, d.translation.height > 110, abs(d.translation.width) < 80 { dismiss() }
        })
        // Over the lyrics the controls leave after five seconds untouched.
        .task(id: "\(touched.timeIntervalSince1970)-\(lyricMode)-\(player.playing)") {
            guard lyricMode, player.playing else { controls = true; return }
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, drag == nil { controls = false }
        }
        // The root's notices are behind this cover.
        .overlay(alignment: .top) { Notice() }
        .statusBarHidden(!controls && lyricMode)
        .sheet(isPresented: $queueOpen) { QueueSheet().presentationDetents([.medium, .large]) }
        .onChange(of: player.current == nil) { _, gone in if gone { dismiss() } }
    }

    private static func ink(_ p: SeaPlan.Pair, _ t: Double) -> Color {
        func c(_ i: Ink) -> Rgb { i == .white ? .white : Rgb(r: 0.067, g: 0.067, b: 0.067) }
        return Color(c(p.before.ink).mixed(c(p.after.ink), t))
    }

    private func touch() { controls = true; touched = Date() }

    private var top: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.down").frame(width: 26, height: 26) }.accessibilityLabel("收起")
            Spacer()
            if let s = player.stream { Text(s.trial ? "试听" : Quality.label(s.level)).font(.caption).opacity(0.7) }
            Spacer()
            Button { lyricMode.toggle() } label: {
                Image(systemName: lyricMode ? "photo" : "quote.bubble").frame(width: 26, height: 26)
            }
            .accessibilityLabel(lyricMode ? "显示封面" : "显示歌词")
        }
        .buttonStyle(.glass)
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func bottom(_ ink: Color) -> some View {
        VStack(spacing: 12) {
            if let song = player.current {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.title3.bold()).lineLimit(1)
                        Text(song.artist).font(.subheadline).opacity(0.7).lineLimit(1)
                    }
                    Spacer()
                    Button { Task { await model.toggleLike(song) } } label: {
                        Image(systemName: model.liked.contains(song.id) ? "heart.fill" : "heart").font(.title3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("喜欢")
                }
            }
            VStack(spacing: 2) {
                Slider(value: Binding(get: { drag ?? Double(player.positionMs) }, set: { drag = $0 }),
                       in: 0...Double(max(1, player.durationMs))) { editing in
                    if !editing, let d = drag { player.seek(Int(d)); drag = nil }
                    touch()
                }
                .tint(ink)
                HStack {
                    Text(Self.time(Int(drag ?? Double(player.positionMs))))
                    Spacer()
                    Text(Self.time(player.durationMs))
                }
                .font(.caption2.monospacedDigit()).opacity(0.6)
            }
            HStack {
                Button { player.repeatMode = player.repeatMode == .all ? .one : .all } label: {
                    Image(systemName: player.repeatMode == .all ? "repeat" : "repeat.1")
                }
                .accessibilityLabel("循环方式")
                Spacer()
                Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title2) }.accessibilityLabel("上一首")
                Spacer()
                Button { player.toggle() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 36)).frame(width: 52, height: 52)
                        .contentTransition(.symbolEffect(.replace)).opacity(player.loading ? 0.5 : 1)
                }
                .accessibilityLabel(player.playing ? "暂停" : "播放")
                Spacer()
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title2) }.accessibilityLabel("下一首")
                Spacer()
                Button { queueOpen = true } label: { Image(systemName: "list.bullet") }.accessibilityLabel("播放队列")
            }
            .buttonStyle(.plain)
            RoutePicker(ink: UIColor(ink)).frame(width: 32, height: 26).accessibilityLabel("播放设备")
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 10)
    }

    static func time(_ ms: Int) -> String { String(format: "%d:%02d", ms / 60_000, ms / 1000 % 60) }
}

/// The system's output picker (AirPlay, Bluetooth); Android's own AirPlay sender is not needed here.
private struct RoutePicker: UIViewRepresentable {
    let ink: UIColor
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) { v.tintColor = ink }
}

private struct QueueSheet: View {
    @Environment(Player.self) private var player

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(Array(player.queue.enumerated()), id: \.offset) { i, song in SongRow(song: song) { player.jump(to: i) }.id(i) }
                    .listStyle(.plain)
                    .onAppear { proxy.scrollTo(player.index, anchor: .center) }
            }
            .navigationTitle("播放队列（\(player.queue.count)）")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
