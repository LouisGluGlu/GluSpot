import AVKit
import SwiftUI

/// The full-screen player (Android PlayerScreen.kt, portrait). Lies in a clear cover, so dragging it
/// away shows the library under it.
struct PlayerPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// The app's theme; the page's own scheme follows its ink.
    let dark: Bool
    /// The play bar, in the window: the page grows out of it and goes back into it.
    let from: CGRect
    /// Takes the page away, with no animation of its own: the page has already gone back into the bar.
    let onClose: () -> Void
    /// 0: the page is the play bar; 1: it fills the screen.
    @State private var grown: CGFloat = 0
    @AppStorage("lyricMode") private var lyricMode = false
    @AppStorage("playerPanel") private var panel = "lyrics"
    @State private var hidden = false
    @State private var touched = Date()
    @State private var woken = Date.distantPast
    @State private var pull = CGSize.zero
    @State private var axis = 0
    @State private var skipped = false
    /// 0 the cover page, 1 the lyrics; in between while a finger carries the cover from one to the other.
    @State private var motion: (id: String, url: URL)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var morph: CGFloat = UserDefaults.standard.bool(forKey: "lyricMode") ? 1 : 0
    @State private var morphBase: CGFloat = 0
    @State private var turn = 0.0
    @State private var fontOpen = false
    @State private var sleepOpen = false
    @State private var adding: [Song]?
    /// The 更多 menu is up: the controls stay.
    @State private var menuOpen = false
    @State private var sourcesOpen = false
    @State private var routes = RouteOpener()

    private var plan: SeaPlan {
        var p = player.plan
        if model.background != .sea { p.changeEndMs = nil }
        return p
    }

    var body: some View {
        GeometryReader { g in
            let tone = tone(turn)
            let ink = Color(tone)
            let leaving = min(1, abs(pull.width) / g.size.width + max(0, pull.height) / g.size.height)
            ZStack {
                // Clipped before it reaches under the status bar, so the whole screen is covered.
                PlayerBackdrop(dark: dark).clipShape(.rect(cornerRadius: min(32, 64 * leaving), style: .continuous)).ignoresSafeArea()
                if g.size.width > g.size.height { landscape(tone, g.size) }
                else {
                    VStack(spacing: 0) {
                        if !hidden { topBar(ink).zIndex(1).transition(.move(edge: .top).combined(with: .opacity)) }
                        middle(tone).frame(maxWidth: .infinity, maxHeight: .infinity)
                        if !hidden { controls(ink).transition(.move(edge: .bottom).combined(with: .opacity)) }
                    }
                    if hidden { GlowProgress(ink: ink).transition(.opacity) }
                }
                // Reads the clock, so the page itself (with every lyric row) is not made again four times a second.
                InkWatch(plan: plan, aspect: g.size.height / max(1, g.size.width), turn: $turn)
            }
            .foregroundStyle(ink)
            .animation(.smooth(duration: 0.4), value: tone)
            .contentShape(.rect)
            .gesture(pageDrag(g.size))
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in if !hidden { stir() } }.onEnded(lifted))
            .scaleEffect(1 - 0.08 * leaving)
            .offset(x: pull.width, y: pull.height)
        }
        .opacity(min(1, 0.35 + grown))
        .mask { grownShape }
        .onAppear { withAnimation(.compose(0.86, 300)) { grown = 1 } }
        .background { RouteHost(opener: routes) }
        .overlay(alignment: .top) { Notice() }
        .presentationBackground(.clear)
        .statusBarHidden(model.hideStatusBar)
        .preferredColorScheme(tone(turn).value > 0.5 ? .dark : .light)
        .animation(.appleSheet, value: hidden)
        .onChange(of: lyricMode && !speaking, initial: true) { _, on in if morph != (on ? 1 : 0) { withAnimation(.compose(0.8, 260)) { morph = on ? 1 : 0 } } }
        .task(id: player.current?.id) {
            motion = nil
            guard let song = player.current, !reduceMotion, let u = await model.motionCover(song), !Task.isCancelled else { return }
            motion = (id: song.id, url: u)
        }
        .animation(.appleBouncy, value: panel)
        .task(id: "\(touched.timeIntervalSince1970)-\(player.playing)") { await idle() }
        .sideSheet(isPresented: $sourcesOpen) { SourcesSheet().environment(model).environment(player).presentationDetents([.medium, .large]) }
        .sideSheet(item: Binding(get: { adding.map(SongBatch.init) }, set: { adding = $0?.songs })) { AddToListSheet(songs: $0.songs).environment(model) }
        .sideSheet(isPresented: $sleepOpen) { SleepTimerPage().environment(model).tint(Color(model.neutralAccent(dark: dark) ?? model.followAccent ?? Rgb(hex: model.accentColor))) }
        .sideSheet(isPresented: $fontOpen) { FontSheet().presentationDetents([.medium, .large]) }
        .onChange(of: player.current == nil) { _, gone in if gone { close() } }
        .onAppear { Haptics.land() }
        .onDisappear { Haptics.land() }
    }

    /// Only the sea has its own rule; the others take black on light and white on dark.
    private func tone(_ turn: Double) -> Rgb {
        let black = Rgb(r: 0.067, g: 0.067, b: 0.067)
        guard model.background == .sea else { return dark ? .white : black }
        func c(_ i: Ink) -> Rgb { i == .white ? .white : black }
        let p = plan.pair(dark: dark, mix: model.mix)
        return c(p.before.ink).mixed(c(p.after.ink), turn)
    }

    // MARK: idle

    private func idle() async {
        if !player.playing {
            // Between two songs nothing plays for a moment: that alone leaves them hidden.
            try? await Task.sleep(for: .milliseconds(1800))
            if !Task.isCancelled { hidden = false }
        } else if !hidden, !voiceOver {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, !fontOpen, !sourcesOpen, !sleepOpen, adding == nil, !menuOpen, axis == 0 { hidden = true }
        }
    }

    private func stir() { if Date().timeIntervalSince(touched) > 0.5 { touched = Date() } }

    private func lifted(_ d: DragGesture.Value) {
        // Hidden controls stay hidden through a sideways swipe.
        if hidden, abs(d.translation.width) > 12, abs(d.translation.width) > abs(d.translation.height) { return }
        if hidden { woken = Date() }
        hidden = false
        touched = Date()
    }

    /// While the controls are hidden a tap only brings them back.
    private func mayTap() -> Bool { !hidden && Date().timeIntervalSince(woken) > 0.35 }

    // MARK: drags
    // All in global coordinates: the page moves with the finger, and a local gesture would lose what it moved.

    private func pageDrag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { move($0, down: !lyricMode) }
            .onEnded { release($0, size) }
    }

    private func move(_ d: DragGesture.Value, down: Bool) {
        if axis == 0 { axis = abs(d.translation.width) > abs(d.translation.height) ? 1 : 2 }
        if axis == 1 { pull = CGSize(width: d.translation.width, height: 0) }
        if axis == 2, down { pull = CGSize(width: 0, height: max(0, d.translation.height)) }
    }

    /// A quarter of the way, or a flick after a real start, and it leaves; else it springs back.
    private func release(_ d: DragGesture.Value, _ size: CGSize) {
        let x = pull.width, y = pull.height, v = d.velocity
        axis = 0
        let out = abs(x) > size.width * 0.25 || y > size.height * 0.2 || (abs(v.width) > 350 && abs(x) > 20 && v.width * x > 0)
            || (v.height > 450 && y > 20)
        guard out else { withAnimation(.appleBouncy) { pull = .zero }; return }
        // Let go downwards: the page goes back into the play bar from where the finger left it.
        if x == 0 { close(); return }
        withAnimation(.easeOut(duration: 0.2)) {
            pull = x != 0 ? CGSize(width: x > 0 ? size.width * 1.1 : -size.width * 1.1, height: 0) : CGSize(width: 0, height: size.height * 1.1)
        } completion: { onClose() }
    }

    /// Back into the play bar, from wherever a drag has left the page.
    private func close() {
        withAnimation(.compose(0.9, 320)) { grown = 0; pull = .zero } completion: { onClose() }
    }

    /// The part of the screen the page covers: the play bar's capsule, growing to the whole screen.
    private var grownShape: some View {
        GeometryReader { m in
            let f = m.frame(in: .global)
            let screen = CGRect(origin: .zero, size: m.size)
            // Without a bar on screen (folded away, or opened from a link) it grows from the bottom edge.
            let bar = from.isEmpty ? CGRect(x: m.size.width * 0.1, y: m.size.height - 80, width: m.size.width * 0.8, height: 60)
                : from.offsetBy(dx: -f.minX, dy: -f.minY)
            let k = grown
            let r = CGRect(x: bar.minX + (screen.minX - bar.minX) * k, y: bar.minY + (screen.minY - bar.minY) * k,
                           width: bar.width + (screen.width - bar.width) * k, height: bar.height + (screen.height - bar.height) * k)
            RoundedRectangle(cornerRadius: bar.height / 2 * (1 - k), style: .continuous)
                .frame(width: r.width, height: r.height)
                .position(x: r.midX, y: r.midY)
        }
        .ignoresSafeArea()
    }

    /// On the cover (or the song row it becomes): sideways skips, up and down carry the cover between the
    /// two pages, its size following the finger; further down from the cover page is the page's own drag.
    private func artDrag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { d in
                if axis == 0 { axis = abs(d.translation.width) > abs(d.translation.height) ? 1 : 2; morphBase = morph }
                if axis == 1 { skip(d.translation.width, size.width) }
                if axis == 2 {
                    let to = morphBase - d.translation.height / (size.height * 0.55)
                    morph = min(1, max(0, to))
                    pull.height = morphBase == 0 ? max(0, d.translation.height) : 0
                }
            }
            .onEnded { d in
                skipped = false
                if axis == 2, pull.height == 0 {
                    axis = 0
                    let on = d.velocity.height < -350 ? true : d.velocity.height > 350 ? false : morphBase < 0.5 ? morph > 0.25 : morph > 0.75
                    if on != lyricMode { Haptics.threshold(); lyricMode = on }
                    withAnimation(.compose(0.8, 260)) { morph = on ? 1 : 0 }
                } else { release(d, size) }
            }
    }

    private func skip(_ travel: CGFloat, _ width: CGFloat) {
        guard !skipped, abs(travel) > width * 0.15 else { return }
        skipped = true
        Haptics.threshold()
        if travel < 0 { player.next() } else { player.skipBack() }
    }

    // MARK: top

    private func topBar(_ ink: Color) -> some View {
        HStack {
            Button { close() } label: { Image(systemName: "chevron.down").frame(width: 40, height: 40) }
                .glassEffect(.regular.interactive(), in: .circle).accessibilityLabel("收起")
            if player.roaming {
                // The style now playing; picking another restarts the roaming in it.
                Menu {
                    Section("网易云漫游") {
                        Picker("风格", selection: Binding(get: { model.roamMode.id }, set: { id in
                            if id != model.roamMode.id { model.roamMode = RoamMode.of(id); Task { await model.playRoam() } }
                        })) { ForEach(RoamMode.netease) { Text($0.label).tag($0.id) } }.pickerStyle(.inline).labelsHidden()
                    }
                } label: {
                    HStack(spacing: 2) { Text(model.roamMode.label); Image(systemName: "chevron.down").font(.system(size: 11)).opacity(0.7) }
                        .font(.system(size: 14, weight: .semibold)).padding(.horizontal, 12).frame(height: 40).contentShape(.rect)
                }
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            Spacer()
            HStack(spacing: 0) {
                Button { Haptics.toggle(); model.showTranslation.toggle() } label: {
                    Image(systemName: "translate").opacity(model.showTranslation ? 1 : 0.4).frame(width: 44, height: 40)
                }
                .accessibilityLabel(model.showTranslation ? "翻译：开" : "翻译：关")
                Button {
                    Haptics.toggle()
                    panel = panel == "list" ? "lyrics" : "list"
                    lyricMode = true
                } label: { Image(systemName: panel == "list" ? "quote.bubble" : "music.note.list").frame(width: 44, height: 40) }
                    .accessibilityLabel(panel == "list" ? "歌词" : "播放列表")
                order
                more
            }
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .font(.system(size: 17, weight: .medium))
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    /// 播放顺序: 列表循环, 随机播放, 单曲循环 in turn (漫游 and 单曲循环 while roaming).
    private var order: some View {
        let mode = player.roaming && player.repeatMode == .shuffle ? .all : player.repeatMode
        let roamOrder = player.roaming && mode == .all
        return Button {
            Haptics.toggle()
            let to = mode.next(roaming: player.roaming)
            player.repeatMode = to
            player.message = player.roaming && to == .all ? "漫游" : to.label
        } label: {
            Image(systemName: roamOrder ? "infinity" : mode.symbol).contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 40).contentShape(.rect)
        }
        .accessibilityLabel("播放顺序：\(roamOrder ? "漫游" : mode.label)")
    }

    /// 更多.
    private var more: some View {
        @Bindable var model = model
        return Menu {
            if let song = player.current {
                let on = model.liked.contains(song.id)
                Button(on ? "取消收藏" : "收藏到我喜欢", systemImage: on ? "heart.fill" : "heart") { Task { await model.toggleLike(song) } }
            }
            if let song = player.current, !Dj.isVoice(song.id) { Button("加入歌单…", systemImage: "text.badge.plus") { adding = [song] } }
            Button(action: { sleepOpen = true }) {
                let l = model.sleep.label()
                Label(l.isEmpty ? "睡眠定时" : "睡眠定时 · \(l)", systemImage: "moon.zzz")
            }
            Button("歌词与封面来源", systemImage: "arrow.left.arrow.right") { sourcesOpen = true }
            Button("投放与输出", systemImage: "airplayaudio") { routes.open() }
            Button("歌词字体", systemImage: "textformat.size") { fontOpen = true }
            Section {
                Picker("背景", selection: Binding(get: { model.background.family }, set: { model.background = model.background.with($0) })) {
                    ForEach(Background.Family.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu)
                if model.background.solidFamily {
                    Picker("随副歌变色", selection: $model.background) { Text("开").tag(Background.sea); Text("关").tag(Background.solid) }.pickerStyle(.menu)
                }
                Picker("深浅色", selection: $model.theme) { ForEach(ThemeMode.allCases) { Text($0.label).tag($0) } }.pickerStyle(.menu)
            }
            if player.roaming {
                Section {
                    Toggle("私人 DJ", systemImage: "person.wave.2", isOn: $model.djEnabled)
                    if model.djEnabled, !model.djVoices.isEmpty {
                        Picker("DJ 音色", selection: Binding(get: { model.djChosen }, set: { model.djVoice = $0; model.previewDj($0) })) { ForEach(model.djVoices) { Text($0.name).tag($0.id) } }.pickerStyle(.menu)
                    }
                }
            }
        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 40).contentShape(.rect) }
            .menuOrder(.fixed)
            // Opening it holds the controls up a while: a hide would close the list under the finger.
            .simultaneousGesture(TapGesture().onEnded {
                menuOpen = true
                touched = Date()
                Task { try? await Task.sleep(for: .seconds(12)); menuOpen = false; touched = Date() }
            })
            .accessibilityLabel("更多")
    }

    // MARK: middle

    /// One cover and one title for both pages: they grow, shrink and travel with `morph`.
    private func middle(_ tone: Rgb) -> some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, m = morph
            let mix = { (a: CGFloat, b: CGFloat) -> CGFloat in a + (b - a) * m }
            // The cover is as wide as the page allows, and gives way on short phones.
            let big = max(80, min(w - 64, h - 28 - 56)), top = max(0, (h - big - 84) / 2)
            let side = mix(big, 56), titleScale = mix(1, 17.0 / 22)
            let titleWidth = mix(w - 64, w - 124)
            ZStack(alignment: .topLeading) {
                if m > 0.02 {
                    lyricSide(tone, g.safeAreaInsets.top, g.size)
                        .opacity(min(1, max(0, (m - 0.35) / 0.65))).scaleEffect(0.94 + 0.06 * m).allowsHitTesting(m > 0.9)
                }
                artwork(mix(14, 8)).frame(width: side, height: side)
                    .scaleEffect(mix(player.playing || player.loading ? 1 : 0.82, 1))
                    .animation(.compose(0.62, 260), value: player.playing || player.loading)
                    .contentShape(.rect)
                    .onTapGesture { if mayTap() { Haptics.tick(); lyricMode.toggle() } }
                    .highPriorityGesture(artDrag(g.size))
                    .offset(x: mix((w - big) / 2, 28), y: mix(top, 8))
                Meta(size: 22, sub: 18, mayTap: mayTap).frame(width: titleWidth / titleScale, alignment: .leading)
                    .scaleEffect(titleScale, anchor: .topLeading)
                    .frame(width: titleWidth, height: 56, alignment: .topLeading)
                    .contentShape(.rect)
                    .onTapGesture { if mayTap() { Haptics.tick(); lyricMode.toggle() } }
                    .highPriorityGesture(artDrag(g.size))
                    .offset(x: mix(32, 96), y: mix(top + big + 28, 14))
            }
            .frame(width: w, height: h, alignment: .topLeading)
        }
    }

    /// 私人 DJ is talking: always the large page, its face in the cover's place.
    private var speaking: Bool { Dj.isVoice(player.current?.id ?? "") }

    private func artwork(_ radius: CGFloat) -> some View {
        // Inside its container, so the old cover is there to slide out.
        ZStack {
            Group {
                if speaking {
                    DjFace(mood: player.playing ? .speaking : player.loading ? .preparing : .idle, accent: model.coverTint ?? Rgb(hex: 0x555555), seed: player.current?.id ?? "")
                } else {
                    Cover(url: player.current?.artworkUrl ?? "", px: 800, radius: radius)
                        .overlay { if let motion, motion.id == player.current?.id { LoopVideo(url: motion.url, playing: player.playing).clipShape(.rect(cornerRadius: radius, style: .continuous)) } }
                }
            }
            .id(player.current?.id)
                .transition(.push(from: player.direction > 0 ? .trailing : .leading))
        }
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .shadow(color: .black.opacity(speaking ? 0 : 0.28), radius: 16, y: 8)
        .animation(.compose(0.86, 340), value: player.current?.id)
    }

    @ViewBuilder private func lyricSide(_ tone: Rgb, _ inset: CGFloat, _ size: CGSize) -> some View {
        if panel == "list" {
            QueuePanel(ink: Color(tone), mayTap: mayTap).padding(.top, 72).transition(.scale(scale: 0.96).combined(with: .opacity))
        } else {
            // Up to the screen's top edge, fading under the song row and the status bar.
            LyricView(ink: tone, topFade: inset + 80, mayTap: mayTap) { d, ended in
                if ended { release(d, size) } else { axis = 1; pull = CGSize(width: d.translation.width, height: 0) }
            }
            .ignoresSafeArea(edges: .top)
            .id(player.current?.id)
            .transition(.scale(scale: 0.96).combined(with: .opacity))
            .animation(.smooth(duration: 0.4), value: player.current?.id)
        }
    }

    // MARK: landscape

    /// A page of its own for landscape (Android): the left is all cover, as tall as the screen allows, and never
    /// changes size. Title, lyrics and controls share the right; the controls are one slim bar of glass over the
    /// lyrics' lower edge, so nothing but that edge moves when idle seconds put them away.
    private func landscape(_ tone: Rgb, _ size: CGSize) -> some View {
        let ink = Color(tone), cover = min(size.height - 32, size.width * 0.44), headH: CGFloat = 60
        return HStack(spacing: 0) {
            artwork(18).frame(width: cover, height: cover)
                .scaleEffect(player.playing || player.loading ? 1 : 0.92)
                .animation(.compose(0.62, 260), value: player.playing || player.loading)
                .contentShape(.rect)
                .onTapGesture { if mayTap() { Haptics.tick(); panel = panel == "list" ? "lyrics" : "list" } }
                .highPriorityGesture(artDrag(size))
                .padding(.leading, 20)
            ZStack(alignment: .top) {
                Group {
                    if panel == "list" {
                        QueuePanel(ink: ink, mayTap: mayTap).padding(.top, headH).padding(.bottom, hidden ? 0 : 90)
                    } else if !speaking {
                        LyricView(ink: tone, topFade: headH + 10, mayTap: mayTap, sideways: { d, ended in
                            if ended { release(d, size) } else { axis = 1; pull = CGSize(width: d.translation.width, height: 0) }
                        }, base: min(36, max(22, size.height / 13.5)))
                        .id(player.current?.id)
                        .padding(.bottom, hidden ? 0 : 90)
                    }
                }
                .transition(.scale(scale: 0.96).combined(with: .opacity))
                HStack(spacing: 8) {
                    Meta(size: 20, sub: 15, mayTap: mayTap).frame(maxWidth: .infinity, alignment: .leading)
                    if !hidden { landscapeActions.transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing))) }
                }
                .frame(height: headH)
                if !hidden {
                    HStack(spacing: 14) {
                        HStack(spacing: 0) {
                            control("backward.fill", "上一首", 22, feel: Haptics.tick) { player.previous() }.frame(width: 46)
                            control(player.playing || (player.loading && player.willPlay) ? "pause.fill" : "play.fill", player.playing ? "暂停" : "播放", 26) { player.toggle() }.frame(width: 46)
                            control("forward.fill", "下一首", 22, feel: Haptics.tick) { player.next() }.frame(width: 46)
                        }
                        SeekBar(ink: ink, marker: plan.changeEndMs, markerColor: plan.pair(dark: dark, mix: model.mix).after.color)
                    }
                    .frame(height: 62)
                    .padding(.leading, 14).padding(.trailing, 18).padding(.top, 4).padding(.bottom, 8)
                    .glassEffect(.clear.tint(ink.opacity(0.08)), in: .rect(cornerRadius: 26, style: .continuous))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if hidden { GlowProgress(ink: ink).frame(maxHeight: .infinity, alignment: .bottom).transition(.opacity) }
            }
            .padding(.leading, 28).padding(.trailing, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The top controls beside the title in landscape.
    private var landscapeActions: some View {
        HStack(spacing: 8) {
            if player.roaming {
                Menu {
                    Picker("风格", selection: Binding(get: { model.roamMode.id }, set: { id in
                        if id != model.roamMode.id { model.roamMode = RoamMode.of(id); Task { await model.playRoam() } }
                    })) { ForEach(RoamMode.netease) { Text($0.label).tag($0.id) } }.pickerStyle(.inline).labelsHidden()
                } label: {
                    Text(model.roamMode.label).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 12).frame(height: 40).contentShape(.rect)
                }
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            HStack(spacing: 0) {
                Button { Haptics.toggle(); model.showTranslation.toggle() } label: {
                    Image(systemName: "translate").opacity(model.showTranslation ? 1 : 0.4).frame(width: 44, height: 40)
                }
                .accessibilityLabel(model.showTranslation ? "翻译：开" : "翻译：关")
                Button { Haptics.toggle(); panel = panel == "list" ? "lyrics" : "list" } label: {
                    Image(systemName: panel == "list" ? "quote.bubble" : "music.note.list").frame(width: 44, height: 40)
                }
                .accessibilityLabel(panel == "list" ? "歌词" : "播放列表")
                order
                more
                Button { close() } label: { Image(systemName: "chevron.down").frame(width: 44, height: 40) }.accessibilityLabel("收起")
            }
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .font(.system(size: 17, weight: .medium))
        .buttonStyle(.plain)
    }

    // MARK: controls

    private func controls(_ ink: Color) -> some View {
        VStack(spacing: 0) {
            SeekBar(ink: ink, marker: plan.changeEndMs, markerColor: plan.pair(dark: dark, mix: model.mix).after.color)
            HStack(spacing: 0) {
                control("backward.fill", "上一首", feel: Haptics.tick) { player.previous() }
                control(player.playing || (player.loading && player.willPlay) ? "pause.fill" : "play.fill", player.playing ? "暂停" : "播放", 40) { player.toggle() }
                control("forward.fill", "下一首", feel: Haptics.tick) { player.next() }
            }
            .frame(height: 84)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .glassEffect(.clear.tint(ink.opacity(0.08)), in: .rect(cornerRadius: 30, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private func control(_ symbol: String, _ label: String, _ size: CGFloat = 34, feel: @escaping @MainActor () -> Void = Haptics.confirm, _ run: @escaping () -> Void) -> some View {
        Button { feel(); run() } label: {
            Image(systemName: symbol).font(.system(size: size)).contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
        }
        .buttonStyle(PressGlow())
        .accessibilityLabel(label)
    }

    static func time(_ ms: Int) -> String { String(format: "%d:%02d", ms / 60_000, ms / 1000 % 60) }
}

/// How far the words have turned to their second ink, told to the page only when it changes.
private struct InkWatch: View {
    @Environment(Player.self) private var player
    let plan: SeaPlan
    let aspect: CGFloat
    @Binding var turn: Double

    var body: some View {
        let now = plan.inkTurn(plan.covered(player.positionMs), aspect: aspect)
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: now, initial: true) { turn = now }
    }
}

struct PressGlow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 1.18 : 1)
            .animation(.appleBouncy, value: configuration.isPressed)
    }
}

private struct Meta: View {
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model
    let size: CGFloat
    let sub: CGFloat
    let mayTap: () -> Bool

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.title ?? "").font(.system(size: size, weight: .bold))
                Text(player.current?.artist ?? "").font(.system(size: sub)).opacity(0.65)
                    .contentShape(.rect)
                    .onTapGesture {
                        let a = ArtistData.main(player.current?.artist ?? "")
                        if !a.isEmpty, mayTap() { Haptics.tick(); model.open(.artist(a, nil)) }
                    }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(player.current?.id)
            .transition(.push(from: player.direction > 0 ? .trailing : .leading))
        }
        .clipped()
        .animation(.compose(0.86, 380), value: player.current?.id)
    }
}

