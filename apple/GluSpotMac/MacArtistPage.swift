import SwiftUI

/// An artist (iOS `ArtistPage`, from the shared `ArtistData`): photo and name, what they do, play / shuffle,
/// hot songs, albums and the bio. The MV header the phone plays is left out on the Mac for now.
struct MacArtistPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    let name: String
    let id: Int?
    let pane: MacPane
    @State private var data: ArtistData?
    @State private var all = false
    @State private var bioOpen = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacPaneHeader(title: "", pane: pane)
                if let d = data { content(d) }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
        .onAppear {
            if data == nil { data = model.artistData(name, id) }
            data?.load(model)
        }
    }

    @ViewBuilder private func content(_ d: ArtistData) -> some View {
        HStack(spacing: 18) {
            CoverImage(url: d.info?.avatar ?? "", px: 400, radius: 70).frame(width: 140, height: 140).clipShape(.circle)
            VStack(alignment: .leading, spacing: 6) {
                Text(d.info?.name ?? d.name).font(.system(size: 30, weight: .bold)).lineLimit(2)
                let facts = Array(d.head?.roles.prefix(2) ?? []) + (d.info.map { ["\($0.songCount) 首歌曲", "\($0.albumCount) 张专辑"] } ?? [])
                    + (d.mvs.isEmpty ? [] : ["\(d.mvs.count) 支 MV"])
                if !facts.isEmpty { Text(facts.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        if !d.songs.isEmpty {
            HStack {
                Button { player.play(d.songs, at: 0) } label: { Label("播放热门歌曲", systemImage: "play.fill") }.buttonStyle(.borderedProminent)
                Button { player.play(d.songs.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle") }
            }
            Text("热门歌曲").font(.title2.weight(.bold))
            MacSongTable(songs: all ? d.songs : Array(d.songs.prefix(10)), compact: pane == .left)
            if d.songs.count > 10 {
                Button(all ? "收起" : "全部 \(d.songs.count) 首") { withAnimation(.appleSmooth) { all.toggle() } }.buttonStyle(.link)
            }
        }
        if d.loading { ProgressView().frame(maxWidth: .infinity).padding(30) }
        if !d.albums.isEmpty {
            Text("专辑").font(.title2.weight(.bold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16)], alignment: .leading, spacing: 16) {
                ForEach(d.albums) { a in
                    Button { shell.open(.album(a)) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            CoverImage(url: a.artworkUrl, px: 300, radius: 10).aspectRatio(1, contentMode: .fit)
                            Text(a.name).font(.callout.weight(.medium)).lineLimit(1)
                            if a.publishTime > 0 {
                                Text(Date(timeIntervalSince1970: TimeInterval(a.publishTime) / 1000), format: .dateTime.year())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if !d.bio.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("简介").font(.title2.weight(.bold))
                Text(d.bio).font(.system(size: 14)).lineSpacing(5).opacity(0.85).lineLimit(bioOpen ? nil : 4)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 20, style: .continuous))
            .contentShape(.rect)
            .onTapGesture { withAnimation(.appleSmooth) { bioOpen.toggle() } }
        }
        if !d.loading, d.songs.isEmpty, d.albums.isEmpty { MacEmpty(text: "未找到该歌手的资料") }
    }
}

/// An album's songs (iOS `AlbumPage`).
struct MacAlbumPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let album: Album
    let pane: MacPane
    @State private var songs: [Song]?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacPaneHeader(title: "", pane: pane)
                HStack(alignment: .bottom, spacing: 18) {
                    CoverImage(url: album.artworkUrl, px: 400, radius: 12).frame(width: 160, height: 160)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(album.name).font(.system(size: 26, weight: .bold)).lineLimit(2)
                        if let s = songs, !s.isEmpty {
                            HStack {
                                Button { player.play(s, at: 0) } label: { Label("播放", systemImage: "play.fill") }.buttonStyle(.borderedProminent)
                                Button { player.play(s.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle") }
                            }
                        }
                    }
                }
                if let s = songs {
                    if s.isEmpty { MacEmpty(text: "这张专辑没有可播放的歌曲") } else { MacSongTable(songs: s, compact: pane == .left) }
                } else { ProgressView().frame(maxWidth: .infinity).padding(30) }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
        .task(id: album.id) {
            if songs == nil { do { songs = try await model.api.album(album.id) } catch { if !Task.isCancelled { songs = []; model.report(error) } } }
        }
    }
}
