import SwiftUI

struct PlaylistTile: View {
    let playlist: Playlist

    var body: some View {
        NavigationLink(value: playlist) {
            VStack(alignment: .leading, spacing: 6) {
                Cover(url: playlist.artworkUrl, radius: 14).aspectRatio(1, contentMode: .fit)
                Text(playlist.title).font(.caption).lineLimit(2).multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(.plain)
    }
}

struct PlaylistsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if model.account == nil, model.qqAccount == nil {
                Button("登录后查看歌单") { model.loginOpen = true }
            } else {
                group("我的歌单", model.playlists.filter(\.owned))
                group("收藏的歌单", model.playlists.filter { !$0.owned })
            }
            group("QQ 音乐", model.qqPlaylists)
        }
        .barsPage()
        .navigationTitle("歌单")
        .refreshable { await model.refresh() }
    }

    @ViewBuilder private func group(_ title: String, _ lists: [Playlist]) -> some View {
        if !lists.isEmpty {
            Section(title) {
                ForEach(lists) { p in
                    NavigationLink(value: p) {
                        HStack(spacing: 12) {
                            Cover(url: p.artworkUrl, px: 150).frame(width: 48, height: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.title).lineLimit(1)
                                Text("\(p.trackCount) 首").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct PlaylistPage: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist
    @State private var songs: [Song]?
    @State private var failed: String?

    var body: some View {
        Group {
            if let songs { SongListPage(title: playlist.title, songs: songs) }
            else if let failed {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "exclamationmark.triangle")
                } description: { Text(failed) } actions: { Button("重试") { Task { await load() } } }
            } else { ProgressView() }
        }
        .navigationTitle(playlist.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if songs == nil { await load() } }
        .toolbar {
            if !model.signedIn.isEmpty {
                Button(model.pinned(playlist.id) ? "取消置顶" : "置顶到首页", systemImage: model.pinned(playlist.id) ? "pin.slash" : "pin") { Haptics.confirm(); model.togglePin(playlist) }
            }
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
    @Environment(Player.self) private var player
    let title: String
    let songs: [Song]

    var body: some View {
        List {
            Button { player.play(songs, at: 0) } label: { Label("播放全部（\(songs.count)）", systemImage: "play.fill") }
                .disabled(songs.isEmpty)
                .listRowBackground(Color.clear)
            ForEach(Array(songs.enumerated()), id: \.offset) { i, song in SongRow(song: song) { player.play(songs, at: i) } }.listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .barsPage()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SongRow: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let song: Song
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            HStack(spacing: 12) {
                Cover(url: song.artworkUrl, px: 150, radius: 8).frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title).lineLimit(1)
                        .foregroundStyle(player.current?.id == song.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if model.liked.contains(song.id) { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.tint) }
            }
            .opacity(song.playable == false ? 0.45 : 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(song) }
            Button(model.liked.contains(song.id) ? "取消喜欢" : "喜欢", systemImage: "heart") { Task { await model.toggleLike(song) } }
        }
    }
}

/// 搜索: every platform at once as you type, the best match large; a tap plays the song right after the current one.
struct SearchPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @AppStorage("searchHistory") private var stored = ""
    @State private var query = ""
    @State private var results: [MoreSearch.Row]?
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
                ForEach(Array(results.enumerated()), id: \.element.song.id) { i, row in
                    Button { play(row.song) } label: { if i == 0 { best(row) } else { line(row) } }
                        .buttonStyle(CardPress())
                        .contextMenu {
                            Button("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(row.song) }
                        }
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
                }
            } else if busy {
                ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden)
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
        let lists = await [(name: "netease", songs: netease), (name: "qq", songs: qq), (name: "apple", songs: apple), (name: "kugou", songs: kugou)]
        if Task.isCancelled { return }
        withAnimation(.appleSmooth) { results = MoreSearch.merge(lists, signedIn: model.signedIn) }
        busy = false
    }
}

/// The platforms a song is on: small squares, each half over the next.
struct Marks: View {
    let platforms: [String]
    private static let look: [String: (String, Color)] = ["netease": ("网", Brand.netease), "qq": ("Q", Color(red: 0.19, green: 0.76, blue: 0.49)),
                                                          "apple": ("A", Color(red: 0.98, green: 0.18, blue: 0.28)), "kugou": ("酷", Color(red: 0.17, green: 0.64, blue: 0.98))]
    var body: some View {
        HStack(spacing: -6) {
            ForEach(Array(platforms.prefix(4).enumerated()), id: \.element) { i, p in
                let l = Self.look[p] ?? ("G", Brand.gluspot)
                Text(l.0).font(.system(size: 10, weight: .black)).foregroundStyle(.white).frame(width: 18, height: 18)
                    .background(l.1, in: .rect(cornerRadius: 5.5)).shadow(radius: 1).zIndex(Double(-i))
            }
        }
    }
}