/// A thin track; it thickens while dragged. The dot is where the sea changes colour.
private struct SeekBar: View {
    @Environment(Player.self) private var player
    let ink: Color
    let marker: Int?
    let markerColor: Rgb
    @State private var drag: Double?

    var body: some View {
        let duration = max(1, player.durationMs)
        let fraction = drag ?? min(1, max(0, Double(player.positionMs) / Double(duration)))
        let mark = marker.map { min(1, max(0, Double($0) / Double(duration))) }
        let passed = mark.map { fraction >= $0 } ?? false
        let thick: CGFloat = drag == nil ? 5 : 10
        VStack(spacing: 0) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(ink.opacity(0.22)).frame(height: thick)
                    Capsule().fill(passed ? Color(markerColor).mix(with: ink, by: 0.45) : ink.opacity(0.85))
                        .frame(width: g.size.width * fraction, height: thick)
                        .animation(.easeInOut(duration: 1.3), value: passed)
                    if let mark {
                        Circle().fill(Color(markerColor)).overlay { Circle().stroke(ink.opacity(0.9), lineWidth: 1.5) }
                            .frame(width: 9, height: 9).offset(x: (g.size.width - 9) * mark)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .highPriorityGesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag = min(1, max(0, $0.location.x / g.size.width)) }
                    .onEnded { _ in if let d = drag { player.seek(Int(d * Double(duration))) }; drag = nil })
            }
            .frame(height: 32)
            .animation(.snappy, value: thick)
            .accessibilityElement()
            .accessibilityLabel("播放进度")
            .accessibilityValue(PlayerPage.time(Int(fraction * Double(duration))))
            .accessibilityAdjustableAction { player.seek(min(duration, max(0, player.livePositionMs + ($0 == .increment ? 15_000 : -15_000)))) }
            // The badge keeps its full width and stays centred; the times sit at the ends.
            HStack {
                Text(PlayerPage.time(Int(fraction * Double(duration))))
                Spacer(minLength: 0)
                Text("-" + PlayerPage.time(max(0, duration - Int(fraction * Double(duration)))))
            }
            .overlay { QualityBadge().fixedSize() }
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(ink.opacity(0.6))
            .frame(height: 30)
        }
    }
}

