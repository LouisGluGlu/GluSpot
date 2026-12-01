import Observation
import SwiftUI

enum Platform: String, Identifiable {
    case netease, qq, bili
    var id: String { rawValue }
    var label: String { self == .netease ? "网易云音乐" : self == .qq ? "QQ 音乐" : "哔哩哔哩" }
}

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { self == .system ? "跟随系统" : self == .light ? "浅色" : "深色" }
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
}

enum Background: String {
    case sea = "sea_level", solid = "solid_album", dynamic
    /// 纯色 in either form: with 随副歌变色 it is the sea.
    var solidFamily: Bool { self != .dynamic }
    static func stored() -> Background {
        if let s = UserDefaults.standard.string(forKey: "backgroundStyle") { return Background(rawValue: s) ?? .sea }
        return UserDefaults.standard.object(forKey: "seaChange") as? Bool ?? true ? .sea : .solid
    }
}

/// 歌词字体: weight (400...900), size, centred, translation size, blur.
struct LyricStyle: Codable, Equatable {
    var weight = 700, scale = 1.0, center = false, translationScale = 1.0, blur = true
    var font: Font.Weight { weight >= 900 ? .black : weight >= 700 ? .bold : weight >= 500 ? .medium : .regular }
    var uiFont: UIFont.Weight { weight >= 900 ? .black : weight >= 700 ? .bold : weight >= 500 ? .medium : .regular }
    static func stored() -> LyricStyle {
        UserDefaults.standard.data(forKey: "lyricStyle").flatMap { try? JSONDecoder().decode(LyricStyle.self, from: $0) } ?? LyricStyle()
    }
    func store() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: "lyricStyle") } }
}

@MainActor @Observable
final class AppModel {
    @ObservationIgnored let client = NcmClient()
    @ObservationIgnored let api: NeteaseApi
    @ObservationIgnored let qq = QqMusic()
    @ObservationIgnored let bili = Bilibili()
    let player: Player
    var qqAccount: Account?
    var biliAccount: BiliAccount?
    private(set) var qqPlaylists: [Playlist] = []
    /// 补全音源: a matching Bilibili upload when no platform can play a song.
    var biliFallback = UserDefaults.standard.bool(forKey: "biliFallback") { didSet { UserDefaults.standard.set(biliFallback, forKey: "biliFallback") } }

