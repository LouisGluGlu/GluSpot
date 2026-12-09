import SwiftUI
import WebKit

/// 网页登录: NetEase's own sign-in page in a private web view. The person signs in there however they like
/// (phone and code, password, email); GluSpot never sees what they type. Once the page holds a session, its
/// MUSIC_U and __csrf cookies are handed over, and everything else the page stored goes with the view.
struct NeteaseWebLogin {
    #if os(iOS)
    static let page = URL(string: "https://y.music.163.com/m/login")!
    #else
    static let page = URL(string: "https://music.163.com/#/login")!
    #endif

    let signedIn: ([String: String]) -> Void

    @MainActor final class Watcher: NSObject, WKHTTPCookieStoreObserver {
        let signedIn: ([String: String]) -> Void
        private var handed = false

        init(_ signedIn: @escaping ([String: String]) -> Void) { self.signedIn = signedIn }

        nonisolated func cookiesDidChange(in store: WKHTTPCookieStore) {
            Task { @MainActor in await self.check(store) }
        }

        func check(_ store: WKHTTPCookieStore) async {
            let all = await store.allCookies().filter { $0.domain.hasSuffix("163.com") }
            let jar = Dictionary(all.map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
            // Visitors get MUSIC_A; MUSIC_U appears only once the page has signed someone in.
            guard !handed, let u = jar["MUSIC_U"], !u.isEmpty else { return }
            handed = true
            var session = ["MUSIC_U": u]
            if let c = jar["__csrf"] { session["__csrf"] = c }
            signedIn(session)
        }
    }

    @MainActor func makeCoordinator() -> Watcher { Watcher(signedIn) }

    @MainActor func make(_ watcher: Watcher) -> WKWebView {
        let c = WKWebViewConfiguration()
        // Nothing of the page outlives the sign-in: no shared cookies, no cache on disk.
        c.websiteDataStore = .nonPersistent()
        c.websiteDataStore.httpCookieStore.add(watcher)
        let v = WKWebView(frame: .zero, configuration: c)
        v.load(URLRequest(url: Self.page))
        return v
    }
}

#if os(iOS)
extension NeteaseWebLogin: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
#else
extension NeteaseWebLogin: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateNSView(_ v: WKWebView, context: Context) {}
}
#endif