/// The quality the service actually granted; tapping it offers the others.
private struct QualityBadge: View {
    @Environment(Player.self) private var player
    @State private var options: [ProviderStore.Option] = []

    var body: some View {
        @Bindable var player = player
        if let s = player.stream {
            Menu {
                if !s.provider.isEmpty, options.count > 1 {
                    Section("自定义音源候选") {
                        let chosen = player.current.flatMap { player.streams.providers.picked($0.id) }
                        ForEach(options) { o in
                            Button { Haptics.confirm(); player.pickSource(o) } label: {
                                Label("\(o.candidate.title) · \(o.providerName) · \(Int(o.score)) 分", systemImage: o.id == chosen ? "checkmark" : "")
                            }
                        }
                    }
                }
                Section("实际：" + Quality.label(s.level)) {
                    Picker("音质", selection: $player.quality) { ForEach(Quality.levels, id: \.key) { Text($0.label).tag($0.key) } }.pickerStyle(.inline).labelsHidden()
                }
            } label: {
                Text(Quality.label(s.level) + (s.type.isEmpty ? "" : " · " + s.type.uppercased()) + (s.trial ? " · 试听" : "") + (s.via.isEmpty ? "" : " · 由\(s.via)播放") + "  ▾")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1).foregroundStyle(.primary)
                    .padding(.horizontal, 12).frame(height: 30).glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
            .task(id: s.url) { options = player.current.map { player.streams.providers.choices($0.id) } ?? [] }
        }
    }
}

