import SwiftUI
import UniformTypeIdentifiers

/// A playlist link arriving: a card of glass over whatever page is up (Android ShareCard). iOS can't put
/// GluSpot in the share sheet without an extension (which a free signing strips), so it comes from the
/// clipboard: on opening the app, a link there is noticed without reading it, and the system's paste button
/// on the card brings it in (no question about the clipboard). The card swings in, fills as it is read and,
/// taken, matches itself behind a ring and flies into 歌单.
@MainActor @Observable
final class ShareCardItem: Identifiable {
    let id = UUID()
    var url = ""
    var platform = ""
    /// ask (a link is on the clipboard), read, ready, busy, done, fail.
    var state = "ask"
    var list: ImportedList?
    var session: ImportSession?
    var error = ""
    /// Already imported: taking it brings it up to date.
    var known: ImportRecord?
    var fresh = 0
}

extension ImportCenter {
    /// The clipboard changed since it was last looked at and seems to hold a link: a card asks for it.
    func noticeClipboard() {
        let board = UIPasteboard.general, count = board.changeCount
        guard count != UserDefaults.standard.integer(forKey: "clipboard.seen"), cards.isEmpty else { return }
        UserDefaults.standard.set(count, forKey: "clipboard.seen")
        board.detectPatterns(for: [\.probableWebURL]) { [weak self] r in
            guard (try? r.get())?.contains(\.probableWebURL) == true else { return }
            Task { @MainActor in self?.cards.insert(ShareCardItem(), at: 0) }
        }
    }

    /// Text with links: each becomes a card (or fills the asking one). False: there was no link.
    @discardableResult func receive(_ text: String, into asking: ShareCardItem? = nil) -> Bool {
        let links = PlaylistImport.links(text)
        guard !links.isEmpty else { return false }
        for (i, u) in links.enumerated() where !cards.contains(where: { $0.url == u }) {
            let c = i == 0 && asking != nil ? asking! : ShareCardItem()
            c.url = u
            c.platform = PlaylistImport.platform(u) ?? ""
            c.known = records.first { $0.url == u && alive($0) }
            c.state = "read"
            if c !== asking { cards.insert(c, at: 0) }
            Task {
                let began = Date()
                do {
                    let l = try await PlaylistImport.link(u)
                    try? await Task.sleep(for: .seconds(max(0, 0.7 - Date().timeIntervalSince(began))))
                    withAnimation(.appleBouncy) { c.list = l; c.state = "ready" }
                    Haptics.tick()
                } catch { c.error = error.localizedDescription; c.state = "fail" }
            }
        }
        return true
    }

    /// Keeps the list: it matches and stores itself while the user goes on.
    func take(_ c: ShareCardItem) {
        guard let l = c.list, c.state == "ready" else { return }
        c.state = "busy"
        var named = l
        if let k = c.known { named.name = k.name }
        let s = ImportSession(named, into: c.known?.gsId)
        c.session = s
        Task {
            let before = Set(s.into.flatMap { model.gs.list($0) }?.songs.map(\.key) ?? [])
            await matchQuietly(s)
            do {
                try keepShared(s)
                c.fresh = (model.gs.list(s.storedId)?.songs.map(\.key) ?? []).filter { !before.contains($0) }.count
                withAnimation(.appleBouncy) { c.state = "done" }
            } catch { c.error = error.localizedDescription; c.state = "fail" }
        }
    }

    /// Its songs on the import page instead.
    func inspect(_ c: ShareCardItem) {
        guard let l = c.list else { return }
        cards.removeAll { $0 === c }
        start(ImportSession(l, into: c.known?.gsId))
        model.open(.imports)
    }
}

/// The cards over the app; several lie one behind the other.
struct ShareCards: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let im = model.importer!
        ZStack {
            if !im.cards.isEmpty {
                Color.black.opacity(0.26).ignoresSafeArea().transition(.opacity)
                    .onTapGesture { if let c = im.cards.first, c.state != "busy" { withAnimation(.compose(1, 420)) { im.cards.removeAll { $0 === c } } } }
            }
            ForEach(Array(im.cards.prefix(3).enumerated()).reversed(), id: \.element.id) { i, c in
                OneCard(card: c, depth: i)
            }
        }
        .animation(.easeInOut(duration: 0.26), value: im.cards.isEmpty)
    }
}

private struct OneCard: View {
    @Environment(AppModel.self) private var model
    let card: ShareCardItem
    let depth: Int
    @State private var shown = false
    @State private var drag: CGFloat = 0
    @State private var away = false
    @State private var ring = 0.0