    private(set) var account: Account?
    private(set) var playlists: [Playlist] = []
    var recommended: [Playlist] = []
    var recommendedLoading = false
    /// The home page's blocks in the user's order.
    var sections: [HomeSection] = UserDefaults.standard.data(forKey: "home.sections").flatMap { try? JSONDecoder().decode([HomeSection].self, from: $0) } ?? [] {
        didSet { if let d = try? JSONEncoder().encode(sections) { UserDefaults.standard.set(d, forKey: "home.sections") } }
    }
    var homeCols = UserDefaults.standard.object(forKey: "home.cols") as? Int ?? 4 { didSet { UserDefaults.standard.set(homeCols, forKey: "home.cols") } }
    var roamMode = RoamMode.of(UserDefaults.standard.string(forKey: "roam.netease") ?? "") {
        didSet { UserDefaults.standard.set(roamMode.id, forKey: "roam.netease"); roamNext = [] }
    }
    var roamNext: [Song] = []
    @ObservationIgnored var roamAt = Date.distantPast
    /// 配色: "follow" the playing cover, or "custom" (accentColor; also used while nothing plays).
    var accentMode = UserDefaults.standard.string(forKey: "accentMode") ?? "follow" { didSet { UserDefaults.standard.set(accentMode, forKey: "accentMode") } }
    var accentColor = UserDefaults.standard.object(forKey: "accentColor") as? Int ?? 0x007AFF { didSet { UserDefaults.standard.set(accentColor, forKey: "accentColor") } }
    var hideStatusBar = UserDefaults.standard.bool(forKey: "hideStatusBar") { didSet { UserDefaults.standard.set(hideStatusBar, forKey: "hideStatusBar") } }
    private(set) var daily: [Song] = []
    private(set) var liked: Set<String> = []
    private(set) var ready = false
    /// Which platform's sign-in is open.
    var login: Platform?
    var loginOpen: Bool { get { login != nil } set { login = newValue ? .netease : nil } }
    var error: String?
    var theme = ThemeMode(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .system {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }
    var showTranslation = UserDefaults.standard.object(forKey: "translation") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showTranslation, forKey: "translation") }
    }
    /// Stored with the desktop's names: sea_level, solid_album, dynamic.
    var background = Background.stored() { didSet { UserDefaults.standard.set(background.rawValue, forKey: "backgroundStyle") } }
    var solidMix = UserDefaults.standard.object(forKey: "solidMix") as? Double ?? 0.68 {
        didSet { UserDefaults.standard.set(solidMix, forKey: "solidMix") }
    }
    var lyricStyle = LyricStyle.stored() { didSet { lyricStyle.store() } }
    /// 显示歌词: the play bar's second row is the line being sung.
    var barLyrics = UserDefaults.standard.bool(forKey: "barLyrics") { didSet { UserDefaults.standard.set(barLyrics, forKey: "barLyrics") } }
    var haptics = Haptics.level { didSet { Haptics.level = haptics } }

    init() {
        api = NeteaseApi(client: client)
        player = Player(api: api, streams: Streams(api: api, qq: qq, bili: bili))
    }

    func restore() async {
        if await client.loggedIn { account = try? await api.account() }
        ready = true
        if await qq.loggedIn { qqAccount = await qq.account() }
        await refresh()
        biliAccount = await bili.account()
    }

    func refresh() async {
        adoptSections()
        if recommended.isEmpty { recommendedLoading = true }
        if let l = try? await api.recommendedPlaylists(), !l.isEmpty { recommended = l }
        recommendedLoading = false
        if qqAccount != nil { qqPlaylists = (try? await qq.playlists()) ?? qqPlaylists }
        guard let a = account else { return }
        do {
            playlists = try await api.playlists(userId: a.userId)
            daily = try await api.dailySongs()
            liked = try await api.likedIds(userId: a.userId)
        } catch { report(error) }
        await prefetchRoam()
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

    /// A page another page (or the player) asks for, opened over the tab.
    var route: Route?
    var playerUp = false
    func open(_ r: Route) { route = r }

    let charts = ChartsData()
    /// Artist pages opened lately, shown at once when opened again.
    @ObservationIgnored private var artists: [ArtistData] = []
    func artistData(_ name: String, _ id: Int?) -> ArtistData {
        if let d = artists.first(where: { $0.name == name && Date().timeIntervalSince($0.made) < 900 && (!$0.songs.isEmpty || $0.loading) }) { return d }
        artists.removeAll { $0.name == name }
        let d = ArtistData(name, id)
        artists = artists.suffix(11) + [d]
        return d
    }

    func qqSignedIn(_ a: Account) {
        qqAccount = a
        login = nil
        Task { await refresh() }
    }

    func logoutQq() async { await qq.logout(); qqAccount = nil; qqPlaylists = [] }
    func logoutBili() async { await bili.logout(); biliAccount = nil }

    func tracks(_ id: String) async throws -> [Song] { QqSong.isQq(id) ? try await qq.playlistTracks(id) : try await api.playlistTracks(id) }

    var signedIn: Set<String> { Set((account == nil ? [] : ["netease"]) + (qqAccount == nil ? [] : ["qq"])) }

    func toggleLike(_ song: Song) async {
        if QqSong.isQq(song.id), qqAccount != nil {
            let on = !liked.contains(song.id)
            mark(song.id, on)
            do { try await qq.like(song.id, on) } catch { mark(song.id, !on); report(error) }
            return
        }
        guard LyricService.isNetease(song.id) else { error = "这首歌不在网易云，暂时不能收藏"; return }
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
