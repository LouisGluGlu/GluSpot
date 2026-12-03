import SwiftUI

/// Songs on their way into a list.
struct SongBatch: Identifiable { let songs: [Song]; var id: String { songs.map(\.id).joined(separator: ",") } }

/// 加入歌单: every list the songs can go into, per platform.
struct AddToListSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let songs: [Song]
    @State private var making = false
    @State private var name = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach([("gluspot", "本地", "只加到本地；是否同步到平台，看「歌单管理 → 同步权限」"), ("netease", "网络平台 · 网易云音乐", "直接加到平台，本地对应的歌单也会加上"),
                         ("qq", "网络平台 · QQ 音乐", "直接加到平台，本地对应的歌单也会加上")], id: \.0) { p, label, note in
                    let all = model.targets(p)
                    if !all.isEmpty || p == "gluspot" {
                        Section {
                            if p == "gluspot" { Button("新建歌单", systemImage: "plus") { making = true } }
                            ForEach(all) { t in
                                Button { Haptics.confirm(); Task { await model.add(songs, to: t) }; dismiss() } label: {
                                    HStack {
                                        Text(t.name).lineLimit(1)
                                        Spacer()
                                        if p == "gluspot", let l = model.gs.list(t.playlistId), !l.platforms.isEmpty { Marks(platforms: l.platforms) }
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        } header: {
                            HStack(spacing: 8) { if p != "gluspot" { Marks(platforms: [p]) }; Text(label) }
                        } footer: { Text(note) }
                    }
                }
            }
            .navigationTitle(songs.count == 1 ? "加入歌单" : "\(songs.count) 首加入歌单")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { Button("取消") { dismiss() } }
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
        .presentationDetents([.medium, .large])
    }
}

#if os(iOS)
/// A GluSpot list: at once with what is here, then with what its platforms have now.
struct GsListPage: View {
    @Environment(AppModel.self) private var model
    let id: String
    @State private var songs: [Song]?
    @State private var renaming = false
    @State private var name = ""
    @State private var restoring = false
    @State private var deleting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let l = model.gs.list(id)
        CollectionPage(title: l?.name ?? "", cover: l?.sourceArt ?? "", songs: songs, remove: { s in model.remove(s, from: id); Task { songs = await model.resolve(id) } }) {
            Menu {
                Button("重命名", systemImage: "pencil") { name = l?.name ?? ""; renaming = true }
                if let l, !l.sources.isEmpty { Button("恢复平台歌单", systemImage: "arrow.uturn.backward") { restoring = true } }
                Button("删除歌单", systemImage: "trash", role: .destructive) { deleting = true }
            } label: { Image(systemName: "ellipsis") }
        }
        .task(id: id) {
            guard let l = model.gs.list(id) else { return }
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
        .modifier(DeleteList(id: id, asking: $deleting) { dismiss() })
    }
}

#endif

/// Deleting a list, then (where 允许删除平台歌单 is on) asking about the platform's.
struct DeleteList: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: String
    @Binding var asking: Bool
    var gone: () -> Void = {}
    @State private var remote: [PlSource] = []

    func body(content: Content) -> some View {
        content
            .confirmationDialog("删除「\(model.listName(id))」？", isPresented: $asking, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    let r = model.deletableSources(id)
                    model.deleteGs(id)
                    Haptics.drop()
                    model.toast("已删除「\(model.listName(id))」，可以撤回")
                    if r.isEmpty { gone() } else { remote = r }
                }
            } message: { Text("只删本地，可以在「撤回」里恢复。") }
            .alert("平台上的歌单也删除？", isPresented: Binding(get: { !remote.isEmpty }, set: { if !$0 { remote = []; gone() } })) {
                Button("从平台删除", role: .destructive) { model.deleteOnPlatforms(remote); remote = []; gone() }
                Button("只删本地", role: .cancel) { remote = []; gone() }
            } message: { Text(remote.map { "\(PlatformSync.name($0.platform))「\($0.name)」" }.joined(separator: "\n") + "\n\n会从你的账号里删除，无法撤销。") }
    }
}