    var body: some View {
        let c = card, im = model.importer!
        var seen: Set<String> = []
        let arts = (c.list?.tracks.map(\.art) ?? []).filter { !$0.isEmpty && seen.insert($0).inserted }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if !c.platform.isEmpty { Marks(platforms: [ImportCenter.code(c.platform)]) }
                Text(c.state == "ask" ? "剪贴板里有链接" : "来自 \(c.platform)").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            ZStack {
                if c.list != nil { MainCover(own: "", songs: arts, size: 176, corner: 30, spread: 0.7).transition(.scale(scale: 0.8).combined(with: .opacity)) }
                else if c.state == "ask" {
                    Image(systemName: "link").font(.system(size: 54, weight: .light)).foregroundStyle(.tint)
                        .frame(width: 176, height: 176).background(.primary.opacity(0.06), in: .rect(cornerRadius: 30, style: .continuous))
                } else { Skeleton(radius: 30).frame(width: 176, height: 176).overlay { if c.state == "read" { CatLoader().frame(width: 84, height: 84) } } }
                // Matching: a ring round the cover; done: it closes into a tick.
                if c.state == "busy" || c.state == "done" {
                    Circle().stroke(.primary.opacity(0.1), lineWidth: 5).frame(width: 206, height: 206)
                    Circle().trim(from: 0, to: c.state == "done" ? 1 : ring).stroke(c.state == "done" ? Color(Rgb(hex: 0x2FB36D)) : .accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: 206, height: 206).animation(.easeOut(duration: 0.26), value: ring)
                }
                if c.state == "done" { DoneRing(size: 84, color: .white).shadow(radius: 6) }
            }
            .frame(width: 212, height: 212)
            .padding(.top, 12)
            Text(c.list?.name ?? (c.state == "fail" ? "没有读到这个歌单" : c.state == "ask" ? "把它导入成歌单？" : "正在读取…"))
                .font(.system(size: 20, weight: .bold)).lineLimit(2).multilineTextAlignment(.center).padding(.top, 10)
            Text(sub(c)).font(.system(size: 13)).foregroundStyle(c.state == "fail" ? .red : .secondary).multilineTextAlignment(.center).padding(.top, 4)
                .contentTransition(.numericText())
            HStack(spacing: 10) {
                switch c.state {
                case "ask":
                    button("不用了", primary: false) { close() }
                    // The system's own paste button: reading the clipboard asks nothing.
                    PasteButton(payloadType: String.self) { got in
                        Task { @MainActor in
                            Haptics.confirm()
                            if !im.receive(got.first ?? "", into: c) { c.error = "剪贴板里不是歌单链接"; c.state = "fail" }
                        }
                    }
                    .labelStyle(.titleAndIcon).buttonBorderShape(.capsule).frame(maxWidth: .infinity)
                case "ready":
                    button("看看歌曲", primary: false) { Haptics.tick(); im.inspect(c) }
                    button(c.known != nil ? "更新" : "收下", primary: true) { Haptics.confirm(); im.take(c) }
                case "fail": button("关闭", primary: false) { close() }
                default: EmptyView()
                }
            }
            .padding(.top, 18)
            .animation(.appleSmooth, value: c.state)
        }
        .padding(20)
        .frame(maxWidth: 360)
        .glassEffect(.regular, in: .rect(cornerRadius: 40, style: .continuous))
        .padding(.horizontal, 34)
        .rotation3DEffect(.degrees(shown ? 0 : -38), axis: (1, 0, 0), perspective: 0.6)
        .rotationEffect(.degrees(away ? -8 : shown ? 0 : 7))
        .scaleEffect((shown ? 1 : 0.78) * (1 - 0.07 * Double(depth)) * (away ? 0.1 : 1))
        .offset(x: away ? -70 : 0, y: (shown ? 0 : 420) + drag - 26 * CGFloat(depth) + (away ? 330 : 0))
        .opacity(shown && !away ? 1 : away ? 0 : 0)
        .gesture(DragGesture().onChanged { drag = max(-30, $0.translation.height) }.onEnded { v in
            if v.translation.height > 140, c.state != "busy" { close() } else { withAnimation(.compose(0.7, 320)) { drag = 0 } }
        })
        .onAppear { Haptics.lift(); withAnimation(.compose(0.68, 190)) { shown = true } }
        .onChange(of: c.session?.done ?? 0) { _, n in ring = Double(n) / Double(max(1, c.session?.rows.count ?? 1)) }
        .onChange(of: c.state) { _, s in
            guard s == "done" else { return }
            Haptics.land()
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                // Into 歌单 on the bar.
                withAnimation(.easeInOut(duration: 0.62)) { away = true }
                try? await Task.sleep(for: .seconds(0.62))
                Haptics.drop()
                im.cards.removeAll { $0 === c }
            }
        }
    }

    private func sub(_ c: ShareCardItem) -> String {
        switch c.state {
        case "ask": "点「粘贴」读取，或点「不用了」"
        case "ready": "\(c.list?.tracks.count ?? 0) 首" + (c.known != nil ? " · 已经在你的歌单里" : "")
        case "busy": "正在匹配 \(c.session?.done ?? 0) / \(c.session?.rows.count ?? 0)"
        case "done": c.known != nil && c.fresh == 0 ? "没有变动，已是最新" : c.known != nil ? "新增 \(c.fresh) 首" : "已收进歌单"
        case "fail": c.error
        default: ""
        }
    }

    private func close() {
        Haptics.tick()
        withAnimation(.compose(1, 420)) { shown = false }
        let c = card
        Task { try? await Task.sleep(for: .milliseconds(300)); model.importer.cards.removeAll { $0 === c } }
    }

    private func button(_ t: String, primary: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(t).font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 14)
                .foregroundStyle(primary ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(primary ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.07)), in: .capsule)
        }
        .buttonStyle(CardPress())
    }
}
