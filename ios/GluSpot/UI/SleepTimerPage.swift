import SwiftUI

/// 睡眠定时 (Android SleepTimerPage): the dial (the time left as a glowing arc and rolling digits; a tap
/// holds or resumes it), 暂停 / 取消定时 under it, the length slider (1 min .. 6 h 41 min, a tick every 5
/// minutes; resting on it starts the timer), 播完再停止, and 入睡检测 as a switch of its own.
struct SleepTimerPage: View {
    @Environment(AppModel.self) private var model
    @State private var pos = SleepTimer.position(of: 30)
    @State private var rest: Task<Void, Never>?

    var body: some View {
        let st = model.sleep
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    TimelineView(.periodic(from: .now, by: 0.2)) { tl in
                        Dial(st: st, now: Int(tl.date.timeIntervalSince1970 * 1000))
                    }
                    .frame(width: 224, height: 224)
                    .contentShape(.circle)
                    .onTapGesture { if st.mode == "timer" { Haptics.confirm(); st.paused ? st.resumeTimer() : st.pauseTimer() } }
                    if st.mode != "off" {
                        HStack(spacing: 10) {
                            if st.mode == "timer" { pill(st.paused ? "继续" : "暂停", .primary.opacity(0.1), .primary) { Haptics.tick(); st.paused ? st.resumeTimer() : st.pauseTimer() } }
                            pill("取消定时", Color.red.opacity(0.16), .red) { Haptics.tick(); st.cancel() }
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .lastTextBaseline) {
                            Text("定时停止").font(.system(size: 16, weight: .semibold))
                            Spacer()
                            Text(SleepTimer.length(SleepTimer.minutes(at: pos))).font(.system(size: 20, weight: .semibold)).foregroundStyle(.tint)
                                .contentTransition(.numericText()).animation(.snappy, value: SleepTimer.minutes(at: pos))
                        }
                        Slider(value: Binding(get: { pos }, set: { v in
                            let before = SleepTimer.minutes(at: pos), after = SleepTimer.minutes(at: v)
                            pos = v
                            if before / 5 != after / 5 || (before != after && (after == 1 || after == SleepTimer.maxMinutes)) { Haptics.tick() }
                            settle()
                        }), onEditingChanged: { held in if !held { settle() } })
                        HStack { Text("1 分钟"); Spacer(); Text("6 小时 41 分") }.font(.system(size: 11)).foregroundStyle(.secondary)
                        Toggle(isOn: Binding(get: { st.finishSong }, set: { st.finishSong = $0; Haptics.toggle() })) {
                            line("播完再停止", "时间到后，等这首歌放完再停")
                        }
                        .padding(.top, 6)
                    }
                    .padding(16)
                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 20, style: .continuous))
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: Binding(get: { st.detect }, set: { st.setDetect($0); Haptics.toggle() })) {
                            line("入睡检测", "锁屏后 30 分钟没有动静（不动、不翻转）就当作已睡着，音乐渐弱后停止")
                        }
                        if st.detect {
                            Text("iOS 不提供光线传感器，锁屏后也读不到距离传感器，所以不会像安卓那样因房间暗、手机扣放而提前。")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 20, style: .continuous))
                    Text("音乐渐弱时摇一摇手机：定时再加 10 分钟，入睡检测重新计时").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
                .animation(.appleSmooth, value: st.mode)
                .animation(.appleSmooth, value: st.detect)
            }
            .navigationTitle("睡眠定时")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
        .onAppear { if st.mode == "timer" { pos = SleepTimer.position(of: max(1, st.totalMs / 60_000)) } }
        .onDisappear { rest?.cancel() }
    }

    /// Resting on a length (a moment without moving) starts it.
    private func settle() {
        rest?.cancel()
        let st = model.sleep
        rest = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            if Task.isCancelled { return }
            Haptics.confirm()
            st.start(SleepTimer.minutes(at: pos))
        }
    }

    private func line(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 16, weight: .semibold))
            Text(note).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func pill(_ t: String, _ bg: some ShapeStyle, _ fg: some ShapeStyle, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(t).font(.system(size: 15, weight: .semibold)).foregroundStyle(fg).frame(maxWidth: .infinity).frame(height: 46).background(bg, in: .rect(cornerRadius: 16)) }
            .buttonStyle(CardPress())
    }
}

/// A track, the time left (or the stillness) as a glowing arc with a bright head, and what it means inside.
private struct Dial: View {
    let st: SleepTimer
    let now: Int
    @State private var sweep = 0.0

    var body: some View {
        let left = st.paused ? st.leftMs : st.endAt - now
        let target = st.mode == "timer" ? (st.totalMs > 0 ? min(1, max(0, Double(left) / Double(st.totalMs))) : 0)
            : st.mode == "song" ? 1 : st.detect ? min(1, max(0, Double(now - st.stillSince) / Double(max(1, st.neededMs)))) : 0
        let arc: Color = st.paused ? .secondary : .accentColor
        ZStack {
            Circle().stroke(.primary.opacity(0.1), lineWidth: 14).padding(14)
            if sweep > 0.002 {
                Circle().trim(from: 0, to: sweep)
                    .stroke(AngularGradient(stops: [.init(color: arc.opacity(0.35), location: 0), .init(color: arc, location: sweep)], center: .center),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(14)
                GeometryReader { g in
                    let r = g.size.width / 2 - 21, a = (360 * sweep - 90) * .pi / 180
                    let p = CGPoint(x: g.size.width / 2 + r * cos(a), y: g.size.height / 2 + r * sin(a))
                    Circle().fill(RadialGradient(colors: [arc.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: 25)).frame(width: 50, height: 50).position(p)
                    Circle().fill(.white).frame(width: 9, height: 9).position(p)
                }
            }
            VStack(spacing: 4) {
                switch st.mode {
                case "timer":
                    Text(SleepTimer.clock(left)).font(.system(size: 46, weight: .light).monospacedDigit()).contentTransition(.numericText(countsDown: true))
                        .animation(.compose(0.8, 380), value: SleepTimer.clock(left))
                    Text(st.paused ? "已暂停 · 点按继续" : now - st.shookAt < 4000 ? "已延长 10 分钟" : st.fadeBy == "timer" ? "正在渐弱 · 摇一摇延长" : "后停止 · 点按暂停")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                case "song":
                    Image(systemName: "music.note").font(.system(size: 36))
                    Text("时间到 · 本首放完停止").font(.system(size: 16, weight: .semibold))
                default:
                    if st.detect {
                        Image(systemName: "moon.zzz.fill").font(.system(size: 36)).symbolEffect(.breathe)
                        let still = (now - st.stillSince) / 60_000
                        Text(st.fadeBy == "sleep" ? "正在渐弱" : still == 0 ? "入睡检测中" : "已静置 \(still) 分钟").font(.system(size: 17, weight: .semibold))
                        Text("静置满 \((st.neededMs + 59_999) / 60_000) 分钟后停止").font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "moon.zzz").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("未开启").font(.system(size: 16)).foregroundStyle(.secondary)
                        Text("拖动下方滑条开始定时").font(.system(size: 12)).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .onChange(of: target, initial: true) { _, t in withAnimation(.compose(0.9, 120)) { sweep = t } }
    }
}
