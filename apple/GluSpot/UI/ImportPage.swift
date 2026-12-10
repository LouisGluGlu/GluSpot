import SwiftUI
import UniformTypeIdentifiers

private func stateColor(_ s: MatchState) -> Color {
    switch s {
    case .exact: Color(Rgb(hex: 0x2FB36D))
    case .likely: Color(Rgb(hex: 0xE5A100))
    case .source: Color(Rgb(hex: 0x00A1D6))
    case .none: Color(Rgb(hex: 0xE5484D))
    default: .secondary
    }
}

/// m:ss, empty without a length.
private func length(_ ms: Int) -> String { ms <= 0 ? "" : String(format: "%d:%02d", ms / 60_000, ms / 1000 % 60) }

private func shortDate(_ ms: Int) -> String { Date(timeIntervalSince1970: Double(ms) / 1000).formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()) }

/// 歌单管理 (Android ImportPage): new lists from links, files or text; what is being matched; where the lists
/// here come from; when imported lists are read again; and the rest of managing them.
struct ImportPage: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var text = ""
    @State private var picking = false
    @State private var manageOpen = false

    var body: some View {
        let im = model.importer!
        List {
            if !im.reading.isEmpty {
                VStack(spacing: 4) { Orbit(reading: im.reading); Text("正在读取 \(im.reading)").font(.system(size: 18, weight: .bold)) }
                    .frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowInsets(EdgeInsets()).transition(.opacity)
            }
            ForEach(im.errors, id: \.self) { Text($0).font(.system(size: 13)).foregroundStyle(.red) }.listRowBackground(Color.clear)
            if !im.sessions.isEmpty {
                Section("待处理") {
                    ForEach(im.sessions) { s in
                        NavigationLink(value: Route.session(s.id)) {
                            HStack(spacing: 12) {
                                Collage(arts: s.rows.map(\.art).filter { !$0.isEmpty }).frame(width: 56, height: 56)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.list.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                    Text("\(s.list.platform) · " + (s.phase == "match" ? "匹配 \(s.done)/\(s.rows.count)" : s.phase == "source" ? "正在用自定义音源匹配" : s.phase == "stored" ? "已导入" : "等你确认"))
                                        .font(.system(size: 12)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if s.phase == "match" || s.phase == "source" { CatLoader().frame(width: 34, height: 34) }
                            }
                        }
                        .swipeActions { Button("移除", role: .destructive) { im.drop(s) } }
                    }
                }
            }
            sources(im)
            Section {
                Picker("自动同步", selection: Binding(get: { im.mode }, set: { im.mode = $0; Haptics.tick() })) {
                    Text("手动").tag("off"); Text("每次打开").tag("open"); Text("每隔一段时间").tag("every"); Text("每天定时").tag("daily")
                }
                if im.mode == "every" { Stepper("每 \(im.hours >= 24 && im.hours % 24 == 0 ? "\(im.hours / 24) 天" : "\(im.hours) 小时")", value: Binding(get: { im.hours }, set: { im.hours = $0 }), in: 1...168, step: im.hours >= 24 ? 24 : 1) }
                if im.mode == "daily" {
                    DatePicker("每天", selection: Binding(get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(im.at) * 60) },
                                                        set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); im.at = (c.hour ?? 8) * 60 + (c.minute ?? 0) }), displayedComponents: .hourAndMinute)
                }
                Button { Task { let n = await im.syncNow(); model.toast(n < 0 ? "没有需要同步的歌单" : "导入的歌单已同步，新增 \(n) 首") } } label: {
                    LabeledContent("立即同步", value: im.syncing ? "同步中…" : im.lastSync > 0 ? Date(timeIntervalSince1970: im.lastSync).formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()) + " · " + im.lastResult : "从未同步")
                }
                .disabled(im.syncing)
            } header: { Text("自动同步") } footer: {
                Text("重新读取导入的链接，只加入新歌。iOS 不让应用在后台随时运行，所以到时间后会在你下次打开 GluSpot 时同步。")
            }
            Section("更多") {
                Button("同步权限、云同步与已删除", systemImage: "gearshape") { manageOpen = true }
            }
            Section {} footer: {
                Text("支持汽水、网易云、QQ 音乐、酷狗、酷我、Apple Music、Spotify 的公开歌单链接，以及 CSV / M3U / TXT 文件（Soundiiz、TuneMyMusic、Exportify 导出的都可以）。只读取歌名等信息，不登录对方平台，也不下载对方的音频。私密歌单请先设为公开，或导出成文件。Spotify 链接最多前 100 首。")
            }
        }
        .animation(.appleSmooth, value: im.reading)
        .barsPage()
        .navigationTitle("歌单管理")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .pageActions {
            Button("新增歌单", systemImage: "plus") { Haptics.confirm(); adding = true }
        }
        .sideSheet(isPresented: $adding) { addSheet(im) }
        .sideSheet(isPresented: $manageOpen) { ManageSheet() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText, .m3uPlaylist, .data], allowsMultipleSelection: true) { result in
            for url in (try? result.get()) ?? [] {
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                guard let d = try? Data(contentsOf: url), d.count < 8 << 20 else { continue }
                // Not UTF-8: most likely GB18030 (Chinese Windows).
                let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
                im.readFile(url.lastPathComponent, String(data: d, encoding: .utf8) ?? String(data: d, encoding: gb) ?? "")
            }
        }
        .task { await im.opened() }
    }

    private func addSheet(_ im: ImportCenter) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("粘贴或输入一个歌单链接，也可以每行一首：歌名 - 歌手").font(.system(size: 13)).foregroundStyle(.secondary)
                // The system's own paste button: no question about the clipboard; a link goes straight in.
                PasteButton(payloadType: String.self) { got in
                    guard let t = got.first else { return }
                    Task { @MainActor in
                        if PlaylistImport.links(t).isEmpty { text = t } else { Haptics.confirm(); adding = false; _ = im.read(t) }
                    }
                }
                .buttonBorderShape(.capsule)
                TextEditor(text: $text).frame(minHeight: 110, maxHeight: 200).padding(10).scrollContentBackground(.hidden)
                    .background(.primary.opacity(0.06), in: .rect(cornerRadius: 22, style: .continuous))
                HStack(spacing: 10) {
                    Button { adding = false; picking = true } label: { Text("选文件").frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large)
                    Button {
                        guard !text.trimmed.isEmpty else { return }
                        Haptics.confirm()
                        let t = text
                        text = ""
                        adding = false
                        _ = im.read(t)
                    } label: { Text("识别").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                Spacer()
            }
            .padding(20)
            .navigationTitle("新增歌单")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .presentationDetents([.medium])
    }

    /// Where the lists here come from: accounts first, then links.
    @ViewBuilder private func sources(_ im: ImportCenter) -> some View {
        let lists = model.gsLists
        ForEach(["netease", "qq", "soda", "kugou", "kuwo", "apple", "spotify", "file"], id: \.self) { p in
            let accounts = lists.filter { $0.sources.count == 1 && $0.sources[0].platform == p && $0.sources[0].url.isEmpty }
            let links = im.records.filter { ImportCenter.code($0.platform) == p }
            if !accounts.isEmpty || !links.isEmpty {
                Section {
                    ForEach(accounts) { l in
                        NavigationLink(value: Route.gs(l.id)) {
                            row(l.name, "\(l.count) 首" + (l.sources[0].readAt > 0 ? " · " + shortDate(l.sources[0].readAt) + " 读取" : ""), l.liveSongs.map(\.art).filter { !$0.isEmpty }.isEmpty ? [l.sourceArt] : l.liveSongs.map(\.art), alive: true, fresh: 0)
                        }
                    }
                    ForEach(links) { r in
                        NavigationLink(value: Route.record(r.gsId)) {
                            row(r.name, "\(r.rows.count) 首 · " + shortDate(r.at) + (!r.seen && r.fresh == 0 ? " · 无变动" : ""), r.rows.map(\.art).filter { !$0.isEmpty }, alive: im.alive(r), fresh: r.seen ? 0 : max(0, r.fresh))
                        }
                    }
                } header: { HStack(spacing: 8) { Marks(platforms: [p]); Text(PlatformSync.name(p)) } }
            }
        }
        if model.account == nil || model.qqAccount == nil {
            Section {
                if model.account == nil { Button("登录网易云音乐") { model.login = .netease } }
                if model.qqAccount == nil { Button("登录 QQ 音乐") { model.login = .qq } }
            } footer: { Text("登录后，账号里的歌单会自动出现在这里。") }
        }
    }

    private func row(_ name: String, _ sub: String, _ arts: [String], alive: Bool, fresh: Int) -> some View {
        HStack(spacing: 12) {
            Collage(arts: arts).frame(width: 48, height: 48).opacity(alive ? 1 : 0.4)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1).strikethrough(!alive)
                Text(alive ? sub : "已删除").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if fresh > 0 { Text("新增 \(fresh)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3).background(stateColor(.exact), in: .capsule) }
        }
    }
}

