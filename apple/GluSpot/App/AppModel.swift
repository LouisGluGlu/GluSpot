import AVFoundation
import Observation
import SwiftUI

enum Platform: String, Identifiable {
    case netease, qq
    var id: String { rawValue }
    var label: String { self == .netease ? "网易云音乐" : "QQ 音乐" }
}

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { self == .system ? "跟随系统" : self == .light ? "浅色" : "深色" }
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
}

enum Background: String {
    case sea = "sea_level", solid = "solid_album", dynamic
    /// 无: plain #101114 / #F7F7F5, no cover colour anywhere (library, play bar, player page), no chorus change.
    case none
    /// 纯色 in either form: with 随副歌变色 it is the sea.
    var solidFamily: Bool { self == .sea || self == .solid }

    /// 背景样式 as the pickers show it.
    enum Family: String, CaseIterable, Identifiable { case solid = "纯色", dynamic = "灵动", none = "无"; var id: Self { self } }
    var family: Family { switch self { case .sea, .solid: .solid; case .dynamic: .dynamic; case .none: .none } }
    /// The style a picker moves to: 纯色 starts with 随副歌变色 on, as before.
    func with(_ f: Family) -> Background {
        guard f != family else { return self }
        switch f { case .solid: return .sea; case .dynamic: return .dynamic; case .none: return .none }
    }
    static func stored() -> Background {
        if let s = UserDefaults.standard.string(forKey: "backgroundStyle") { return Background(rawValue: s) ?? .sea }
        return UserDefaults.standard.object(forKey: "seaChange") as? Bool ?? true ? .sea : .solid
    }
}

