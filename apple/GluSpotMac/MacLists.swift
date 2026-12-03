import SwiftUI

/// A phone page shown in a Mac pane: the pane's back button and title over it, its links opening in the
/// panes (`MacShellState.open`), and its `nav` moving the pane's path.
struct MacPhonePage<Content: View>: View {
    @Environment(MacShellState.self) private var shell
    let title: String
    let pane: MacPane
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            MacPaneHeader(title: title, pane: pane).padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 4)
            // The phone's NavigationLinks append to this path; each one opens in the panes instead.
            NavigationStack(path: Binding(get: { [Route]() }, set: { if let r = $0.last { shell.open(r) } })) {
                content()
                    .navigationDestination(for: Route.self) { _ in EmptyView() }
                    .scrollContentBackground(.hidden)
            }
            .environment(\.nav, Nav(push: { shell.open($0) }, replace: { shell.back(); shell.open($0) }, pop: { shell.back() }))
        }
    }
}

/// 歌单, as the phone's `PlaylistsPage`: the GluSpot lists in the saved order, then 播放历史. Drag a list onto
/// another to merge them, or into the bin; right-click for the rest; ⌘Z-style 撤回 brings back what was done.
/// A pinch changes the size of the covers.
struct MacListsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @State private var undoOpen = false
    @State private var joining: (from: String, into: String)?
    @State private var renaming: String?
    @State private var name = ""
    @State private var making = false
    @State private var remoteAsk: [PlSource] = []
    @State private var target: String?
    @State private var frames: [String: CGRect] = [:]
    @State private var binFrame = CGRect.zero
    @State private var dragging = false
    @State private var pageOver = false
    @State private var showBin = false
    @State private var pinch = 1.0
    @State private var overBin = false
    @State private var trip: PieceTrip?
    @State private var jumps = 0
    @State private var hidden: Set<String> = []

    var body: some View {
        @Bindable var model = model
        let lists = ordered
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if lists.isEmpty {
                    MacEmpty(text: "登录或导入后，你的歌单会在这里", action: model.account == nil ? ("登录网易云音乐", { model.login = .netease }) : ("导入歌单", { model.open(.imports) }))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: [2: 230, 3: 175, 4: 140][model.plCols] ?? 175, maximum: 300), spacing: 18, alignment: .top)], spacing: 20) {
                    ForEach(lists) { l in tile(l) }
                    Button { model.open(.history) } label: {
                        let arts = player.history.entries.prefix(3).map(\.song.artworkUrl)
                        face("播放历史", "\(player.history.entries.count) 首", arts.first ?? "", Array(arts), [])
                    }
                    .buttonStyle(CardPress())
                }
                .animation(.compose(0.82, 300), value: lists.map(\.id))
                .animation(.compose(0.82, 420), value: model.plCols)
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
        // Pinched like Photos: in for bigger covers, out for more of them.
        .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0.04)
            .onChanged { v in
                let k = v.magnification / pinch
                if k > 1.22, model.plCols > 2 { model.plCols -= 1; pinch = v.magnification; Haptics.detent() }
                else if k < 0.82, model.plCols < 4 { model.plCols += 1; pinch = v.magnification; Haptics.detent() }
            }
            .onEnded { _ in pinch = 1 })
        // A drag over the page: only then is there a bin.
        .dropDestination(for: String.self) { _, _ in false } isTargeted: { pageOver = $0 }
        .onChange(of: pageOver || target != nil || overBin) { _, on in
            if on { if !dragging { dragging = true; Haptics.lift() }; return }
            Task { try? await Task.sleep(for: .milliseconds(350)); if !(pageOver || target != nil || overBin) { dragging = false } }
        }
        .overlay(alignment: .bottomTrailing) {
            if dragging || showBin {
                Bin(hot: overBin, open: overBin || showBin, jumps: jumps)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).insetBy(dx: -20, dy: -20) } action: { binFrame = $0 }
                    .dropDestination(for: String.self) { ids, _ in
                        guard let id = ids.first, let l = model.gs.list(id), let from = frames[id] else { return false }
                        bin(l, from)
                        return true
                    } isTargeted: { on in if on, !overBin { Haptics.threshold() }; overBin = on }
                    .padding(.trailing, 28).padding(.bottom, 28)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .overlay {
            if let trip {
                PieceFlight(trip: trip) {
                    Haptics.nudge()
                    // Taken back: the first cover home shows the list again, and the rest settle onto it.
                    if !trip.back { jumps += 1 } else if model.returning != nil { withAnimation(.compose(0.6, 420)) { model.returning = nil } }
                }
                .id(trip.id)
            }
        }
        .onChange(of: model.returning?.id) { _, now in if now != nil { welcome() } }
        .animation(.appleBouncy, value: dragging || showBin)
        .sideSheet(isPresented: $undoOpen) { UndoSheet() }
        .alert("新建歌单", isPresented: $making) {
            TextField("歌单名", text: $name)
            Button("新建") { model.createGs(name) }
            Button("取消", role: .cancel) {}
        }
        .alert("重命名歌单", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("歌单名", text: $name)
            Button("好") { if let r = renaming, !name.trimmed.isEmpty { model.renameGs(r, name.trimmed) } }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog(joinTitle, isPresented: Binding(get: { joining != nil }, set: { if !$0 { joining = nil } }), titleVisibility: .visible) {
            if let j = joining {
                Button("合并") { go(j, remove: false) }
                Button("合并并删除原歌单", role: .destructive) { go(j, remove: true) }
            }
        } message: { Text(joinMessage) }
        .alert("平台上的歌单也删除？", isPresented: Binding(get: { !remoteAsk.isEmpty }, set: { if !$0 { remoteAsk = [] } })) {
            Button("从平台删除", role: .destructive) { model.deleteOnPlatforms(remoteAsk); remoteAsk = [] }
            Button("只删本地", role: .cancel) { remoteAsk = [] }
        } message: { Text(remoteAsk.map { "\(PlatformSync.name($0.platform))「\($0.name)」" }.joined(separator: "\n") + "\n\n会从你的账号里删除，无法撤销。") }
        .alert("已同步到平台", isPresented: Binding(get: { model.syncReport != nil }, set: { if !$0 { model.syncReport = nil } })) {
            Button("好") {}
        } message: { Text((model.syncReport?.text ?? "") + ((model.syncReport?.missing.isEmpty ?? true) ? "" : "\n\n这些歌平台没有音源：\n" + (model.syncReport?.missing ?? []).joined(separator: "\n"))) }
    }

    private var header: some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            Text("歌单").font(.system(size: 30, weight: .bold))
            Spacer()
            if !model.undo.steps.isEmpty {
                Button { undoOpen = true } label: { Label("撤回", systemImage: "arrow.uturn.backward") }
            }
            Menu {
                Button("新建歌单", systemImage: "plus.square.on.square") { name = ""; making = true }
                Button("导入歌单", systemImage: "square.and.arrow.down") { model.open(.imports) }
            } label: { Image(systemName: "plus") }
                .menuIndicator(.hidden).fixedSize()
            Menu {
                Section("显示") {
                    Picker("大小", selection: $model.plCols) { Text("大").tag(2); Text("中").tag(3); Text("小").tag(4) }
                    Picker("封面", selection: $model.plCover) { Text("歌单封面").tag("cover"); Text("歌曲堆叠").tag("albums"); Text("歌单 + 歌曲").tag("mix") }
                }
                Section { Button("歌单管理", systemImage: "slider.horizontal.3") { model.open(.imports) } }
            } label: { Image(systemName: "ellipsis") }
                .menuIndicator(.hidden).fixedSize()
        }
        .buttonStyle(.bordered)
    }

    /// The saved order with what is new after its natural neighbour.
    private var ordered: [GsPlaylist] {
        let all = model.gsLists, known = Set(all.map(\.id))
        var out = model.plOrder.filter { known.contains($0) }
        for (i, l) in all.enumerated() where !out.contains(l.id) {
            let prev = all[..<i].last { out.contains($0.id) }
            out.insert(l.id, at: prev.flatMap { p in out.firstIndex(of: p.id).map { $0 + 1 } } ?? 0)
        }
        return out.compactMap { id in all.first { $0.id == id } }
    }

    private var joinTitle: String { joining.map { "并入「\(model.listName($0.into))」？" } ?? "" }
    private var joinMessage: String {
        guard let j = joining else { return "" }
        let out = model.mergeTargets(j.into)
        return "「\(model.listName(j.from))」的歌曲会全部加入「\(model.listName(j.into))」，相同的只留一首。\n"
            + (out.isEmpty ? "不会改动任何平台上的歌单。" : "会同步添加到：" + out.map { "\(PlatformSync.name($0.platform))「\($0.name)」" }.joined(separator: "、") + "。平台没有音源的歌会列出来。")
    }

    /// The covers fly from one list into the other, then they are one.
    private func go(_ j: (from: String, into: String), remove: Bool) {
        joining = nil
        let run = { Task { await model.mergeLists(j.from, into: j.into, remove: remove) } }
        guard let a = frames[j.from], let b = frames[j.into], let l = model.gs.list(j.from) else { Haptics.drop(); _ = run(); return }
        if remove { hidden.insert(j.from) }
        trip = PieceTrip(arts: arts(l), from: a, to: b) {
            _ = run()
            Haptics.drop()
            trip = nil
            hidden.remove(j.from)
        }
    }

    /// A list's songs, read from its platforms first when it never was.
    private func songs(_ l: GsPlaylist) async -> [Song] {
        if l.songs.isEmpty, l.sources.contains(where: { $0.url.isEmpty && $0.readAt == 0 }) { await model.pullSources(l.id) }
        return await model.resolve(l.id)
    }

    private func play(_ l: GsPlaylist, shuffled: Bool) async {
        let s = await songs(l)
        if s.isEmpty { model.toast("「\(l.name)」里没有歌"); return }
        player.play(shuffled ? s.shuffled() : s, at: 0)
    }

    private func arts(_ l: GsPlaylist) -> [String] {
        let a = l.liveSongs.map(\.art).filter { !$0.isEmpty }
        return a.isEmpty ? [l.sourceArt] : a
    }

    /// Into the bin: its covers fall in one by one, then it is gone (and can be taken back).
    private func bin(_ l: GsPlaylist, _ from: CGRect) {
        hidden.insert(l.id)
        trip = PieceTrip(arts: arts(l), from: from, to: binFrame) {
            let remote = model.deletableSources(l.id)
            model.deleteGs(l.id)
            Haptics.drop()
            model.toast("已删除「\(l.name)」，点撤回可以恢复")
            overBin = false
            withAnimation(.compose(0.82, 300)) { trip = nil; showBin = false }
            hidden.remove(l.id)
            if !remote.isEmpty { remoteAsk = remote }
        }
    }

    private func waiting(_ id: String) -> Bool { model.undoMotion && model.returning?.ids.contains(id) == true }

    /// 撤回 brought a list back: the bin comes up, then its covers fly out of it into the list's kept place.
    private func welcome() {
        guard let r = model.returning else { return }
        guard model.undoMotion, let id = r.ids.first, let l = model.gs.list(id) else { model.returning = nil; return }
        showBin = true
        Task {
            // The sheet goes and the bin comes up first.
            try? await Task.sleep(for: .milliseconds(480))
            guard model.returning?.id == r.id, let to = frames[id], binFrame != .zero else {
                withAnimation(.compose(0.82, 300)) { model.returning = nil; showBin = false }
                return
            }
            jumps += 1
            trip = PieceTrip(arts: arts(l), from: binFrame, to: to, back: true) {
                withAnimation(.compose(0.82, 300)) { trip = nil; showBin = false; model.returning = nil }
            }
        }
    }

    private func tile(_ l: GsPlaylist) -> some View {
        var seen: Set<String> = []
        let arts = Array(l.liveSongs.map(\.art).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(4))
        return Button { model.open(.gs(l.id)) } label: {
            face(l.name, "\(l.count) 首", l.sourceArt, arts, l.platforms, style: model.plCover)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames[l.id] = $0 }
                .scaleEffect(waiting(l.id) ? 0.86 : 1)
                .opacity(hidden.contains(l.id) || waiting(l.id) ? 0 : 1)
                // Its place, kept while the covers fly back to it.
                .overlay { if waiting(l.id) { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [7, 6])).transition(.opacity) } }
                .overlay { if target == l.id { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.tint, lineWidth: 3).padding(-4) } }
                .scaleEffect(target == l.id ? 1.06 : 1).animation(.appleBouncy, value: target)
        }
        .buttonStyle(CardPress())
        .draggable(l.id) { face(l.name, "", l.sourceArt, arts, l.platforms).frame(width: 110) }
        .dropDestination(for: String.self) { ids, _ in
            guard let from = ids.first, from != l.id, model.gs.list(from) != nil else { return false }
            joining = (from, l.id)
            return true
        } isTargeted: { on in if on { Haptics.nudge() }; target = on ? l.id : (target == l.id ? nil : target) }
        .contextMenu {
            Section {
                Button("播放", systemImage: "play.fill") { Task { await play(l, shuffled: false) } }
                Button("随机播放", systemImage: "shuffle") { Task { await play(l, shuffled: true) } }
                Button("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward") {
                    Task { let s = await songs(l); for x in s.reversed() { player.playNext(x) }; if !s.isEmpty { model.toast("\(s.count) 首将在下一首播放") } }
                }
            }
            Button("重命名", systemImage: "pencil") { name = l.name; renaming = l.id }
            Menu("并入…", systemImage: "arrow.triangle.merge") {
                ForEach(model.gsLists.filter { $0.id != l.id }) { o in Button(o.name) { joining = (l.id, o.id) } }
            }
            Button("移到最前", systemImage: "arrow.up.to.line") {
                let before = ordered.map(\.id)
                model.undo.push(UndoStep(at: nowMs(), kind: "order", label: "调整了歌单顺序", listId: "", order: before))
                withAnimation(.appleSmooth) { model.plOrder = [l.id] + before.filter { $0 != l.id } }
            }
            Divider()
            Button("删除", systemImage: "trash", role: .destructive) {
                // The bin comes up first, then the covers fall in.
                showBin = true
                Task { try? await Task.sleep(for: .milliseconds(450)); if let f = frames[l.id] { bin(l, f) } else { showBin = false } }
            }
        }
    }

    /// A cover (or its songs' covers stacked, or four as one), the name on two lines and the count.
    private func face(_ title: String, _ sub: String, _ own: String, _ arts: [String], _ marks: [String], style: String = "cover") -> some View {
        let stack: [String] = style == "albums" ? (arts.isEmpty ? [own] : arts) : style == "mix" ? Array(([own] + arts).filter { !$0.isEmpty }.prefix(3)) : []
        return VStack(alignment: .leading, spacing: 4) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    if stack.count > 1 { StackedCovers(arts: stack) }
                    else if own.isEmpty, arts.count >= 4 { Collage(arts: arts) }
                    else if own.isEmpty, arts.isEmpty { IdleCover(radius: 14, inset: 12) }
                    else { Cover(url: own.isEmpty ? arts.first ?? "" : own, px: 400, radius: 14) }
                }
                .overlay(alignment: .bottomTrailing) { if !marks.isEmpty { Marks(platforms: marks).padding(6) } }
            Text(title).font(.system(size: 14)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            if !sub.isEmpty { Text(sub).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .contentShape(.rect)
    }
}

