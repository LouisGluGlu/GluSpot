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
        .toolbar {
            if model.account != nil {
                Button(model.pinned(playlist.id) ? "取消置顶" : "置顶到首页", systemImage: model.pinned(playlist.id) ? "pin.slash" : "pin") { Haptics.confirm(); model.togglePin(playlist) }
            }
        }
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
