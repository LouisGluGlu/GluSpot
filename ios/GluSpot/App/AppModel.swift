import Observation
import SwiftUI

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { self == .system ? "跟随系统" : self == .light ? "浅色" : "深色" }
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
}

@MainActor @Observable
final class AppModel {
    @ObservationIgnored let client = NcmClient()
    @ObservationIgnored let api: NeteaseApi
    let player: Player

    private(set) var account: Account?
    private(set) var playlists: [Playlist] = []
    private(set) var recommended: [Playlist] = []
    private(set) var daily: [Song] = []
    private(set) var liked: Set<String> = []
    private(set) var ready = false
    var loginOpen = false
    var error: String?
    var theme = ThemeMode(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }
    var showTranslation = UserDefaults.standard.object(forKey: "translation") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showTranslation, forKey: "translation") }
    }
    /// 随副歌变色
    var seaChange = UserDefaults.standard.object(forKey: "seaChange") as? Bool ?? true {
        didSet { UserDefaults.standard.set(seaChange, forKey: "seaChange") }
    }

    init() {
        api = NeteaseApi(client: client)
        player = Player(api: api)
    }

    func restore() async {
        if await client.loggedIn { account = try? await api.account() }
        ready = true
        await refresh()
    }

    func refresh() async {
        if let l = try? await api.recommendedPlaylists() { recommended = l }
        guard let a = account else { return }
        do {
            playlists = try await api.playlists(userId: a.userId)
            daily = try await api.dailySongs()
            liked = try await api.likedIds(userId: a.userId)
        } catch { report(error) }
    }

    func loggedIn() async {
        account = try? await api.account()
        loginOpen = false
        // Closing the sheet cancels the sign-in task this runs in, so the library loads in its own.
        Task { await refresh() }
    }

    func logout() async {
        player.stop()
        await client.clearSession()
        account = nil
        playlists = []
        daily = []
        liked = []
    }

    func toggleLike(_ song: Song) async {
        guard account != nil else { loginOpen = true; return }
        let on = !liked.contains(song.id)
        mark(song.id, on)
        do { try await api.like(song.id, on) } catch {
            mark(song.id, !on)
            report(error)
        }
    }

    private func mark(_ id: String, _ on: Bool) { if on { liked.insert(id) } else { liked.remove(id) } }

    func report(_ e: Error) {
        if e is CancellationError { return }
        error = e.localizedDescription
        if (e as? NcmError)?.code == "auth_required" { account = nil }
    }
}