/// 恢复平台歌单: which source, and whether out of the merged list or beside it.
struct RestoreSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let list: GsPlaylist
    @State private var pick: PlSource?
    @State private var split = true
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                Section("从「\(list.name)」里恢复哪一个？") {
                    ForEach(list.sources, id: \.key) { s in
                        Button { Haptics.tick(); pick = s } label: {
                            HStack(spacing: 10) {
                                Marks(platforms: [s.platform])
                                VStack(alignment: .leading) {
                                    Text(s.name).lineLimit(1)
                                    Text("\(PlatformSync.name(s.platform)) · \(s.count) 首").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if s.key == (pick ?? list.sources.first)?.key { Image(systemName: "checkmark").foregroundStyle(.tint) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if list.sources.count > 1 {
                    Picker("方式", selection: $split) {
                        Text("拆出来").tag(true)
                        Text("另外新增一份").tag(false)
                    }
                    .pickerStyle(.inline)
                }
                Section {
                    Button { go() } label: { if busy { CatLoader().frame(width: 24, height: 24) } else { Text("恢复").frame(maxWidth: .infinity) } }.disabled(busy)
                } footer: {
                    Text(split && list.sources.count > 1 ? "从合并歌单里移出只属于它的歌，其他来源也有的保留；原歌单还留着就恢复原歌单。恢复也是一步，可以撤回。"
                         : "按平台现在的内容新增一份；同名会在后面加数字。恢复也是一步，可以撤回。")
                }
            }
            .navigationTitle("恢复平台歌单")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .presentationDetents([.medium, .large])
    }

    private func go() {
        guard let s = pick ?? list.sources.first else { return }
        busy = true
        Haptics.confirm()
        Task { model.toast(await model.restorePlatform(list.id, s, split: split && list.sources.count > 1)); busy = false; dismiss() }
    }
}

/// 撤回: the last changes, newest first; a tap takes back everything down to it.
struct UndoSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var undo = model.undo
        NavigationStack {
            List {
                Section {
                    if undo.steps.isEmpty { Text("没有可以撤回的改动").foregroundStyle(.secondary) }
                    ForEach(Array(undo.steps.enumerated()), id: \.offset) { i, s in
                        Button {
                            Haptics.threshold()
                            let done = model.takeBack(i + 1)
                            model.toast(done.count == 1 ? "已撤回：" + done[0].label : "已撤回 \(done.count) 步")
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Text("\(i + 1)").font(.system(size: 12, weight: .bold)).frame(width: 26, height: 26)
                                    .background(i == 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.08)), in: .circle).foregroundStyle(i == 0 ? .white : .primary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.label).lineLimit(2)
                                    Text(([Date(timeIntervalSince1970: Double(s.at) / 1000).formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())]
                                          + (s.added.isEmpty ? [] : ["新增 \(s.added.count) 首"]) + (s.before.isEmpty ? [] : ["改动 \(s.before.count) 首"])).joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(i == 0 ? "撤回" : "撤到这步").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tint)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: { Text("点一步，会从最新的一直撤回到它。只撤回本地的改动，已同步到平台的不会撤回。") }
                Section { Picker("保留步数", selection: $undo.limit) { ForEach(1...UndoLog.most, id: \.self) { Text("\($0)").tag($0) } }.pickerStyle(.segmented) } header: { Text("保留步数") }
                Section {
                    @Bindable var model = model
                    Toggle("撤回动画", isOn: $model.undoMotion)
                } footer: { Text("撤回删除的歌单时，封面从垃圾桶飞回它原来的位置。") }
            }
            .navigationTitle("撤回")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #else
            .listStyle(.inset)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        #if os(macOS)
        // A Mac sheet is only as big as its content asks; a list asks for nothing.
        .frame(width: 480, height: 560)
        #endif
        .presentationDetents([.medium, .large])
    }
}

/// 歌单管理: 同步权限 per platform, WebDAV, and the lists deleted here.
struct ManageSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var levels: [String: Int] = [:]
    @State private var address = WebDav.address
    @State private var user = WebDav.user
    @State private var password = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    ForEach(["netease", "qq"], id: \.self) { p in
                        Picker(selection: Binding(get: { levels[p] ?? model.sync.level(p) }, set: { model.sync.setLevel(p, $0); levels[p] = $0; Haptics.tick() })) {
                            Text("只读").tag(0); Text("同步歌曲").tag(1); Text("完全同步").tag(2)
                        } label: { HStack(spacing: 8) { Marks(platforms: [p]); Text(PlatformSync.name(p)) } }
                    }
                } header: { Text("同步权限") } footer: {
                    Text("只读：不改动平台。同步歌曲：这里加歌、删歌、并入别的歌单时，平台上来源的歌单跟着变。完全同步：再加上改名、删除歌单（每次再问一次）、平台删掉的歌这里也删。只会改动你自己创建的歌单；平台没有音源的歌会列出来。QQ 音乐暂不支持改名。")
                }
                Section {
                    TextField("WebDAV 地址", text: $address).textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
                    TextField("账号", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(WebDav.password.isEmpty ? "应用密码" : "应用密码（已保存）", text: $password)
                    Button { save(); Task { await model.syncWebDav() } } label: {
                        LabeledContent("立即同步", value: model.syncing ? "同步中…" : model.syncStatus.isEmpty ? "从未同步" : model.syncStatus)
                    }
                    .disabled(model.syncing || !(address.hasPrefix("https://") || address.hasPrefix("http://")))
                } header: { Text("歌单云同步") } footer: {
                    Text("只同步歌曲信息（歌名、歌手、专辑和各平台的歌曲 ID），存成你 WebDAV 里的 GluSpot/playlists.json。坚果云请填 https://dav.jianguoyun.com/dav/ 和「应用密码」。密码存在钥匙串里。")
                }
                let gone = model.gs.trash()
                if !gone.isEmpty {
                    Section("已删除") {
                        ForEach(gone) { l in
                            HStack {
                                VStack(alignment: .leading) { Text(l.name); Text("\(l.songs.filter(\.alive).count) 首").font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                                Button("恢复") { Haptics.confirm(); model.noted("restore", l.id, "恢复「\(l.name)」") { model.gs.restore(l.id) } }.buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
            .navigationTitle("歌单管理")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { Button("完成") { save(); dismiss() } }
        }
    }

    private func save() {
        WebDav.address = address
        WebDav.user = user
        if !password.isEmpty { WebDav.password = password; password = "" }
    }
}

#if os(iOS)
/// A platform's playlist: the one here that comes from it, when there is one.
struct PlatformList: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist
    var body: some View {
        let key = (QqSong.isQq(playlist.id) ? "qq:" : "netease:") + playlist.id
        if let l = model.gs.live.first(where: { $0.sources.contains { $0.key == key } }) { GsListPage(id: l.id) } else { PlaylistPage(playlist: playlist) }
    }
}
#endif
