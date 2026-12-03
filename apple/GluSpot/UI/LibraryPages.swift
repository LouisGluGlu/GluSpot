import SwiftUI

struct PlaylistTile: View {
    let playlist: Playlist

    var body: some View {
        NavigationLink(value: Route.playlist(playlist)) {
            VStack(alignment: .leading, spacing: 6) {
                Cover(url: playlist.artworkUrl, radius: 14).aspectRatio(1, contentMode: .fit)
                Text(playlist.title).font(.caption).lineLimit(2).multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
    }
}

/// 歌单: every playlist is one here, whatever it comes from; its corner says from where (Android PlaylistsPage).
/// Drop one onto another to merge them; hold one for rename, merge or delete.
struct PlaylistsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @State private var undoOpen = false
    @State private var manageOpen = false
    @State private var joining: (from: String, into: String)?
    @State private var deleting: String?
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
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: model.plCols), spacing: 14) {
                ForEach(lists) { l in tile(l) }
                NavigationLink(value: Route.history) {
                    let arts = player.history.entries.prefix(3).map(\.song.artworkUrl)
                    face("播放历史", "\(player.history.entries.count) 首", arts.first ?? "", Array(arts), [], 0)
                }
                .buttonStyle(CardPress())
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .animation(.compose(0.82, 300), value: lists.map(\.id))
            .animation(.compose(0.82, 420), value: model.plCols)
        }
        .barsPage()
        // Pinched like Photos: in for bigger covers, out for more of them, a detent at each step.
        .simultaneousGesture(MagnifyGesture(minimumScaleDelta: 0.04)
            .onChanged { v in
                let k = v.magnification / pinch
                if k > 1.22, model.plCols > 2 { model.plCols -= 1; pinch = v.magnification; Haptics.detent() }
                else if k < 0.82, model.plCols < 4 { model.plCols += 1; pinch = v.magnification; Haptics.detent() }
            }
            .onEnded { _ in pinch = 1 })
        // A drag over the page: only then is there a bin (a long press alone is not a drag).
        .dropDestination(for: String.self) { _, _ in false } isTargeted: { pageOver = $0 }
        .onChange(of: pageOver || target != nil || overBin) { _, on in
            if on { if !dragging { dragging = true; Haptics.lift() } ; return }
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
                    .padding(.trailing, 24).padding(.bottom, player.current == nil ? 110 : 186)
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
        .navigationTitle("歌单")
        .toolbar {
            if !model.undo.steps.isEmpty { Button("撤回", systemImage: "arrow.uturn.backward") { Haptics.tick(); undoOpen = true } }
            Menu {
                Button("新建歌单", systemImage: "plus.square.on.square") { name = ""; making = true }
                Button("导入歌单", systemImage: "square.and.arrow.down") { model.open(.imports) }
            } label: { Image(systemName: "plus") }
            Menu {
                Section("显示") {
                    Picker("列数", systemImage: "square.grid.3x3", selection: $model.plCols) { Text("2 列").tag(2); Text("3 列").tag(3); Text("4 列").tag(4) }
                        .pickerStyle(.menu)
                    Picker("封面", systemImage: "photo.stack", selection: $model.plCover) { Text("歌单封面").tag("cover"); Text("歌曲堆叠").tag("albums"); Text("歌单 + 歌曲").tag("mix") }
                        .pickerStyle(.menu)
                }
                Section { Button("歌单管理", systemImage: "slider.horizontal.3") { model.open(.imports) } }
            } label: { Image(systemName: "ellipsis") }
        }
        .refreshable { await model.refresh() }
        .sideSheet(isPresented: $undoOpen) { UndoSheet() }
        .sideSheet(isPresented: $manageOpen) { ManageSheet() }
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
        Haptics.confirm()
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
            if !remote.isEmpty { deleting = nil; remoteAsk = remote }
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
        return NavigationLink(value: Route.gs(l.id)) {
            face(l.name, "\(l.count) 首", l.sourceArt, arts, l.platforms, 0, style: model.plCover)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames[l.id] = $0 }
                .scaleEffect(waiting(l.id) ? 0.86 : 1)
                .opacity(hidden.contains(l.id) || waiting(l.id) ? 0 : 1)
                // Its place, kept while the covers fly back to it.
                .overlay { if waiting(l.id) { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: [7, 6])).transition(.opacity) } }
                .overlay { if target == l.id { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.tint, lineWidth: 3).padding(-4) } }
                .scaleEffect(target == l.id ? 1.06 : 1).animation(.appleBouncy, value: target)
        }
        .buttonStyle(CardPress())
        .draggable(l.id) { face(l.name, "", l.sourceArt, arts, l.platforms, 0).frame(width: 110) }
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
    /// `style`: the list's own cover, its songs' covers stacked, or its own on top of its songs' (Android 封面).
    private func face(_ title: String, _ sub: String, _ own: String, _ arts: [String], _ marks: [String], _ fresh: Int, style: String = "cover") -> some View {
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

struct PlaylistPage: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist
    @State private var songs: [Song]?
    @State private var failed: String?

    var body: some View {
        Group {
            if let failed {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "exclamationmark.triangle")
                } description: { Text(failed) } actions: { Button("重试") { Task { await load() } } }
            } else {
                CollectionPage(title: playlist.title, cover: playlist.artworkUrl, songs: songs) { pin }
            }
        }
        .task { if songs == nil { await load() } }
    }

    @ViewBuilder private var pin: some View {
            if !model.signedIn.isEmpty {
                Button(model.pinned(playlist.id) ? "取消置顶" : "置顶到首页", systemImage: model.pinned(playlist.id) ? "pin.slash" : "pin") { Haptics.confirm(); model.togglePin(playlist) }
            }
    }

    private func load() async {
        failed = nil
        do { songs = try await model.tracks(playlist.id) } catch {
            if !Task.isCancelled { failed = error.localizedDescription }
        }
    }
}

