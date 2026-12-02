import SwiftUI

/// 应用图标: the cat and wordmark over a colour of your choice (Android AppIcons + IconPalette): 12 presets and
/// a slider over 24 hues in 深 / 鲜 / 浅. iOS switches only among icons the app ships, so each is an
/// alternate icon in the asset catalog; light colours carry the dark wordmark.
enum AppIcons {
    struct Choice: Identifiable, Equatable { var key: String, label: String, colour: Int, darkMark: Bool
        var id: String { key }
        var rgb: Rgb { Rgb(hex: colour) }
    }
    static let all: [Choice] = [
        Choice(key: "default", label: "夜黑", colour: 0x000000, darkMark: false),
        Choice(key: "graphite", label: "石墨", colour: 0x2C2C2E, darkMark: false),
        Choice(key: "sea", label: "海蓝", colour: 0x1E4FD8, darkMark: false),
        Choice(key: "sky", label: "天青", colour: 0x2A9DF4, darkMark: false),
        Choice(key: "forest", label: "森绿", colour: 0x1F5E46, darkMark: false),
        Choice(key: "mint", label: "薄荷", colour: 0x8FDCC6, darkMark: true),
        Choice(key: "wine", label: "酒红", colour: 0x8E1F3A, darkMark: false),
        Choice(key: "violet", label: "暮紫", colour: 0x4B2A8F, darkMark: false),
        Choice(key: "lavender", label: "薰衣草", colour: 0xCDBEF2, darkMark: true),
        Choice(key: "sakura", label: "樱粉", colour: 0xF8C8D4, darkMark: true),
        Choice(key: "cream", label: "奶油", colour: 0xFFF1D6, darkMark: true),
        Choice(key: "white", label: "纯白", colour: 0xFFFFFF, darkMark: true),
        Choice(key: "h0d", label: "h0d", colour: 0x801C1C, darkMark: false),
        Choice(key: "h0v", label: "h0v", colour: 0xDB3D3D, darkMark: false),
        Choice(key: "h0l", label: "h0l", colour: 0xFAB4B4, darkMark: true),
        Choice(key: "h1d", label: "h1d", colour: 0x80351C, darkMark: false),
        Choice(key: "h1v", label: "h1v", colour: 0xDB653D, darkMark: false),
        Choice(key: "h1l", label: "h1l", colour: 0xFAC5B4, darkMark: true),
        Choice(key: "h2d", label: "h2d", colour: 0x804E1C, darkMark: false),
        Choice(key: "h2v", label: "h2v", colour: 0xDB8C3D, darkMark: false),
        Choice(key: "h2l", label: "h2l", colour: 0xFAD7B4, darkMark: true),
        Choice(key: "h3d", label: "h3d", colour: 0x80671C, darkMark: false),
        Choice(key: "h3v", label: "h3v", colour: 0xDBB43D, darkMark: true),
        Choice(key: "h3l", label: "h3l", colour: 0xFAE8B4, darkMark: true),
        Choice(key: "h4d", label: "h4d", colour: 0x80801C, darkMark: false),
        Choice(key: "h4v", label: "h4v", colour: 0xDBDB3D, darkMark: true),
        Choice(key: "h4l", label: "h4l", colour: 0xFAFAB4, darkMark: true),
        Choice(key: "h5d", label: "h5d", colour: 0x67801C, darkMark: false),
        Choice(key: "h5v", label: "h5v", colour: 0xB4DB3D, darkMark: true),
        Choice(key: "h5l", label: "h5l", colour: 0xE8FAB4, darkMark: true),
        Choice(key: "h6d", label: "h6d", colour: 0x4E801C, darkMark: false),
        Choice(key: "h6v", label: "h6v", colour: 0x8CDB3D, darkMark: true),
        Choice(key: "h6l", label: "h6l", colour: 0xD7FAB4, darkMark: true),
        Choice(key: "h7d", label: "h7d", colour: 0x35801C, darkMark: false),
        Choice(key: "h7v", label: "h7v", colour: 0x65DB3D, darkMark: true),
        Choice(key: "h7l", label: "h7l", colour: 0xC5FAB4, darkMark: true),
        Choice(key: "h8d", label: "h8d", colour: 0x1C801C, darkMark: false),
        Choice(key: "h8v", label: "h8v", colour: 0x3DDB3D, darkMark: true),
        Choice(key: "h8l", label: "h8l", colour: 0xB4FAB4, darkMark: true),
        Choice(key: "h9d", label: "h9d", colour: 0x1C8035, darkMark: false),
        Choice(key: "h9v", label: "h9v", colour: 0x3DDB65, darkMark: true),
        Choice(key: "h9l", label: "h9l", colour: 0xB4FAC5, darkMark: true),
        Choice(key: "h10d", label: "h10d", colour: 0x1C804E, darkMark: false),
        Choice(key: "h10v", label: "h10v", colour: 0x3DDB8C, darkMark: true),
        Choice(key: "h10l", label: "h10l", colour: 0xB4FAD7, darkMark: true),
        Choice(key: "h11d", label: "h11d", colour: 0x1C8067, darkMark: false),
        Choice(key: "h11v", label: "h11v", colour: 0x3DDBB4, darkMark: true),
        Choice(key: "h11l", label: "h11l", colour: 0xB4FAE8, darkMark: true),
        Choice(key: "h12d", label: "h12d", colour: 0x1C8080, darkMark: false),
        Choice(key: "h12v", label: "h12v", colour: 0x3DDBDB, darkMark: true),
        Choice(key: "h12l", label: "h12l", colour: 0xB4FAFA, darkMark: true),
        Choice(key: "h13d", label: "h13d", colour: 0x1C6780, darkMark: false),
        Choice(key: "h13v", label: "h13v", colour: 0x3DB4DB, darkMark: false),
        Choice(key: "h13l", label: "h13l", colour: 0xB4E8FA, darkMark: true),
        Choice(key: "h14d", label: "h14d", colour: 0x1C4E80, darkMark: false),
        Choice(key: "h14v", label: "h14v", colour: 0x3D8CDB, darkMark: false),
        Choice(key: "h14l", label: "h14l", colour: 0xB4D7FA, darkMark: true),
        Choice(key: "h15d", label: "h15d", colour: 0x1C3580, darkMark: false),
        Choice(key: "h15v", label: "h15v", colour: 0x3D65DB, darkMark: false),
        Choice(key: "h15l", label: "h15l", colour: 0xB4C5FA, darkMark: true),
        Choice(key: "h16d", label: "h16d", colour: 0x1C1C80, darkMark: false),
        Choice(key: "h16v", label: "h16v", colour: 0x3D3DDB, darkMark: false),
        Choice(key: "h16l", label: "h16l", colour: 0xB4B4FA, darkMark: true),
        Choice(key: "h17d", label: "h17d", colour: 0x351C80, darkMark: false),
        Choice(key: "h17v", label: "h17v", colour: 0x653DDB, darkMark: false),
        Choice(key: "h17l", label: "h17l", colour: 0xC5B4FA, darkMark: true),
        Choice(key: "h18d", label: "h18d", colour: 0x4E1C80, darkMark: false),
        Choice(key: "h18v", label: "h18v", colour: 0x8C3DDB, darkMark: false),
        Choice(key: "h18l", label: "h18l", colour: 0xD7B4FA, darkMark: true),
        Choice(key: "h19d", label: "h19d", colour: 0x671C80, darkMark: false),
        Choice(key: "h19v", label: "h19v", colour: 0xB43DDB, darkMark: false),
        Choice(key: "h19l", label: "h19l", colour: 0xE8B4FA, darkMark: true),
        Choice(key: "h20d", label: "h20d", colour: 0x801C80, darkMark: false),
        Choice(key: "h20v", label: "h20v", colour: 0xDB3DDB, darkMark: false),
        Choice(key: "h20l", label: "h20l", colour: 0xFAB4FA, darkMark: true),
        Choice(key: "h21d", label: "h21d", colour: 0x801C67, darkMark: false),
        Choice(key: "h21v", label: "h21v", colour: 0xDB3DB4, darkMark: false),
        Choice(key: "h21l", label: "h21l", colour: 0xFAB4E8, darkMark: true),
        Choice(key: "h22d", label: "h22d", colour: 0x801C4E, darkMark: false),
        Choice(key: "h22v", label: "h22v", colour: 0xDB3D8C, darkMark: false),
        Choice(key: "h22l", label: "h22l", colour: 0xFAB4D7, darkMark: true),
        Choice(key: "h23d", label: "h23d", colour: 0x801C35, darkMark: false),
        Choice(key: "h23v", label: "h23v", colour: 0xDB3D65, darkMark: false),
        Choice(key: "h23l", label: "h23l", colour: 0xFAB4C5, darkMark: true),
    ]
    static let named = Array(all.prefix(12))
    static let tones = [("d", "深"), ("v", "鲜"), ("l", "浅")]
    static func at(_ hue: Int, _ tone: String) -> Choice { all.first { $0.key == "h\(hue)\(tone)" } ?? all[0] }