/// Up to four covers as one square.
struct Collage: View {
    let arts: [String]
    var body: some View {
        let a = Array(arts.prefix(4))
        Group {
            if a.isEmpty { GeometryReader { g in CatIdle().padding(g.size.width * 0.14) }.background(Color.secondary.opacity(0.15)) }
            else if a.count < 4 { Cover(url: a.first ?? "", px: 200, radius: 0) }
            else {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { Cover(url: a[0], px: 120, radius: 0); Cover(url: a[1], px: 120, radius: 0) }
                    GridRow { Cover(url: a[2], px: 120, radius: 0); Cover(url: a[3], px: 120, radius: 0) }
                }
            }
        }
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
    }
}

private struct Filter: View {
    let label: String
    let n: Int
    let color: Color
    let on: Bool
    let tap: () -> Void
    var body: some View {
        Button { Haptics.tick(); tap() } label: {
            HStack(spacing: 5) { Text(label).fontWeight(on ? .semibold : .regular); Text("\(n)").fontWeight(.bold).foregroundStyle(color).contentTransition(.numericText()) }
                .font(.system(size: 13)).foregroundStyle(on ? color : .primary)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(on ? color.opacity(0.18) : Color.primary.opacity(0.06), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

/// The share of each state, as one bar.
private struct Proportion: View {
    let parts: [(MatchState, Int)]
    var body: some View {
        let total = max(1, parts.reduce(0) { $0 + $1.1 })
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(parts.filter { $0.1 > 0 }, id: \.0) { s, n in
                    Capsule().fill(s == .waiting || s == .working ? Color.primary.opacity(0.12) : stateColor(s)).frame(width: max(4, g.size.width * CGFloat(n) / CGFloat(total) - 2))
                }
            }
            .animation(.appleSmooth, value: parts.map(\.1))
        }
        .frame(height: 8)
    }
}

/// A list being matched: every song, what was found for it, and the choice to change it.
struct SessionPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.nav) private var nav
    let session: ImportSession
    @State private var filter = "all"
    @State private var opened: Int?
    @State private var flying = false

