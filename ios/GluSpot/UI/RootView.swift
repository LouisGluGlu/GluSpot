import SwiftUI

/// The four tabs of the Android app (推荐、歌单、搜索、我的) under the system's liquid-glass tab bar.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @State private var playerOpen = false

    var body: some View {
        @Bindable var model = model
        TabView {
            Tab("推荐", systemImage: "house.fill") { NavigationStack { HomePage().songDestinations() } }
            Tab("歌单", systemImage: "music.note.list") { NavigationStack { PlaylistsPage().songDestinations() } }
            Tab("我的", systemImage: "person.crop.circle") { NavigationStack { MePage() } }
            Tab("搜索", systemImage: "magnifyingglass", role: .search) { NavigationStack { SearchPage() } }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory { MiniPlayer(open: { if player.current != nil { playerOpen = true } }) }
        .fullScreenCover(isPresented: $playerOpen) {
            PlayerPage().environment(model).environment(player).preferredColorScheme(model.theme.scheme)
        }
        .sheet(isPresented: $model.loginOpen) { LoginPage() }
        .overlay(alignment: .top) { Notice() }
    }
}

/// Short messages from the app or the player, gone after three seconds.
private struct Notice: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    private var text: String? { model.error ?? player.message }

    var body: some View {
        ZStack {
            if let text {
                Text(text).font(.subheadline).padding(.horizontal, 16).padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule).padding(.horizontal, 20)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(3))
                        if Task.isCancelled { return }
                        model.error = nil
                        player.message = nil
                    }
            }
        }
        .animation(.snappy, value: text)
    }
}

struct MiniPlayer: View {
    @Environment(Player.self) private var player
    let open: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let song = player.current {
                Cover(url: song.artworkUrl, px: 120, radius: 7).frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(line ?? song.artist).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { player.toggle() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill").frame(width: 32, height: 32)
                }
                .accessibilityLabel(player.playing ? "暂停" : "播放")
                Button { player.next() } label: { Image(systemName: "forward.fill").frame(width: 32, height: 32) }
                    .accessibilityLabel("下一首")
            } else {
                Image(systemName: "music.note")
                Text("未在播放").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .contentShape(.rect)
        .onTapGesture(perform: open)
    }

    private var line: String? {
        let i = player.lyrics.index(at: player.positionMs)
        return i >= 0 ? player.lyrics.lines[i].text : nil
    }
}

struct Cover: View {
    let url: String
    var px = 300
    var radius: CGFloat = 10

    var body: some View {
        Color.secondary.opacity(0.15)
            .overlay {
                AsyncImage(url: Art.sized(url, px)) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "music.note").foregroundStyle(.tertiary)
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func songDestinations() -> some View {
        navigationDestination(for: Playlist.self) { PlaylistPage(playlist: $0) }
    }
}