/// The progress left behind when the controls hide: a thin line whose played part glows.
private struct GlowProgress: View {
    @Environment(Player.self) private var player
    let ink: Color

    var body: some View {
        GeometryReader { g in
            let w = g.size.width * min(1, max(0, Double(player.positionMs) / Double(max(1, player.durationMs))))
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(0.18)).frame(height: 3)
                Capsule().fill(ink.opacity(0.75)).frame(width: w, height: 6).blur(radius: 4)
                Capsule().fill(ink.opacity(0.95)).frame(width: w, height: 3)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 14)
        .padding(.horizontal, 28)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
    }
}

/// The queue in the lyrics' place. (播放历史 joins it when the history is built.)
private struct QueuePanel: View {
    @Environment(Player.self) private var player
    let ink: Color
    let mayTap: () -> Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { i, song in
                        HStack(spacing: 12) {
                            Cover(url: song.artworkUrl, px: 150, radius: 8).frame(width: 46, height: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.title).font(.system(size: 16, weight: i == player.index ? .bold : .regular))
                                Text(song.artist).font(.system(size: 13)).opacity(0.6)
                            }
                            .lineLimit(1)
                            Spacer(minLength: 0)
                            if i == player.index { Circle().fill(ink).frame(width: 8, height: 8) }
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 7)
                        .contentShape(.rect)
                        .onTapGesture { if mayTap() { Haptics.confirm(); player.jump(to: i) } }
                        .id(i)
                    }
                }
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(max(0, player.index - 2), anchor: .top) }
        }
    }
}