    /// Back to where it was opened from (the pane's path in landscape).
    private func leave() { if let nav { nav.pop() } else { dismiss() } }

    var body: some View {
        let s = session, im = model.importer!
        let rows = s.rows.filter { filter == "all" ? true : filter == "here" ? !$0.inLibrary.isEmpty : $0.state.rawValue == filter }
        List {
            Section {
                VStack(spacing: 6) {
                    let at = s.phase == "source" ? (s.rows.firstIndex { $0.state == .working } ?? max(0, s.rows.count - 1)) : min(max(0, s.done - 1), max(0, s.rows.count - 1))
                    if !s.rows.isEmpty { CoverReel(rows: s.rows, at: at, size: 138) }
                    if s.phase == "match" || s.phase == "source" {
                        Text(s.phase == "source" ? "正在用自定义音源匹配没找到的歌" : "正在逐首比对  \(s.done) / \(s.rows.count)").font(.system(size: 15, weight: .semibold)).contentTransition(.numericText())
                        ProgressView(value: s.rows.isEmpty ? 1 : Double(s.done) / Double(s.rows.count)).padding(.horizontal, 48).animation(.easeOut(duration: 0.3), value: s.done)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Proportion(parts: MatchState.allCases.map { ($0, s.count($0)) })
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Filter(label: "全部", n: s.rows.count, color: .primary, on: filter == "all") { filter = "all" }
                            Filter(label: "曲库已有", n: s.rows.filter { !$0.inLibrary.isEmpty }.count, color: .accentColor, on: filter == "here") { filter = "here" }
                            ForEach([MatchState.exact, .likely, .source, .none], id: \.self) { m in Filter(label: m.label, n: s.count(m), color: stateColor(m), on: filter == m.rawValue) { filter = m.rawValue } }
                        }
                    }
                    if !s.note.isEmpty { Text(s.note).font(.system(size: 13)).foregroundStyle(stateColor(.likely)) }
                }
            } footer: { if s.list.total > s.rows.count { Text("原歌单 \(s.list.total) 项，视频等读不到") } }
            ForEach(rows) { r in
                RowCard(session: s, row: r, open: opened == r.n) { Haptics.tick(); withAnimation(.appleSmooth) { opened = opened == r.n ? nil : r.n } }
            }
            if rows.isEmpty { Text("这一类没有歌曲").foregroundStyle(.secondary) }
        }
        .overlay {
            if flying {
                ImportFlight(session: s) { open in
                    let id = s.storedId
                    im.drop(s)
                    if open { nav?.replace(.gs(id)) } else { leave() }
                }
                .transition(.opacity)
            }
        }
        #if os(iOS)
        .toolbar(flying ? .hidden : .visible, for: .navigationBar)
        #endif
        .navigationTitle(s.list.name)
        .navigationSubtitle("\(s.list.platform) · \(s.rows.count) 首")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .barsPage()
        .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: 70) }
        .overlay(alignment: .bottom) {
            if s.phase != "stored" {
                HStack(spacing: 10) {
                    Button("不要了") { im.drop(s); leave() }.buttonStyle(.bordered).controlSize(.large)
                    Button(s.phase == "ready" ? "导入 \(s.rows.filter { !$0.skip }.count) 首" : "不等了，直接导入") {
                        Haptics.confirm()
                        im.store(s)
                        if s.phase == "stored" { withAnimation(.easeOut(duration: 0.26)) { flying = true } }
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large).disabled(!s.rows.contains { !$0.skip })
                }
                .padding(10)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, player.current == nil ? 100 : 172)
            }
        }
    }
}