    @MainActor static var current: String { UIApplication.shared.alternateIconName.map { String($0.dropFirst(8)) } ?? "default" }

    /// Switches the home-screen icon; iOS then says so itself.
    @MainActor static func apply(_ c: Choice) async -> Bool {
        guard UIApplication.shared.supportsAlternateIcons else { return false }
        do { try await UIApplication.shared.setAlternateIconName(c.key == "default" ? nil : "AppIcon-" + c.key); return true } catch { return false }
    }
}

/// An icon as the home screen shows it: the colour, then the cat and wordmark.
struct IconTile: View {
    let choice: AppIcons.Choice
    let size: CGFloat
    var on = false
    var body: some View {
        Color(choice.rgb)
            .overlay { Image(choice.darkMark ? "IconArtDark" : "IconArt").resizable().scaledToFit() }
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.225, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: size * 0.225 + 4, style: .continuous).stroke(on ? Color.accentColor : .clear, lineWidth: 3).padding(-4) }
            .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
            .scaleEffect(on ? 1 : 0.92)
            .animation(.appleBouncy, value: on)
            .animation(.appleSmooth, value: choice.colour)
    }
}

/// 应用图标颜色: drag along the hues, pick a shade or a preset, see it, then use it.
struct AppIconPage: View {
    @State private var current = "default"
    @State private var hue = 0
    @State private var tone = "v"
    @State private var picked: AppIcons.Choice?
    @State private var busy = false