/// 歌词字体, adjusted live over the playing lyrics.
struct FontSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section("歌词") {
                    Picker("字重", selection: $model.lyricStyle.weight) { Text("常规").tag(400); Text("中等").tag(500); Text("粗").tag(700); Text("特粗").tag(900) }
                        .pickerStyle(.segmented)
                    LabeledContent("字号", value: String(format: "%.0f%%", model.lyricStyle.scale * 100))
                    Slider(value: $model.lyricStyle.scale, in: 0.75...1.4)
                    Picker("对齐", selection: $model.lyricStyle.center) { Text("左对齐").tag(false); Text("居中").tag(true) }.pickerStyle(.segmented)
                    Toggle("模糊", isOn: $model.lyricStyle.blur)
                }
                Section("歌词翻译") {
                    Toggle("显示", isOn: $model.showTranslation)
                    LabeledContent("字号", value: String(format: "%.0f%%", model.lyricStyle.translationScale * 100))
                    Slider(value: $model.lyricStyle.translationScale, in: 0.7...1.5)
                }
            }
            .navigationTitle("歌词字体")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Lyrics and cover sources for the playing song; a choice is remembered for it.
private struct SourcesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var found: [LyricOrigin: String] = [:]
    @State private var covers: [(label: String, url: String)]?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(LyricOrigin.allCases) { o in
                        let state = found[o] ?? "正在查找…"
                        Button { Haptics.confirm(); player.chooseLyrics(o); dismiss() } label: {
                            HStack {
                                Image(systemName: "checkmark").opacity(o == player.lyricOrigin ? 1 : 0)
                                Text(o.label)
                                Spacer()
                                Text(state).foregroundStyle(.secondary)
                            }
                        }
                        .foregroundStyle(.primary)
                        .disabled(!state.hasPrefix("逐"))
                    }
                    if let s = player.current, LyricService.lyricChoice(s.id) != nil { Button("恢复自动选择") { player.chooseLyrics(nil); dismiss() } }
                } header: { Text("歌词") } footer: { Text("这首歌对不上时换一个；选过的会记住，下次播放直接用。") }
                Section("封面") {
                    if let covers {
                        ScrollView(.horizontal) {
                            HStack(spacing: 12) {
                                ForEach(covers, id: \.url) { c in
                                    Button {
                                        Haptics.confirm()
                                        player.chooseCover(c.url == covers.first?.url ? nil : c.url)
                                        dismiss()
                                    } label: {
                                        VStack(spacing: 4) {
                                            Cover(url: c.url, radius: 14).frame(width: 86, height: 86)
                                                .overlay { if c.url == player.current?.artworkUrl { RoundedRectangle(cornerRadius: 14).stroke(.primary, lineWidth: 2) } }
                                            Text(c.label).font(.system(size: 12))
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    } else { Text("正在查找…").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("歌词与封面来源")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: player.current?.id) {
            guard let song = player.current else { return }
            let service = LyricService(api: model.api), own = player.ownArt[song.id] ?? song.artworkUrl
            found = [:]
            covers = nil
            await withTaskGroup(of: (LyricOrigin, String).self) { group in
                for o in LyricOrigin.allCases {
                    group.addTask {
                        let l = await service.lyrics(o, song)
                        return (o, l.map { ($0.wordTimed ? "逐字" : "逐行") + " · \($0.lines.count) 行" } ?? "没有")
                    }
                }
                for await (o, s) in group { found[o] = s }
            }
            covers = await service.covers(song, own: own)
        }
    }
}

/// Opens the system's output picker (AirPlay, Bluetooth) from a menu row.
@MainActor
final class RouteOpener {
    weak var picker: AVRoutePickerView?
    func open() { picker?.subviews.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside) }
}

private struct RouteHost: UIViewRepresentable {
    let opener: RouteOpener
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        v.alpha = 0.02
        opener.picker = v
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}
