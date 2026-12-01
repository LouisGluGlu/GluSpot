import SwiftUI

struct HomePage: View {
    @Environment(AppModel.self) private var model
    private let columns = [GridItem(.adaptive(minimum: 105), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if !model.daily.isEmpty {
                    NavigationLink { SongListPage(title: "每日推荐", songs: model.daily) } label: {
                        HStack(spacing: 14) {
                            Cover(url: model.daily[0].artworkUrl, px: 200, radius: 12).frame(width: 72, height: 72)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("每日推荐").font(.headline)
                                Text("\(model.daily.count) 首，每天更新").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                if model.ready, model.account == nil {
                    Button("登录网易云音乐") { model.loginOpen = true }.buttonStyle(.glassProminent).controlSize(.large)
                }
                Text("推荐歌单").font(.title3.bold())
                LazyVGrid(columns: columns, spacing: 16) { ForEach(model.recommended) { PlaylistTile(playlist: $0) } }
            }
            .padding(.horizontal, 16)
        }
        .barsPage()
        .navigationTitle("推荐")
        .refreshable { await model.refresh() }
    }
}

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
            if model.account == nil {
                Button("登录后查看歌单") { model.loginOpen = true }
            } else {
                group("我的歌单", model.playlists.filter(\.owned))
                group("收藏的歌单", model.playlists.filter { !$0.owned })
            }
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
    }

    private func load() async {
        failed = nil
        do { songs = try await model.api.playlistTracks(playlist.id) } catch {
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

struct SearchPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @AppStorage("searchHistory") private var stored = ""
    @State private var query = ""
    @State private var results: [Song]?
    @State private var busy = false
    @State private var task: Task<Void, Never>?

    private var history: [String] { stored.isEmpty ? [] : stored.components(separatedBy: "\n") }

    var body: some View {
        List {
            if busy {
                ProgressView().frame(maxWidth: .infinity)
            } else if let results {
                if results.isEmpty { ContentUnavailableView.search(text: query) }
                ForEach(Array(results.enumerated()), id: \.offset) { i, song in SongRow(song: song) { player.play(results, at: i) } }
            } else {
                ForEach(history, id: \.self) { h in Button(h) { query = h; search() } }
                    .onDelete { gone in
                        stored = history.enumerated().filter { !gone.contains($0.offset) }.map(\.element).joined(separator: "\n")
                    }
            }
        }
        .listStyle(.plain)
        .barsPage()
        .navigationTitle("搜索")
        .searchable(text: $query, prompt: "歌曲、歌手")
        .onSubmit(of: .search) { search() }
        .onChange(of: query) { _, q in if q.isEmpty { task?.cancel(); busy = false; results = nil } }
    }

    private func search() {
        let q = query.trimmed
        if q.isEmpty { return }
        stored = ([q] + history.filter { $0 != q }).prefix(20).joined(separator: "\n")
        task?.cancel()
        busy = true
        task = Task {
            do {
                let found = try await model.api.search(q)
                if Task.isCancelled { return }
                results = found
            } catch {
                if Task.isCancelled { return }
                model.report(error)
            }
            busy = false
        }
    }
}

struct MePage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @State private var confirmLogout = false
    @State private var fontOpen = false

    var body: some View {
        @Bindable var model = model
        @Bindable var player = player
        Form {
            Section {
                if let a = model.account {
                    HStack(spacing: 14) {
                        Cover(url: a.avatarUrl, px: 150, radius: 28).frame(width: 56, height: 56)
                        Text(a.nickname).font(.headline)
                    }
                    Button("退出登录", role: .destructive) { confirmLogout = true }
                } else {
                    Button("登录网易云音乐") { model.loginOpen = true }
                }
            }
            Section("播放") {
                Picker("音质", selection: $player.quality) { ForEach(Quality.levels, id: \.key) { Text($0.label).tag($0.key) } }
                Toggle("显示译文", isOn: $model.showTranslation)
            }
            Section("外观") {
                Picker("主题", selection: $model.theme) { ForEach(ThemeMode.allCases) { Text($0.label).tag($0) } }
                Picker("背景样式", selection: Binding(get: { model.background.solidFamily }, set: { solid in
                    if solid != model.background.solidFamily { model.background = solid ? .sea : .dynamic }
                })) { Text("纯色").tag(true); Text("灵动").tag(false) }
                if model.background.solidFamily {
                    Toggle("随副歌变色", isOn: Binding(get: { model.background == .sea }, set: { model.background = $0 ? .sea : .solid }))
                }
                Toggle("播放条显示歌词", isOn: $model.barLyrics)
                Button("歌词字体") { fontOpen = true }.foregroundStyle(.primary)
                Picker("震动", selection: $model.haptics) { Text("无").tag(0); Text("轻度").tag(1); Text("重度").tag(2) }
            }
        }
        .barsPage()
        .navigationTitle("我的")
        .sheet(isPresented: $fontOpen) { FontSheet().presentationDetents([.medium, .large]) }
        .confirmationDialog("退出登录？", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { Task { await model.logout() } }
        }
    }
}