private struct RowCard: View {
    @Environment(AppModel.self) private var model
    let session: ImportSession
    let row: MatchRow
    let open: Bool
    let tap: () -> Void

    var body: some View {
        let r = row, im = model.importer!
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Cover(url: r.art, px: 150, radius: 10).frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.track.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text([r.track.artist, r.track.album].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    HStack(spacing: 6) {
                        if !r.inLibrary.isEmpty { tag("曲库已有 · \(r.inLibrary)", .accentColor) }
                        if let p = r.pick { tag(ImportCenter.platformName(p.platform) + " \(p.score)%", stateColor(r.state)) }
                    }
                }
                Spacer(minLength: 8)
                Group {
                    switch r.state {
                    case .working: CatLoader().frame(width: 28, height: 28)
                    case .waiting: Circle().fill(.primary.opacity(0.12)).frame(width: 10, height: 10)
                    default:
                        Text(r.state == .exact ? "✓" : r.state == .likely ? "≈" : r.state == .source ? "↻" : "?").font(.system(size: 13, weight: .black)).foregroundStyle(.white)
                            .frame(width: 24, height: 24).background(stateColor(r.state), in: .circle).transition(.scale.combined(with: .opacity))
                    }
                }
                .animation(.appleBouncy, value: r.state)
            }
            if open, r.state != .waiting, r.state != .working {
                HStack(alignment: .top) {
                    side(session.list.platform, r.track.title, r.track.artist, r.track.durationMs, r.track.art)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary).padding(.top, 40)
                    if let o = r.pick { side(ImportCenter.platformName(o.platform) + " · \(o.score)%", o.song.title, o.song.artist, o.song.durationMs, o.song.artworkUrl.isEmpty ? r.track.art : o.song.artworkUrl) }
                    else { VStack(spacing: 8) { Cover(url: "", radius: 14).frame(width: 92, height: 92); Text("没有找到\n导入后播放时再按歌名找").font(.system(size: 12)).multilineTextAlignment(.center).foregroundStyle(.secondary) }.frame(maxWidth: .infinity) }
                }
                let others = r.options.filter { $0 != r.pick }
                if !others.isEmpty { Text("换成这些").font(.system(size: 12)).foregroundStyle(.secondary) }
                ForEach(others, id: \.self) { o in
                    Button { Haptics.tick(); im.choose(session, r.n, o) } label: {
                        HStack(spacing: 10) {
                            Cover(url: o.song.artworkUrl, px: 100, radius: 8).frame(width: 38, height: 38)
                            VStack(alignment: .leading) {
                                Text(o.song.title).font(.system(size: 13)).lineLimit(1)
                                Text([o.song.artist, o.song.album, length(o.song.durationMs)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            tag(ImportCenter.platformName(o.platform) + " \(o.score)%", .secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                HStack(spacing: 8) {
                    Button(r.skip ? "恢复导入" : "不导入") { im.skip(session, r.n, !r.skip) }
                    if !r.options.contains(where: { $0.platform == "ext" }), !model.providers.active.isEmpty { Button("用自定义音源匹配") { im.findOnProviders(session, r.n) } }
                    if r.pick != nil { Button("都不对") { im.choose(session, r.n, nil) } }
                }
                .buttonStyle(.bordered).font(.system(size: 13))
            }
        }
        .opacity(r.skip ? 0.45 : 1)
        .contentShape(.rect)
        .onTapGesture(perform: tap)
    }

    private func tag(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 11, weight: .semibold)).foregroundStyle(c).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2).background(c.opacity(0.13), in: .rect(cornerRadius: 6))
    }

    private func side(_ from: String, _ title: String, _ artist: String, _ ms: Int, _ art: String) -> some View {
        VStack(spacing: 4) {
            Cover(url: art, px: 250, radius: 14).frame(width: 92, height: 92)
            Text(from).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
            Text([artist, length(ms)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

/// What an import brought, and bringing it up to date.
struct RecordPage: View {
    @Environment(AppModel.self) private var model
    let gsId: String
    @State private var filter: MatchState?
    @State private var onlyNew = true

    var body: some View {
        let im = model.importer!
        if let r = im.records.first(where: { $0.gsId == gsId }) {
            let here = im.alive(r)
            List {
                Section {
                    if here {
                        NavigationLink("打开歌单", value: Route.gs(r.gsId))
                        if !r.url.isEmpty {
                            Button("更新") { Haptics.confirm(); _ = im.update(r) }.disabled(!im.reading.isEmpty)
                            Toggle("参与自动同步", isOn: Binding(get: { r.sync }, set: { im.setSync(r, $0); Haptics.toggle() }))
                        }
                    } else {
                        Text("这个歌单已被删除，自动同步会跳过它。").foregroundStyle(.red)
                        if im.restorable(r) { Button("恢复歌单") { Haptics.confirm(); im.restore(r) } }
                        if !r.url.isEmpty { Button("重新导入") { Haptics.confirm(); _ = im.read(r.url) } }
                    }
                    Button("移除记录", role: .destructive) { im.forget(r) }
                }
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Proportion(parts: MatchState.allCases.map { ($0, r.count($0)) })
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                if r.fresh > 0 { Filter(label: "本次新增", n: r.fresh, color: stateColor(.exact), on: onlyNew) { onlyNew = true; filter = nil } }
                                Filter(label: "全部", n: r.rows.count, color: .primary, on: filter == nil && !(onlyNew && r.fresh > 0)) { filter = nil; onlyNew = false }
                                ForEach([MatchState.exact, .likely, .source, .none], id: \.self) { m in
                                    Filter(label: m.label, n: r.count(m), color: stateColor(m), on: filter == m && !(onlyNew && r.fresh > 0)) { filter = m; onlyNew = false }
                                }
                            }
                        }
                        if r.fresh == 0 { Label("上次更新没有变动", systemImage: "checkmark.circle").font(.system(size: 13)).foregroundStyle(.secondary) }
                    }
                }
                ForEach(Array(r.rows.enumerated()).filter { _, x in onlyNew && r.fresh > 0 ? x.fresh : filter == nil || x.state == filter }, id: \.offset) { _, x in
                    HStack(spacing: 12) {
                        Cover(url: x.art, px: 150, radius: 10).frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(x.title).lineLimit(1)
                            Text([x.artist, x.album].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                            if !x.found.isEmpty { Text("→ " + x.found).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                        Text(x.state.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(stateColor(x.state))
                    }
                    .listRowBackground(x.fresh ? stateColor(.exact).opacity(0.08) : nil)
                }
            }
            .navigationTitle(r.name)
            .navigationSubtitle("\(r.platform) · \(r.rows.count) 首 · " + shortDate(r.at))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .onAppear { im.look(r) }
        }
    }
}