struct SongListPage: View {
    let title: String
    let songs: [Song]

    var body: some View { CollectionPage(title: title, cover: "", songs: songs) { EmptyView() } }
}

/// 搜索: every platform at once as you type, the best match large; a tap plays the song right after the current one.
struct SearchPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @AppStorage("searchHistory") private var stored = ""
    @State private var query = ""
    @State private var results: [MoreSearch.Row]?
    @State private var artist: ArtistInfo?
    @State private var busy = false
    @State private var editing = false
    @State private var confirmClear = false

    private var history: [String] { stored.isEmpty ? [] : stored.components(separatedBy: "\n") }

    var body: some View {
        List {
            Text("聚合 网易云 · QQ 音乐 · Apple Music · 酷狗").font(.system(size: 12)).foregroundStyle(.secondary)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
            if let results {
                if results.isEmpty { Text("没有找到「\(query)」").foregroundStyle(.secondary).listRowBackground(Color.clear).listRowSeparator(.hidden) }
                if let artist, !results.isEmpty {
                    Button { Haptics.confirm(); remember(); model.open(.artist(artist.name, artist.id)) } label: { who(artist) }
                        .buttonStyle(CardPress()).listRowBackground(Color.clear).listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                }
                ForEach(Array(results.enumerated()), id: \.element.song.id) { i, row in
                    Button { play(row.song) } label: { if i == 0 { best(row) } else { line(row) } }
                        .buttonStyle(CardPress())
                        .contextMenu { SongMenu(song: row.song) }
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                }
            } else if busy {
                CatLoader().frame(width: 40, height: 40).frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden)
            } else if history.isEmpty {
                Text("输入歌名、歌手或专辑，边打边搜；点一首歌会排在正在播放的后面。").font(.system(size: 14)).foregroundStyle(.secondary)
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
            } else { recent.listRowBackground(Color.clear).listRowSeparator(.hidden) }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.immediately)
        .barsPage()
        .navigationTitle("搜索")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "歌曲、歌手、专辑")
        .onSubmit(of: .search) { remember() }
        .task(id: query) { await search() }
        .confirmationDialog("清除全部搜索记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { stored = ""; editing = false }
        } message: { Text("最近搜索会全部删除，无法恢复。") }
    }

    /// Recent searches. Deleting is a mode of its own, so a tap can never remove one by accident.
    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近搜索").font(.system(size: 17, weight: .bold))
                Spacer()
                if editing { Button("全部清除", role: .destructive) { confirmClear = true } }
                Button(editing ? "完成" : "编辑") { Haptics.tick(); withAnimation(.appleSnappy) { editing.toggle() } }.fontWeight(.semibold)
            }
            .buttonStyle(.borderless)
            WordFlow(gap: 8) {
                ForEach(history, id: \.self) { h in
                    Button {
                        Haptics.tick()
                        if editing { withAnimation(.appleSnappy) { stored = history.filter { $0 != h }.joined(separator: "\n") } } else { query = h }
                    } label: {
                        HStack(spacing: 6) {
                            Text(h).font(.system(size: 14)).lineLimit(1)
                            if editing { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).opacity(0.5) }
                        }
                        .frame(maxWidth: 240).fixedSize()
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.primary.opacity(0.07), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            if editing { Text("点一条即可删除").font(.system(size: 12)).foregroundStyle(.secondary) }
        }
    }

    /// The artist this search is, above the songs.
    private func who(_ a: ArtistInfo) -> some View {
        HStack(spacing: 14) {
            Cover(url: a.avatar, px: 200, radius: 28).frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text("歌手").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(a.name).font(.system(size: 18, weight: .bold)).lineLimit(1)
                Text("\(a.songCount) 首歌曲 · \(a.albumCount) 张专辑").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 22, style: .continuous))
    }

    private func best(_ row: MoreSearch.Row) -> some View {
        HStack(spacing: 14) {
            Cover(url: row.song.artworkUrl, px: 240, radius: 14).frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 2) {
                HStack { Text("最佳匹配").font(.system(size: 12)).foregroundStyle(.secondary); Marks(platforms: row.platforms) }
                Text(marked(row.song.title)).font(.system(size: 19, weight: .bold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(marked(row.song.artist)).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "play.fill").foregroundStyle(.white).frame(width: 42, height: 42).background(.tint, in: .circle)
        }
        .padding(12)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 22, style: .continuous))
    }

    private func line(_ row: MoreSearch.Row) -> some View {
        HStack(spacing: 12) {
            Cover(url: row.song.artworkUrl, px: 150, radius: 10).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(marked(row.song.title)).font(.system(size: 16)).lineLimit(1)
                Text(marked([row.song.artist, row.song.album].filter { !$0.isEmpty }.joined(separator: " · "))).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Marks(platforms: row.platforms)
            Text(PlayerPage.time(row.song.durationMs)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 16, style: .continuous))
    }

    /// The parts that match the query's words.
    private func marked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for word in query.split(whereSeparator: \.isWhitespace) {
            var from = out.startIndex
            while from < out.endIndex, let r = out[from...].range(of: word, options: .caseInsensitive) {
                out[r].foregroundColor = .accentColor
                out[r].inlinePresentationIntent = .stronglyEmphasized
                from = r.upperBound
            }
        }
        return out
    }

    private func play(_ song: Song) { Haptics.confirm(); remember(); player.playNow(song) }

    private func remember() {
        let q = query.trimmed
        if !q.isEmpty { stored = ([q] + history.filter { $0 != q }).prefix(12).joined(separator: "\n") }
    }

    private func search() async {
        let q = query.trimmed
        guard !q.isEmpty else { results = nil; busy = false; return }
        // After a short pause in the typing.
        try? await Task.sleep(for: .milliseconds(350))
        if Task.isCancelled { return }
        busy = true
        async let netease = (try? model.api.search(q)) ?? []
        async let qq = model.qq.search(q)
        async let apple = MoreSearch.apple(q)
        async let kugou = MoreSearch.kugou(q)
        async let people = (try? await model.api.searchArtists(q, limit: 3)) ?? []
        let lists = await [(name: "netease", songs: netease), (name: "qq", songs: qq), (name: "apple", songs: apple), (name: "kugou", songs: kugou)]
        if Task.isCancelled { return }
        let k = BiliMatch.norm(q)
        let who = await people.first { a in
            let n = BiliMatch.norm(a.name)
            return n == k || a.alias.contains { BiliMatch.norm($0) == k } || (a.name.count >= 2 && k.contains(n))
        }
        if Task.isCancelled { return }
        withAnimation(.appleSmooth) { artist = who; results = MoreSearch.merge(lists, signedIn: model.signedIn) }
        busy = false
    }
}

/// The platforms a song is on: small squares, each half over the next.