    var body: some View {
        let strip = (0..<24).map { AppIcons.at($0, tone) }
        let choice = picked ?? AppIcons.at(hue, tone)
        let using = choice.key == current
        Form {
            Section {
                HStack { Spacer(); IconTile(choice: choice, size: 120, on: false); Spacer() }.padding(.vertical, 8)
                Button { use(choice) } label: {
                    Text(using ? "正在使用" : busy ? "正在更换…" : "使用「\(choice.label.hasPrefix("h") ? "这个颜色" : choice.label)」").frame(maxWidth: .infinity)
                }
                .disabled(using || busy)
            }
            Section("任意颜色") {
                GeometryReader { g in
                    let w = g.size.width
                    ZStack(alignment: .leading) {
                        LinearGradient(colors: strip.map { Color($0.rgb) }, startPoint: .leading, endPoint: .trailing).clipShape(.capsule)
                        Circle().fill(.white).frame(width: 26, height: 26).overlay { Circle().fill(Color(strip[hue].rgb)).padding(4) }.shadow(radius: 3)
                            .offset(x: (Double(hue) + 0.5) / 24 * w - 13)
                            .opacity(picked == nil ? 1 : 0.4)
                            .animation(.appleSnappy, value: hue)
                    }
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        let h = min(23, max(0, Int(v.location.x / w * 24)))
                        if h != hue || picked != nil { hue = h; picked = nil; Haptics.tick() }
                    })
                }
                .frame(height: 30)
                Picker("深浅", selection: Binding(get: { tone }, set: { tone = $0; picked = nil; Haptics.tick() })) { ForEach(AppIcons.tones, id: \.0) { Text($0.1).tag($0.0) } }
                    .pickerStyle(.segmented)
            }
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 14) {
                    ForEach(AppIcons.named) { c in
                        Button { Haptics.tick(); picked = c } label: {
                            VStack(spacing: 6) {
                                IconTile(choice: c, size: 58, on: (picked ?? AppIcons.at(hue, tone)).key == c.key)
                                Text(c.label).font(.system(size: 11)).foregroundStyle(c.key == current ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            } header: { Text("预设") } footer: { Text("更换后 iOS 会弹出一条提示，这是系统行为。") }
        }
        .navigationTitle("应用图标")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            current = AppIcons.current
            if let c = AppIcons.all.first(where: { $0.key == current }) {
                if c.key.hasPrefix("h"), let h = Int(c.key.dropFirst().dropLast()) { hue = h; tone = String(c.key.last!) } else { picked = c }
            }
        }
    }

    private func use(_ c: AppIcons.Choice) {
        busy = true
        Haptics.confirm()
        Task { if await AppIcons.apply(c) { current = c.key; Haptics.land() }; busy = false }
    }
}
