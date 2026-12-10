import CoreText
import QuickLook
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The lyrics' typeface: MiSans when the build carries it (packaging/fonts/fetch_misans.py puts the variable
/// font in GluSpot/Fonts; a plain clone has none), else the system font. 字重's four steps are the variable
/// font's named instances Regular, Medium, Bold and Heavy.
enum LyricFont {
    /// Registered once, for this process only; false when the font is not in the bundle.
    static let bundled: Bool = {
        guard let url = Bundle.main.url(forResource: "MiSansVF", withExtension: "ttf") else { return false }
        var error: Unmanaged<CFError>?
        if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) { return true }
        // Already registered (a second scene, a test host): still usable.
        return UIFont(name: "MiSansVF_Bold", size: 12) != nil
    }()

    /// The agreement that goes with the font, for 关于.
    static var agreement: URL? { Bundle.main.url(forResource: "MiSans-License-Agreement", withExtension: "pdf") }

    private static func name(_ weight: UIFont.Weight) -> String {
        weight >= .heavy ? "MiSansVF_Heavy" : weight >= .bold ? "MiSansVF_Bold" : weight >= .semibold ? "MiSansVF_Semibold"
            : weight >= .medium ? "MiSansVF_Medium" : "MiSansVF"
    }

    static func ui(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
        if bundled, let f = UIFont(name: name(weight), size: size) { return f }
        return UIFont.systemFont(ofSize: size, weight: weight)
    }

    static func font(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        guard bundled else { return .system(size: size, weight: weight) }
        let w: UIFont.Weight = weight == .black || weight == .heavy ? .black : weight == .bold ? .bold : weight == .semibold ? .semibold
            : weight == .medium ? .medium : .regular
        return .custom(name(w), fixedSize: size)
    }
}

/// 关于: the version, and the notice MiSans's agreement asks for (only when the build carries the font).
struct AboutRows: View {
    @State private var reading: URL?

    var body: some View {
        LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        if LyricFont.bundled {
            VStack(alignment: .leading, spacing: 2) {
                Text("字体")
                Text("歌词和翻译使用小米 MiSans 字体，依照《MiSans 字体知识产权许可协议》使用。").font(.caption).foregroundStyle(.secondary)
            }
            if let u = LyricFont.agreement {
                Button("MiSans 字体知识产权许可协议") { reading = u }.quickLookPreview($reading)
            }
        }
        if let u = Bundle.main.url(forResource: "QuickJS-ng-LICENSE", withExtension: "txt") {
            VStack(alignment: .leading, spacing: 2) {
                Text("开源组件")
                Text("自定义音源的脚本引擎是 QuickJS-ng（MIT 许可）。").font(.caption).foregroundStyle(.secondary)
            }
            Button("QuickJS-ng 许可证") { reading = u }.quickLookPreview($reading)
        }
    }
}
