import SwiftUI

/// 我的: who is signed in and how long was heard, then the settings (Android MePage).
struct MePage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @AppStorage("listenUnit") private var unit = "hours"
    @AppStorage("cacheMB") private var cacheMB = 256
    @AppStorage("island.solid") private var barSolid = false
    @State private var confirmLogout = false
    @State private var used = -1
    private let row = Color.primary.opacity(0.07)

    var body: some View {
        @Bindable var model = model
        @Bindable var player = player
        Form {
            Section { account; listened }.listRowBackground(row)
            Section { NavigationLink(value: Route.accounts) { LabeledContent("账号", value: accountsLabel) } }.listRowBackground(row)
            Section { NavigationLink(value: Route.history) { LabeledContent("播放历史", value: "\(player.history.entries.count) 首") } }.listRowBackground(row)
            Section {
                Picker("音质", selection: $player.quality) { ForEach(Quality.levels, id: \.key) { Text($0.label).tag($0.key) } }
                Picker("漫游风格", selection: Binding(get: { model.roamMode.id }, set: { model.roamMode = RoamMode.of($0) })) {
                    ForEach(RoamMode.netease) { Text($0.label).tag($0.id) }
                }
                Toggle(isOn: $model.djEnabled.animation()) { note("私人 DJ", "私人漫游时，在歌曲之间插播 DJ 串场语音") }
                    .onChange(of: model.djEnabled) { Haptics.toggle() }
                    .task(id: model.djEnabled) { if model.djEnabled { await model.loadDjVoices() } }
                if model.djEnabled, !model.djVoices.isEmpty {
                    Picker("DJ 音色", selection: Binding(get: { model.djChosen }, set: { model.djVoice = $0 })) { ForEach(model.djVoices) { Text($0.name).tag($0.id) } }
                }
            } header: { Text("播放") } footer: { Text("网易云按会员等级和版权给出实际音质；播放页显示实际拿到的音质，也可以在那里直接切换。") }
                .listRowBackground(row)
            Section("性能与存储") {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("图片缓存上限", value: cacheMB >= 1024 ? String(format: "%.1f GB", Double(cacheMB) / 1024) : "\(cacheMB) MB")
                    // Squared, so most of the slider is the useful small sizes.
                    Slider(value: Binding(get: { (Double(cacheMB - 5) / 2043).squareRoot() }, set: { cacheMB = 5 + Int(2043 * $0 * $0) })) { editing in
                        if !editing { URLCache.shared.diskCapacity = cacheMB << 20; measure() }
                    }
                }
                HStack {
                    Text(used < 0 ? "正在计算缓存…" : String(format: "已缓存 %.1f MB", Double(used) / 1_048_576)).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("清除缓存", role: .destructive) { Haptics.confirm(); URLCache.shared.removeAllCachedResponses(); measure() }.buttonStyle(.borderless)
                }
            }
            .listRowBackground(row)
            Section("外观") {
                NavigationLink(value: Route.appIcons) {
                    HStack { Text("应用图标"); Spacer(); IconTile(choice: AppIcons.all.first { $0.key == AppIcons.current } ?? AppIcons.all[0], size: 30) }
                }
                Picker(selection: $barSolid) { Text("玻璃").tag(false); Text("纯色").tag(true) } label: {
                    note("播放条外观", "纯色：整条用颜色一 / 颜色二，没有封面颜色时全黑，没有玻璃")
                }
                VStack(alignment: .leading, spacing: 6) {
                    note("底栏排布", model.barLayout.note)
                    Picker("底栏排布", selection: $model.barLayout.animation()) { ForEach(BarLayout.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                }
                if model.barLayout != .compact {
                    Toggle(isOn: $model.barsPinned) { note("固定底栏", "滚动时底栏不再收起") }
                }
                Picker("背景样式", selection: Binding(get: { model.background.family }, set: { model.background = model.background.with($0) }).animation()) {
                    ForEach(Background.Family.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                if model.background.solidFamily {
                    Toggle(isOn: Binding(get: { model.background == .sea }, set: { model.background = $0 ? .sea : .solid })) {
                        note("随副歌变色", "副歌到来时背景转为第二种颜色，播放页显示海平面效果；关闭后是固定的封面色")
                    }
                    // 纯色 and 随副歌变色 keep their own share; 随副歌变色 at most 40 %.
                    VStack(alignment: .leading, spacing: 4) {
                        if model.background == .sea {
                            LabeledContent("背景混色", value: String(format: "黑/白 %.0f%%", model.seaMix * 100))
                            Slider(value: $model.seaMix, in: 0.1...Tint.seaMixMost)
                        } else {
                            LabeledContent("背景混色", value: String(format: "黑/白 %.0f%%", model.solidMix * 100))
                            Slider(value: $model.solidMix, in: 0.1...0.9)
                        }
                        Text("封面颜色里混入主题的黑（深色）或白（浅色），混黑用白字、混白用黑字。随副歌变色单独调节，最多 40%。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                accent
                Picker("主题", selection: $model.theme) { ForEach(ThemeMode.allCases) { Text($0.label).tag($0) } }
                Toggle(isOn: $model.barLyrics) { note("显示歌词", "播放条上显示当前歌词") }
                Toggle(isOn: $model.hideStatusBar) { note("隐藏状态栏", "在所有页面隐藏系统状态栏") }
                VStack(alignment: .leading, spacing: 6) {
                    note("震感", "点按、切歌和手势到位时的震动强度")
                    Picker("震感", selection: $model.haptics) { Text("无震动").tag(0); Text("轻度").tag(1); Text("重度").tag(2) }.pickerStyle(.segmented)
                        .onChange(of: model.haptics) { Haptics.confirm() }
                }
            }
            .listRowBackground(row)
            Section("歌词") {
                Picker("字重", selection: $model.lyricStyle.weight) { Text("常规").tag(400); Text("中等").tag(500); Text("粗").tag(700); Text("特粗").tag(900) }
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("字号", value: String(format: "%.0f%%", model.lyricStyle.scale * 100))
                    Slider(value: $model.lyricStyle.scale, in: 0.75...1.4)
                }
                Picker("对齐", selection: $model.lyricStyle.center) { Text("左对齐").tag(false); Text("居中").tag(true) }
                Toggle(isOn: $model.showTranslation.animation()) { note("歌词翻译", "在每行歌词下方显示翻译") }
                Toggle(isOn: $model.lyricStyle.blur) { note("景深模糊", "当前行以外的歌词轻微虚化；关闭后所有歌词保持清晰") }
                if model.showTranslation {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("翻译字号", value: String(format: "%.0f%%", model.lyricStyle.translationScale * 100))
                        Slider(value: $model.lyricStyle.translationScale, in: 0.7...1.5)
                    }
                }
            }
            .listRowBackground(row)
            Section("关于") { AboutRows() }.listRowBackground(row)
        }
        .barsPage()
        .navigationTitle("我的")
        .onAppear(perform: measure)
        .confirmationDialog("退出登录？", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { Task { await model.logout() } }
        }
    }

    private var accountsLabel: String {
        let on = [model.account.map { _ in "网易云" }, model.qqAccount.map { _ in "QQ" }, model.biliAccount.map { _ in "B 站" }].compactMap { $0 }
        return on.isEmpty ? "未登录" : on.joined(separator: " · ")
    }

    private func measure() { used = URLCache.shared.currentDiskUsage }

    private func note(_ title: String, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(hint).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var account: some View {
        if let a = model.account {
            HStack(spacing: 14) {
                Cover(url: a.avatarUrl, px: 200, radius: 28).frame(width: 56, height: 56).overlay { Circle().stroke(.white.opacity(0.55), lineWidth: 2) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(a.nickname).font(.system(size: 20, weight: .bold)).lineLimit(1)
                    PlatformTag(account: "netease")
                }
                Spacer(minLength: 0)
                Button("退出") { confirmLogout = true }.buttonStyle(.borderless).foregroundStyle(.red)
            }
            .padding(.vertical, 4)
        } else {
            Button { model.loginOpen = true } label: {
                HStack(spacing: 14) {
                    Image(systemName: "person.fill").font(.title2).frame(width: 56, height: 56).background(.primary.opacity(0.08), in: .circle)
                    note("未登录", "登录网易云音乐")
                }
            }
            .foregroundStyle(.primary)
        }
    }

    /// 听歌时长: everything heard in GluSpot and the song playing now, live, in rolling digits.
    private var listened: some View {
        let ms = player.history.listenMs, total = ms.values.reduce(0, +)
        let text = unit == "hours" ? String(format: "%.1f", Double(total) / 3_600_000) : "\(total / 60_000)"
        let parts = [("netease", "网易云"), ("qq", "QQ 音乐"), ("other", "其他")].compactMap { k, name in
            (ms[k] ?? 0) > 0 ? String(format: "%@ %.1f 小时", name, Double(ms[k] ?? 0) / 3_600_000) : nil
        }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("GluSpot 听歌时长").font(.system(size: 13)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(text).font(.system(size: 34, weight: .bold).monospacedDigit()).contentTransition(.numericText()).animation(.appleSmooth, value: text)
                    Text(unit == "hours" ? "小时" : "分钟").font(.system(size: 15, weight: .semibold))
                }
                Text(parts.isEmpty ? "开始播放后将在此累计" : parts.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Picker("单位", selection: $unit) { Text("小时").tag("hours"); Text("分钟").tag("minutes") }.pickerStyle(.segmented).fixedSize().labelsHidden()
                .onChange(of: unit) { Haptics.tick() }
        }
    }

    /// 配色: follow the playing cover, or a colour of one's own from the swatches or the hue slider.
    private var accent: some View {
        @Bindable var model = model
        let swatches = [0xFF3B30, 0xFF9500, 0xFFCC00, 0x34C759, 0x00C7BE, 0x30B0C7, 0x32ADE6, 0x007AFF, 0x5856D6, 0xAF52DE, 0xFF2D55, 0xA2845E]
        let now = Rgb(hex: model.accentColor)
        return VStack(alignment: .leading, spacing: 10) {
            Text("配色")
            Picker("配色", selection: $model.accentMode) { Text("跟随封面").tag("follow"); Text("自定义").tag("custom") }.pickerStyle(.segmented)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(swatches, id: \.self) { c in
                        Button { Haptics.tick(); model.accentColor = c; model.accentMode = "custom" } label: {
                            Circle().fill(Color(Rgb(hex: c))).frame(width: 34, height: 34).overlay { if c == model.accentColor { Circle().strokeBorder(.primary, lineWidth: 3) } }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(format: "颜色 %06X", c))
                    }
                }
            }
            .scrollIndicators(.hidden)
            LabeledContent("色相", value: String(format: "%.0f°", max(0, now.hue)))
            Slider(value: Binding(get: { max(0, now.hue) }, set: {
                model.accentColor = Rgb.hsv($0, max(0.6, now.saturation), max(0.75, now.value)).hex
                model.accentMode = "custom"
            }), in: 0...359)
            Text(model.accentMode == "custom" ? "按钮、开关、选中的标签都用这个颜色。" : "跟着正在播放的封面变色；没在放歌时用上面选的颜色。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// 账号: the three platforms, and whether Bilibili may fill in for songs none of them plays.
struct AccountsPage: View {
    @Environment(AppModel.self) private var model
    @State private var leaving: Platform?

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                row(.netease, model.account?.nickname, model.account?.avatarUrl)
                row(.qq, model.qqAccount?.nickname, model.qqAccount?.avatarUrl)
                row(.bili, model.biliAccount.map { $0.name + ($0.vip ? " · 大会员" : "") }, model.biliAccount?.face)
            }
            .listRowBackground(Color.primary.opacity(0.07))
            Section {
                Toggle("补全音源", isOn: $model.biliFallback).onChange(of: model.biliFallback) { Haptics.toggle() }
            } footer: {
                Text("网易云和 QQ 音乐都放不了、或只有试听片段时，从哔哩哔哩找同一首（歌手必须对得上，拿不准就不放）。不登录也能用，登录后音质更高。")
            }
            .listRowBackground(Color.primary.opacity(0.07))
        }
        .barsPage()
        .navigationTitle("账号")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("退出\(leaving?.label ?? "")？", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible, presenting: leaving) { p in
            Button("退出登录", role: .destructive) {
                Task { switch p { case .netease: await model.logout(); case .qq: await model.logoutQq(); case .bili: await model.logoutBili() } }
            }
        }
    }

    private func row(_ p: Platform, _ name: String?, _ face: String?) -> some View {
        HStack(spacing: 14) {
            Cover(url: face ?? "", px: 150, radius: 22).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.label).font(.system(size: 13)).foregroundStyle(.secondary)
                Text(name ?? "未登录").font(.system(size: 17, weight: .semibold)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if name == nil { Button("登录") { Haptics.confirm(); model.login = p }.buttonStyle(.bordered) }
            else { Button("退出") { leaving = p }.buttonStyle(.borderless).foregroundStyle(.red) }
        }
    }
}

/// 播放历史, newest or most played first, or as 专辑块.
struct HistoryPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @State private var most = false
    @State private var down = true

    var body: some View {
        let sorted = player.history.entries.sorted { a, b in
            let before = most && a.count != b.count ? a.count > b.count : a.playedAt > b.playedAt
            return down ? before : !before
        }
        List {
            if sorted.isEmpty {
                Text("还没有听满 30 秒的歌。听过的歌会记在这里，只存在这台手机上。").foregroundStyle(.secondary).listRowBackground(Color.clear)
            } else {
                HStack {
                    Picker("排序", selection: $most) { Text("最近播放").tag(false); Text("最多播放").tag(true) }.pickerStyle(.segmented)
                    Button("专辑块", systemImage: "square.grid.3x3.fill") { Haptics.tick(); model.open(.wall) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                    Button { Haptics.tick(); withAnimation { down.toggle() } } label: { Image(systemName: "arrow.down").rotationEffect(.degrees(down ? 0 : 180)) }
                        .buttonStyle(.borderless).accessibilityLabel(down ? "从新到旧" : "从旧到新")
                }
                .listRowBackground(Color.clear)
                ForEach(Array(sorted.enumerated()), id: \.element.id) { i, e in
                    Button { Haptics.confirm(); player.play(sorted.map(\.song), at: i) } label: {
                        HStack(spacing: 12) {
                            Cover(url: e.song.artworkUrl, px: 150, radius: 8).frame(width: 48, height: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.song.title).lineLimit(1)
                                Text(e.song.artist).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("\(e.count) 次").font(.system(size: 13, weight: .semibold))
                                Text(Self.when(e.playedAt)).font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .barsPage()
        .navigationTitle("播放历史")
        .navigationSubtitle("\(sorted.count) 首 · 共 \(sorted.reduce(0) { $0 + $1.count }) 次")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func when(_ at: Date) -> String {
        let m = Int(Date().timeIntervalSince(at) / 60)
        return m < 1 ? "刚刚" : m < 60 ? "\(m) 分钟前" : m < 1440 ? "\(m / 60) 小时前" : m < 43_200 ? "\(m / 1440) 天前"
            : at.formatted(.iso8601.year().month().day())
    }
}
