import AVKit
import SwiftUI

// The phone player page's controls (iOS `PlayerPage.swift`), ported for the Mac player page:
// seek bar with the sea marker and quality badge, the idle glow line, 更多, the roam style picker,
// and the sheets 更多 opens. Desktop spec § Player page › Controls.

/// A thin track; it thickens while dragged. The dot is where the sea changes colour.
struct MacSeekBar: View {
    @Environment(Player.self) private var player
    let marker: Int?
    let markerColor: Rgb
    @State private var drag: Double?
    @State private var over = false

    var body: some View {
        let duration = max(1, player.durationMs)
        let fraction = drag ?? min(1, max(0, Double(player.positionMs) / Double(duration)))
        let mark = marker.map { min(1, max(0, Double($0) / Double(duration))) }
        let passed = mark.map { fraction >= $0 } ?? false
        let thick: CGFloat = drag != nil ? 10 : over ? 7 : 5
        VStack(spacing: 0) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.22)).frame(height: thick)
                    Capsule().fill(passed ? AnyShapeStyle(Color(markerColor).mix(with: .primary, by: 0.45)) : AnyShapeStyle(.primary.opacity(0.85)))
                        .frame(width: g.size.width * fraction, height: thick)
                        .animation(.easeInOut(duration: 1.3), value: passed)
                    if let mark {
                        Circle().fill(Color(markerColor)).overlay { Circle().stroke(.primary.opacity(0.9), lineWidth: 1.5) }
                            .frame(width: 9, height: 9).offset(x: (g.size.width - 9) * mark)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .onHover { over = $0 }
                .highPriorityGesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag = min(1, max(0, $0.location.x / g.size.width)) }
                    .onEnded { _ in if let d = drag { player.seek(Int(d * Double(duration))) }; drag = nil })
            }
            .frame(height: 24)
            .animation(.snappy, value: thick)
            .accessibilityElement()
            .accessibilityLabel("播放进度")
            .accessibilityValue(clock(Int(fraction * Double(duration))))
            // The badge keeps its full width and stays centred; the times sit at the ends.
            HStack {
                Text(clock(Int(fraction * Double(duration))))
                Spacer(minLength: 0)
                Text("-" + clock(max(0, duration - Int(fraction * Double(duration)))))
            }
            .overlay { MacQualityBadge().fixedSize() }
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(height: 28)
        }
    }
}

/// The quality the service actually granted; its menu offers the others (and the 自定义音源's other candidates).
struct MacQualityBadge: View {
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
                    .font(.system(size: 11, weight: .semibold)).lineLimit(1).foregroundStyle(.primary)
                    .padding(.horizontal, 10).frame(height: 24).glassEffect(.regular.interactive(), in: .capsule)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .task(id: s.url) { options = player.current.map { player.streams.providers.choices($0.id) } ?? [] }
        }
    }
}

/// The progress left behind when the controls hide: a thin line whose played part glows.
struct MacGlowProgress: View {
    @Environment(Player.self) private var player

    var body: some View {
        GeometryReader { g in
            let w = g.size.width * min(1, max(0, Double(player.positionMs) / Double(max(1, player.durationMs))))
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.18)).frame(height: 3)
                Capsule().fill(.primary.opacity(0.75)).frame(width: w, height: 6).blur(radius: 4)
                Capsule().fill(.primary.opacity(0.95)).frame(width: w, height: 3)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 14)
        .padding(.horizontal, 40)
        .padding(.bottom, 14)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(false)
    }
}

/// While roaming: the style now playing; picking another restarts the roaming in it.
struct MacRoamPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Picker("风格", selection: Binding(get: { model.roamMode.id }, set: { id in
                if id != model.roamMode.id { model.roamMode = RoamMode.of(id); Task { await model.playRoam() } }
            })) { ForEach(RoamMode.netease) { Text($0.label).tag($0.id) } }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 3) { Text(model.roamMode.label); Image(systemName: "chevron.down").font(.system(size: 10)).opacity(0.7) }
                .font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 34).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .glassEffect(.regular.interactive(), in: .capsule)
        .help("漫游风格")
    }
}

/// What 更多 opens.
enum MacPlayerSheet: Identifiable { case font, sources, add([Song])
    var id: String { switch self { case .font: "font"; case .sources: "sources"; case .add(let s): "add:" + s.map(\.id).joined(separator: ",") } }
}