/// 底栏排布: how the tab bar and the play bar share the bottom of the screen.
enum BarLayout: String, CaseIterable, Identifiable {
    /// 上下分布: two glasses, the play bar over the tab bar.
    case split
    /// 合并: the same two rows in one glass, closer together.
    case merged
    /// 单行紧凑: one row, tabs on the left and the play bar on the right, one of them open at a time.
    case compact
    var id: Self { self }
    var label: String { switch self { case .split: "上下分布"; case .merged: "合并"; case .compact: "单行紧凑" } }
    var note: String {
        switch self {
        case .split: "播放条和标签栏是上下两块玻璃"
        case .merged: "播放条和标签栏放在同一块玻璃里，更紧凑"
        case .compact: "一行：左边标签栏，右边播放条，点哪边展开哪边"
        }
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
    let providers = ProviderStore()
    let player: Player
    let gs = GsStore(file: URL.applicationSupportDirectory.appending(path: "playlists.json"))
    let undo = UndoLog(file: URL.applicationSupportDirectory.appending(path: "undo.json"))
    @ObservationIgnored let sync: PlatformSync
    @ObservationIgnored private(set) var importer: ImportCenter!
    /// What a merge did on the platforms, and the songs they don't have (shown once).
    var syncReport: (text: String, missing: [String])?
    var syncStatus = WebDav.last
    var syncing = false
    /// The 歌单 tiles' order.
    var plOrder: [String] = UserDefaults.standard.stringArray(forKey: "pl.order") ?? [] { didSet { UserDefaults.standard.set(plOrder, forKey: "pl.order") } }
    var plCols = UserDefaults.standard.object(forKey: "pl.cols") as? Int ?? 3 { didSet { UserDefaults.standard.set(plCols, forKey: "pl.cols") } }
    /// cover, albums (its songs stacked) or mix.
    var plCover = UserDefaults.standard.string(forKey: "pl.cover") ?? "cover" { didSet { UserDefaults.standard.set(plCover, forKey: "pl.cover") } }
    var qqAccount: Account?
    private(set) var qqPlaylists: [Playlist] = []

    private(set) var account: Account?
    private(set) var playlists: [Playlist] = []
    var recommended: [Playlist] = []
    var recommendedLoading = false
    /// The home page's blocks in the user's order.
    var sections: [HomeSection] = UserDefaults.standard.data(forKey: "home.sections").flatMap { try? JSONDecoder().decode([HomeSection].self, from: $0) } ?? [] {
        didSet { if let d = try? JSONEncoder().encode(sections) { UserDefaults.standard.set(d, forKey: "home.sections") } }
    }
    var homeCols = UserDefaults.standard.object(forKey: "home.cols") as? Int ?? 4 { didSet { UserDefaults.standard.set(homeCols, forKey: "home.cols") } }
    /// 撤回动画: a list taken back flies out of the bin into its place. On unless turned off.
    var undoMotion = UserDefaults.standard.object(forKey: "undo.motion") as? Bool ?? true { didSet { UserDefaults.standard.set(undoMotion, forKey: "undo.motion") } }
    /// Lists that 撤回 just brought back, waiting for the playlists page to fly them home.
    var returning: Returning?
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
    /// Stored with the desktop's names: sea_level, solid_album, dynamic, none.
    var background = Background.stored() { didSet { UserDefaults.standard.set(background.rawValue, forKey: "backgroundStyle") } }
    /// The cover's colour for everything that takes it; nothing under 无.
    var coverTint: Rgb? { background == .none ? nil : player.tint }
    /// 配色 跟随封面: the cover's colour (nothing under 无).
    var followAccent: Rgb? { accentMode == "follow" ? coverTint : nil }
    /// 配色 跟随封面 under 无: near-black on light; a mid grey on dark, since prominent buttons keep white labels.
    func neutralAccent(dark: Bool) -> Rgb? {
        accentMode == "follow" && background == .none ? Rgb(hex: dark ? 0x7A7A80 : 0x1C1C1E) : nil
    }
    /// 纯色: how much of the theme's black (dark) or white (light) goes into the cover colour.
    var solidMix = UserDefaults.standard.object(forKey: "solidMix") as? Double ?? 0.4 {
        didSet { UserDefaults.standard.set(solidMix, forKey: "solidMix") }
    }
    /// 随副歌变色 has its own share, at most 40 %, so both colours stay colours.
    var seaMix = UserDefaults.standard.object(forKey: "seaMix") as? Double ?? 0.4 {
        didSet { UserDefaults.standard.set(seaMix, forKey: "seaMix") }
    }
    /// The share the current background uses.
    var mix: Double { background == .sea ? min(Tint.seaMixMost, seaMix) : solidMix }
    var lyricStyle = LyricStyle.stored() { didSet { lyricStyle.store() } }
    /// 显示歌词: the play bar's second row is the line being sung.
    var barLyrics = UserDefaults.standard.bool(forKey: "barLyrics") { didSet { UserDefaults.standard.set(barLyrics, forKey: "barLyrics") } }
    var haptics = Haptics.level { didSet { Haptics.level = haptics } }
    var barLayout = BarLayout(rawValue: UserDefaults.standard.string(forKey: "bars.layout") ?? "") ?? .split {
        didSet { UserDefaults.standard.set(barLayout.rawValue, forKey: "bars.layout") }
    }
    /// 固定底栏: scrolling no longer folds the bars (单行紧凑 never folds).
    var barsPinned = UserDefaults.standard.bool(forKey: "bars.pinned") { didSet { UserDefaults.standard.set(barsPinned, forKey: "bars.pinned") } }

    init() {
        api = NeteaseApi(client: client)
        Self.dropBilibili()
        player = Player(api: api, streams: Streams(api: api, qq: qq, providers: providers))
        sync = PlatformSync(api: api, qq: qq)
        importer = ImportCenter(self)
        sleep.attach(player)
    }

    func restore() async {
        if await client.loggedIn { account = try? await api.account() }
        ready = true
        if await qq.loggedIn { qqAccount = await qq.account() }
        await refresh()
    }

    func refresh() async {
        adoptSections()
        if recommended.isEmpty { recommendedLoading = true }
        if let l = try? await api.recommendedPlaylists(), !l.isEmpty { recommended = l }
        recommendedLoading = false
        if qqAccount != nil { qqPlaylists = (try? await qq.playlists()) ?? qqPlaylists }
        defer { mirrorPlatforms() }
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
        recommended = []
        roamNext = []
        loginOpen = false
        // Closing the sheet cancels the sign-in task this runs in, so the library loads in its own.
        Task { await refresh() }
    }

    /// 网页登录 handed over the page's session; it is kept only if NetEase answers with an account for it.
    func webSignedIn(_ cookies: [String: String]) async -> Bool {
        await client.adoptWebSession(cookies)
        guard await client.loggedIn, let a = try? await api.account() else { await client.clearSession(); return false }
        account = a
        await loggedIn()
        return true
    }

    func logout() async {
        player.stop()
        await client.clearSession()
        account = nil
        playlists = []
        daily = []
        liked = []
        // Another account's picks never stay on the page.
        recommended = []
        roamNext = []
    }

    /// A page another page (or the player) asks for, opened over the tab.
    var route: Route?
    /// The player page covers the library: from the moment it starts to open until it has fully closed.
    var playerUp = false
    func open(_ r: Route) { route = r }

    /// Set to bring the player up.
    var wantsPlayer = false
    /// Songs on their way into a list (加入歌单).
    var adding: [Song]?
    /// 专辑块 hides the status bar.
    var wallUp = false

    /// 私人 DJ: voices between the songs of NetEase's default roaming.
    var djEnabled = UserDefaults.standard.bool(forKey: "dj") { didSet { UserDefaults.standard.set(djEnabled, forKey: "dj"); roamNext = [] } }
    var djVoice = UserDefaults.standard.string(forKey: "djVoice") ?? "" { didSet { UserDefaults.standard.set(djVoice, forKey: "djVoice"); roamNext = [] } }
    private(set) var djVoices: [DjVoice] = []
    var djChosen: String { djVoices.first { $0.id == djVoice }?.id ?? djVoices.first { $0.isDefault }?.id ?? djVoices.first?.id ?? "" }
    func loadDjVoices() async { if djVoices.isEmpty { djVoices = (try? await api.djVoices()) ?? [] } }

    /// The next roaming songs, with introductions when the DJ is on (a chosen style plays without it).
    func roamBatch() async throws -> [Song] {
        if djEnabled, roamMode.id == "DEFAULT" {
            await loadDjVoices()
            if !djChosen.isEmpty, let songs = try? await api.personalDj(djChosen), !songs.isEmpty { return songs }
        }
        return try await api.personalFm(roamMode)
    }

    /// Plays a voice's sample; the music pauses for it and carries on after.
    @ObservationIgnored private var sample: (player: AVPlayer, end: NSObjectProtocol)?
    @ObservationIgnored private var sampleResume = false
    func previewDj(_ id: String) {
        guard let url = djVoices.first(where: { $0.id == id })?.sample else { return }
        if let s = sample { s.player.pause(); NotificationCenter.default.removeObserver(s.end) } else { sampleResume = player.playing }
        player.pause()
        let item = AVPlayerItem(url: url), p = AVPlayer(playerItem: item)
        let end = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let s = self.sample, s.player === p else { return }
                NotificationCenter.default.removeObserver(s.end)
                self.sample = nil
                if self.sampleResume { self.player.resume() }
            }
        }
        sample = (p, end)
        p.play()
    }

    /// Songs' moving covers (NetEase, signed in): "" when it has none.
    @ObservationIgnored private var moving: [String: String] = [:]
    func motionCover(_ song: Song) async -> URL? {
        guard account != nil, LyricService.isNetease(song.id) else { return nil }
        if moving[song.id] == nil, let u = await api.dynamicCover(song.id) { moving[song.id] = u }
        return moving[song.id].flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }

    let charts = ChartsData()
    let sleep = SleepTimer()
    /// The Mac island (the iOS lock-screen card and Dynamic Island were removed in 6.53: the system Now Playing covers them).
    var island = UserDefaults.standard.object(forKey: "island") as? Bool ?? true { didSet { UserDefaults.standard.set(island, forKey: "island") } }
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

    /// 6.54 took the built-in Bilibili source out: its session goes, and 补全音源 does not become
    /// 音源智能匹配 (that starts off, as there are no providers yet).
    private static func dropBilibili() {
        guard UserDefaults.standard.object(forKey: "biliFallback") != nil || SecureStore.read("bilibili") != nil else { return }
        SecureStore.delete("bilibili")
        UserDefaults.standard.removeObject(forKey: "biliFallback")
    }

    func tracks(_ id: String) async throws -> [Song] { QqSong.isQq(id) ? try await qq.playlistTracks(id) : try await api.playlistTracks(id) }

    var signedIn: Set<String> { Set((account == nil ? [] : ["netease"]) + (qqAccount == nil ? [] : ["qq"])) }

    func toggleLike(_ song: Song) async {
        if Dj.isVoice(song.id) { return }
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
