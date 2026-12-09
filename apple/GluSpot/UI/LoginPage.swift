import CoreImage.CIFilterBuiltins
import SwiftUI

/// QR sign-in. On one phone: save the code, then scan it from the album in the NetEase app, or sign in on
/// NetEase's own web page (网页登录).
struct LoginPage: View {
    let platform: Platform
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var qr: UIImage?
    @State private var text = "正在获取二维码…"
    @State private var expired = false
    @State private var round = 0
    @State private var web = false
    @State private var webFailed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let qr {
                    Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(width: 200, height: 200)
                        .padding(14).background(.white, in: .rect(cornerRadius: 20)).opacity(expired ? 0.3 : 1)
                } else if !expired {
                    Skeleton(radius: 20).frame(width: 228, height: 228).overlay { CatLoader().frame(width: 96, height: 96) }
                }
                Text(text).multilineTextAlignment(.center)
                if expired {
                    Button("刷新二维码") { round += 1 }.buttonStyle(.glassProminent)
                } else if let qr {
                    ShareLink(item: Image(uiImage: qr), preview: SharePreview("GluSpot 登录二维码")) { Text("存储二维码") }
                        .buttonStyle(.glass)
                    Text("只有这一台手机时：存储二维码，再在\(platform.label)的扫一扫里从相册选它。")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                if platform == .netease {
                    Divider().padding(.vertical, 4)
                    Button("网页登录") { webFailed = false; web = true }.buttonStyle(.glass)
                    Text(webFailed ? "网页登录没有成功，请再试一次，或者扫码。" : "在网易云的官方网页上用手机号、验证码或密码登录；GluSpot 只取登录后的会话，看不到你输入的内容。")
                        .font(.footnote).foregroundStyle(webFailed ? .red : .secondary).multilineTextAlignment(.center)
                }
            }
            .padding(24)
            .navigationDestination(isPresented: $web) {
                NeteaseWebLogin { session in
                    Task {
                        if await model.webSignedIn(session) { text = "登录成功" } else { web = false; webFailed = true }
                    }
                }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("网页登录")
                .navigationBarTitleDisplayMode(.inline)
            }
            .navigationTitle("登录\(platform.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .task(id: round) { await run() }
    }

    private func run() async {
        qr = nil
        expired = false
        text = "正在获取二维码…"
        switch platform {
        case .netease: await netease()
        case .qq:
            await model.qq.login { event in
                await MainActor.run {
                    switch event {
                    case .code(let png): qr = UIImage(data: png); text = "用 QQ 音乐 App 扫码登录"
                    case .scanned: text = "已扫码，请在手机上确认"
                    case .done(let a): text = "登录成功"; model.qqSignedIn(a)
                    case .failed(let why): text = why; expired = true
                    }
                }
            }
        case .bili: await bili()
        }
    }

    private func bili() async {
        do {
            let code = try await model.bili.qrStart()
            qr = Self.code(code.url)
            text = "用哔哩哔哩 App 扫码登录"
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(2))
                guard let state = try? await model.bili.qrPoll(code.key) else { continue }
                switch state {
                case .waiting: break
                case .scanned: text = "已扫码，请在手机上确认"
                case .expired: text = "二维码已过期"; expired = true; return
                case .confirmed:
                    text = "登录成功"
                    let model = model
                    Task { model.biliAccount = await model.bili.account(); model.login = nil }
                    return
                }
            }
        } catch {
            if Task.isCancelled { return }
            text = error.localizedDescription
            expired = true
        }
    }

    private func netease() async {
        let key: String
        do { key = try await model.api.qrKey() } catch {
            if Task.isCancelled { return }
            text = error.localizedDescription
            expired = true
            return
        }
        qr = Self.code(model.api.qrUrl(key))
        text = "用网易云音乐 App 扫码登录"
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2))
            guard let state = try? await model.api.qrCheck(key) else { continue }
            switch state {
            case .waiting: break
            case .scanned: text = "已扫码，请在手机上确认"
            case .expired: text = "二维码已过期"; expired = true; return
            case .confirmed:
                text = "登录成功"
                await model.loggedIn()
                return
            }
        }
    }

    private static func code(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