/// 更多: the phone's menu, sleep timer left out (desktop spec § Player page).
struct MacMoreMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Binding var sheet: MacPlayerSheet?

    var body: some View {
        @Bindable var model = model
        Menu {
            if let song = player.current {
                let on = model.liked.contains(song.id)
                Button(on ? "取消收藏" : "收藏到我喜欢", systemImage: on ? "heart.fill" : "heart") { Task { await model.toggleLike(song) } }
                if !Dj.isVoice(song.id) { Button("加入歌单…", systemImage: "text.badge.plus") { sheet = .add([song]) } }
            }
            Button("歌词与封面来源", systemImage: "arrow.left.arrow.right") { sheet = .sources }
            Button("歌词字体", systemImage: "textformat.size") { sheet = .font }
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
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .medium)).frame(width: 40, height: 34).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .menuOrder(.fixed)
        .fixedSize()
        .help("更多")
        .task { if player.roaming { await model.loadDjVoices() } }
    }
}

/// The system's output picker (AirPlay, Bluetooth, this Mac's outputs).
struct MacRoutePicker: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.isRoutePickerButtonBordered = false
        return v
    }
    func updateNSView(_ v: AVRoutePickerView, context: Context) {}
}

/// 歌词字体, adjusted live over the playing lyrics.
struct MacFontSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        Form {
            Section("歌词") {
                Picker("字重", selection: $model.lyricStyle.weight) { Text("常规").tag(400); Text("中等").tag(500); Text("粗").tag(700); Text("特粗").tag(900) }
                    .pickerStyle(.segmented)
                LabeledContent("字号") {
                    Slider(value: $model.lyricStyle.scale, in: 0.75...1.4) { EmptyView() }
                    Text(String(format: "%.0f%%", model.lyricStyle.scale * 100)).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                Picker("对齐", selection: $model.lyricStyle.center) { Text("左对齐").tag(false); Text("居中").tag(true) }.pickerStyle(.segmented)
                Toggle("模糊", isOn: $model.lyricStyle.blur)
            }
            Section("歌词翻译") {
                Toggle("显示", isOn: $model.showTranslation)
                LabeledContent("字号") {
                    Slider(value: $model.lyricStyle.translationScale, in: 0.7...1.5) { EmptyView() }
                    Text(String(format: "%.0f%%", model.lyricStyle.translationScale * 100)).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        .navigationTitle("歌词字体")
    }
}

/// Lyrics and cover sources for the playing song; a choice is remembered for it.
struct MacSourcesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var found: [LyricOrigin: String] = [:]
    @State private var covers: [(label: String, url: String)]?

    var body: some View {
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
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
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
                                        CoverImage(url: c.url, px: 200, radius: 12).frame(width: 86, height: 86)
                                            .overlay { if c.url == player.current?.artworkUrl { RoundedRectangle(cornerRadius: 12).stroke(.primary, lineWidth: 2) } }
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
        .formStyle(.grouped)
        .frame(width: 480, height: 460)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        .navigationTitle("歌词与封面来源")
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

/// 加入歌单: every list the songs can go into, per platform (the phone's `AddToListSheet`).
struct MacAddToList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let songs: [Song]
    @State private var making = false
    @State private var name = ""

    var body: some View {
        List {
            ForEach([("gluspot", "本地", "只加到本地；是否同步到平台，看「歌单管理 → 同步权限」"), ("netease", "网络平台 · 网易云音乐", "直接加到平台，本地对应的歌单也会加上"),
                     ("qq", "网络平台 · QQ 音乐", "直接加到平台，本地对应的歌单也会加上")], id: \.0) { p, label, note in
                let all = model.targets(p)
                if !all.isEmpty || p == "gluspot" {
                    Section {
                        if p == "gluspot" { Button("新建歌单", systemImage: "plus") { making = true } }
                        ForEach(all) { t in
                            Button { Haptics.confirm(); Task { await model.add(songs, to: t) }; dismiss() } label: {
                                Text(t.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: { Text(label) } footer: { Text(note) }
                }
            }
        }
        .frame(width: 420, height: 480)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        .navigationTitle(songs.count == 1 ? "加入歌单" : "\(songs.count) 首加入歌单")
        .alert("新建歌单", isPresented: $making) {
            TextField("歌单名", text: $name)
            Button("新建") {
                let id = model.createGs(name)
                Task { await model.add(songs, to: AppModel.Target(key: "gs:\(id)", platform: "gluspot", name: model.listName(id), playlistId: id)) }
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }
}

/// The translate mark (Windows `local/translation_icon.py`, from the supplied 1024 viewBox path): two arcs,
/// 中 and A. Each toggle turns the whole mark half a turn clockwise; the arcs turn with it, the letters ride
/// the circle and stay upright, so on and off are told apart by where 中 and A sit.
struct TranslateMark: Shape {
    /// One unit is half a turn; 2 looks the same as 0.
    var progress: Double
    var animatableData: Double { get { progress } set { progress = newValue } }

    func path(in rect: CGRect) -> Path {
        let deg = progress * 180, c = CGPoint(x: 512, y: 512)
        func spun(_ p: CGPoint) -> CGPoint {
            let a = deg * .pi / 180, x = p.x - c.x, y = p.y - c.y
            return CGPoint(x: c.x + x * cos(a) - y * sin(a), y: c.y + x * sin(a) + y * cos(a))
        }
        let fit = CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 1024, y: rect.height / 1024)
        let turn = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: deg * .pi / 180).translatedBy(x: -c.x, y: -c.y)
        func slid(_ p: Path) -> Path {
            let from = p.boundingRect, to = spun(CGPoint(x: from.midX, y: from.midY))
            return p.applying(CGAffineTransform(translationX: to.x - from.midX, y: to.y - from.midY))
        }
        var out = Path()
        out.addPath(Self.arcLower.applying(turn).applying(fit))
        out.addPath(Self.arcUpper.applying(turn).applying(fit))
        out.addPath(slid(Self.zhong).applying(fit))
        out.addPath(slid(Self.aye).applying(fit))
        return out
    }

    private static let source = "M213.333333 640v85.333333a85.333333 85.333333 0 0 0 78.933334 85.12L298.666667 810.666667h128v85.333333H298.666667a170.666667 170.666667 0 0 1-170.666667-170.666667v-85.333333h85.333333z m554.666667-213.333333l187.733333 469.333333h-91.946666l-51.242667-128h-174.506667l-51.157333 128h-91.904L682.666667 426.666667h85.333333z m-42.666667 123.093333L672.128 682.666667h106.325333L725.333333 549.76zM341.333333 85.333333v85.333334h170.666667v298.666666H341.333333v128H256v-128H85.333333V170.666667h170.666667V85.333333h85.333333z m384 42.666667a170.666667 170.666667 0 0 1 170.666667 170.666667v85.333333h-85.333333V298.666667a85.333333 85.333333 0 0 0-85.333334-85.333334h-128V128h128zM256 256H170.666667v128h85.333333V256z m170.666667 0H341.333333v128h85.333334V256z"
    // In the source: lower-left arc, A, A's hole, 中, upper-right arc, the two holes in 中.
    private static let parts = SvgPath.subpaths(source)
    private static let arcLower = parts[0], arcUpper = parts[4]
    private static let aye: Path = { var p = parts[1]; p.addPath(parts[2]); return p }()
    private static let zhong: Path = { var p = parts[3]; p.addPath(parts[5]); p.addPath(parts[6]); return p }()
}

/// The few SVG path commands the translate mark uses (M L H V A Z, absolute and relative), one Path per move.
enum SvgPath {
    static func subpaths(_ d: String) -> [Path] {
        let rx = try! NSRegularExpression(pattern: #"[MmLlHhVvAaZz]|[-+]?(?:\d*\.\d+|\d+)(?:[eE][-+]?\d+)?"#)
        let ns = d as NSString
        let tokens = rx.matches(in: d, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
        var i = 0, cmd = "", x = 0.0, y = 0.0, sx = 0.0, sy = 0.0
        var out: [Path] = []
        func num() -> Double { defer { i += 1 }; return Double(tokens[i]) ?? 0 }
        while i < tokens.count {
            if tokens[i].first!.isLetter { cmd = tokens[i]; i += 1 }
            let rel = cmd == cmd.lowercased(), op = cmd.lowercased()
            switch op {
            case "m":
                var nx = num(), ny = num()
                if rel, !out.isEmpty { nx += x; ny += y }
                x = nx; y = ny; sx = x; sy = y
                var p = Path(); p.move(to: CGPoint(x: x, y: y)); out.append(p)
                cmd = rel ? "l" : "L"
            case "z":
                out[out.count - 1].closeSubpath(); x = sx; y = sy
            case "l":
                var nx = num(), ny = num(); if rel { nx += x; ny += y }
                x = nx; y = ny; out[out.count - 1].addLine(to: CGPoint(x: x, y: y))
            case "h":
                let n = num(); x = rel ? x + n : n; out[out.count - 1].addLine(to: CGPoint(x: x, y: y))
            case "v":
                let n = num(); y = rel ? y + n : n; out[out.count - 1].addLine(to: CGPoint(x: x, y: y))
            case "a":
                let r1 = num(), r2 = num(), phi = num(), large = num() != 0, sweep = num() != 0
                var nx = num(), ny = num(); if rel { nx += x; ny += y }
                for q in arc(x, y, r1, r2, phi, large, sweep, nx, ny) { out[out.count - 1].addLine(to: q) }
                x = nx; y = ny
            default: i += 1
            }
        }
        return out
    }

    /// Endpoint arc to points (SVG implementation notes, F.6.5).
    private static func arc(_ x1: Double, _ y1: Double, _ rxIn: Double, _ ryIn: Double, _ phiDeg: Double, _ large: Bool, _ sweep: Bool,
                            _ x2: Double, _ y2: Double, steps: Int = 64) -> [CGPoint] {
        if hypot(x1 - x2, y1 - y2) < 1e-6 { return [] }
        var rx = abs(rxIn), ry = abs(ryIn)
        if rx < 1e-6 || ry < 1e-6 { return [CGPoint(x: x2, y: y2)] }
        let phi = phiDeg * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (x1 - x2) / 2, dy = (y1 - y2) / 2, x1p = cp * dx + sp * dy, y1p = -sp * dx + cp * dy
        let lam = x1p * x1p / (rx * rx) + y1p * y1p / (ry * ry)
        if lam > 1 { rx *= lam.squareRoot(); ry *= lam.squareRoot() }
        let sign: Double = large == sweep ? -1 : 1
        let numer = max(0, rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p), denom = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        let coef = denom == 0 ? 0 : sign * (numer / denom).squareRoot()
        let cxp = coef * rx * y1p / ry, cyp = -coef * ry * x1p / rx
        let cx = cp * cxp - sp * cyp + (x1 + x2) / 2, cy = sp * cxp + cp * cyp + (y1 + y2) / 2
        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let n = hypot(ux, uy) * hypot(vx, vy), a = n == 0 ? 0 : acos(max(-1, min(1, (ux * vx + uy * vy) / n)))
            return ux * vy - uy * vx < 0 ? -a : a
        }
        let t1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var dt = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep, dt > 0 { dt -= 2 * .pi } else if sweep, dt < 0 { dt += 2 * .pi }
        return (1...steps).map { k in
            let t = t1 + dt * Double(k) / Double(steps)
            return CGPoint(x: cx + rx * cp * cos(t) - ry * sp * sin(t), y: cy + rx * sp * cos(t) + ry * cp * sin(t))
        }
    }
}

/// The translation toggle with the turning mark; each click turns it on, clockwise.
struct MacTranslateButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @State private var turn: Double?

    var body: some View {
        let on = model.showTranslation
        Button {
            Haptics.toggle()
            withAnimation(.spring(duration: 0.5, bounce: 0)) { turn = (turn ?? (on ? 1 : 0)) + 1 }
            withAnimation(MacLyricsView.toggle) { model.showTranslation.toggle() }
        } label: {
            // The page's ink (white over a dark mix, black over a light one), not the glass's grey:
            // full and on a soft plate when on, dimmed when off.
            let ink: Color = scheme == .dark ? .white : .black
            TranslateMark(progress: turn ?? (on ? 1 : 0))
                .fill(ink.opacity(on ? 1 : 0.42), style: FillStyle(eoFill: true))
                .frame(width: 17, height: 17)
                .frame(width: 34, height: 28)
                .background(Capsule().fill(ink.opacity(on ? 0.14 : 0)))
                .frame(width: 40, height: 34)
                .contentShape(.rect)
                .animation(.easeOut(duration: 0.2), value: on)
        }
        .buttonStyle(.plain)
        .help(on ? "翻译：开" : "翻译：关")
        .accessibilityLabel(on ? "翻译：开" : "翻译：关")
    }
}