/// A GluSpot list (the phone's `GsListPage`): at once with what is here, then with what its platforms have
/// now. Rename, restore the platform's list, delete; songs can be taken out of it.
struct MacGsListPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    let id: String
    let pane: MacPane
    @State private var songs: [Song]?
    @State private var renaming = false
    @State private var name = ""
    @State private var restoring = false
    @State private var deleting = false

    var body: some View {
        let l = model.gs.list(id)
        let arts = MacListScaffold<EmptyView, EmptyView>.arts(songs ?? [])
        MacListScaffold(arts: arts, pane: pane) {
            MacListHead(own: l?.sourceArt ?? "", arts: arts, title: l?.name ?? "", sub: "\(songs?.count ?? l?.count ?? 0) 首", pane: pane) {
                if let l, !l.platforms.isEmpty { Marks(platforms: l.platforms) }
            } buttons: {
                if let s = songs, !s.isEmpty {
                    Button { player.play(s, at: 0) } label: { Label("播放", systemImage: "play.fill") }.buttonStyle(.borderedProminent)
                    Button { player.play(s.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle") }
                }
                Menu {
                    Button("重命名", systemImage: "pencil") { name = l?.name ?? ""; renaming = true }
                    if let l, !l.sources.isEmpty { Button("恢复平台歌单", systemImage: "arrow.uturn.backward") { restoring = true } }
                    Button("删除歌单", systemImage: "trash", role: .destructive) { deleting = true }
                } label: { Image(systemName: "ellipsis") }
                    .menuIndicator(.hidden).fixedSize()
            }
        } rows: {
            if let s = songs {
                if s.isEmpty { MacEmpty(text: "这个歌单里没有歌") }
                else { MacSongTable(songs: s, compact: pane == .left, remove: { x in model.remove([x], from: id); Task { songs = await model.resolve(id) } }) }
            } else { SkeletonRows(count: 8).padding(.top, 12) }
        }
        .task(id: id) {
            guard let l = model.gs.list(id) else { songs = []; return }
            let never = l.songs.isEmpty && l.sources.contains { $0.url.isEmpty && $0.readAt == 0 }
            if never { await model.pullSources(id) }
            songs = await model.resolve(id)
            // Older than a minute and a half: read again from the platforms.
            if !never, l.sources.contains(where: { $0.url.isEmpty && nowMs() - $0.readAt > 90_000 }) {
                let added = await model.pullSources(id)
                let now = await model.resolve(id)
                if now.map(\.id) != songs?.map(\.id) { songs = now; if !added.isEmpty { model.toast("已从平台更新，新增 \(added.count) 首") } }
            }
        }
        .alert("重命名歌单", isPresented: $renaming) {
            TextField("歌单名", text: $name)
            Button("好") { if !name.trimmed.isEmpty { model.renameGs(id, name.trimmed) } }
            Button("取消", role: .cancel) {}
        }
        .sideSheet(isPresented: $restoring) { if let l { RestoreSheet(list: l) } }
        .modifier(DeleteList(id: id, asking: $deleting) { shell.back() })
    }
}

/// Notices and errors (`model.error`, which `model.toast` also sets), for a few seconds at the bottom.
struct MacToast: View {
    @Environment(AppModel.self) private var model
    @State private var shown: String?

    var body: some View {
        Group {
            if let shown {
                Text(shown).font(.system(size: 13, weight: .medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .onTapGesture { model.error = nil }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.bottom, 84)
        .animation(.appleBouncy, value: shown)
        .task(id: model.error) {
            shown = model.error
            guard model.error != nil else { return }
            try? await Task.sleep(for: .seconds(3.2))
            if !Task.isCancelled { model.error = nil }
        }
    }
}
