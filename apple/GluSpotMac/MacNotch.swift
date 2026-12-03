import AppKit
import IOKit
import SwiftUI

/// 刘海: whether the island lays itself out around a notch. Read from the Mac at each launch, then the
/// user's own choice (kept) wins.
///
/// - A notch is found the way Apple documents it (and notch apps such as boring.notch, NotchFree and
///   DynamicNotchKit do): a screen whose `safeAreaInsets.top` is non-zero, the notch being the gap between
///   `auxiliaryTopLeftArea` and `auxiliaryTopRightArea` (macOS 12+).
/// - With the lid closed no screen shows one; the last reading made with the built-in screen stands.
/// - The model's name is only shown: `IODeviceTree:/product` `product-name` ("MacBook Pro (14-inch, 2023)")
///   on Apple silicon, else `hw.model` ("Mac15,3").
@MainActor @Observable
final class MacNotch {
    static let shared = MacNotch()
    private static let userKey = "mac.island.notch.user", foundKey = "mac.island.notch.detected"

    let model: String
    /// What the Mac itself says.
    private(set) var detected: Bool
    /// The user's choice, if they made one.
    private(set) var chosen: Bool?
    var on: Bool { chosen ?? detected }

    private init() {
        let d = UserDefaults.standard
        // 模拟刘海 turned on before becomes the user's choice.
        if d.object(forKey: Self.userKey) == nil, d.bool(forKey: "mac.island.fakeNotch") { d.set(true, forKey: Self.userKey) }
        model = Self.modelName()
        let screens = NSScreen.screens
        if screens.contains(where: { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil }) {
            detected = true
        } else if screens.contains(where: { CGDisplayIsBuiltin(MacIsland.displayID($0).cgID) != 0 }) {
            detected = false
        } else {
            detected = d.bool(forKey: Self.foundKey)
        }
        d.set(detected, forKey: Self.foundKey)
        chosen = d.object(forKey: Self.userKey) as? Bool
    }

    func choose(_ v: Bool) {
        chosen = v == detected ? nil : v
        if let c = chosen { UserDefaults.standard.set(c, forKey: Self.userKey) } else { UserDefaults.standard.removeObject(forKey: Self.userKey) }
        MacIsland.shared.screenChanged()
    }

    func reset() { choose(detected) }

    var summary: String {
        "识别到 \(model) · \(detected ? "有刘海" : "没有刘海")" + (chosen == nil ? "" : "（已手动\(on ? "打开" : "关闭")）")
    }

    private static func modelName() -> String {
        let e = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        if e != 0 {
            defer { IOObjectRelease(e) }
            if let d = IORegistryEntryCreateCFProperty(e, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data {
                let s = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self)
                if !s.isEmpty { return s }
            }
        }
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var b = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &b, &size, nil, 0)
        return String(cString: b)
    }
}

private extension Int { var cgID: CGDirectDisplayID { CGDirectDisplayID(truncatingIfNeeded: self) } }

/// The 刘海 switch and, with a notch, where the lyric block sits; shared by settings and the menu-bar menu.
struct MacNotchControls: View {
    var notes = true
    @AppStorage("mac.island.lyricSide") private var lyricSide = MacLyricSide.hidden
    private var notch: MacNotch { .shared }

    var body: some View {
        Toggle(isOn: Binding(get: { notch.on }, set: { notch.choose($0) })) {
            if notes {
                VStack(alignment: .leading, spacing: 2) {
                    Text("刘海")
                    Text(notch.summary).font(.caption).foregroundStyle(.secondary)
                }
            } else { Text("刘海") }
        }
        if notes, notch.chosen != nil { Button("恢复识别结果") { notch.reset() } }
        // The lyric block only exists around a notch.
        if notch.on {
            Picker(selection: Binding(get: { lyricSide }, set: { lyricSide = $0; MacIsland.shared.screenChanged() })) {
                ForEach(MacLyricSide.allCases) { Text($0.label).tag($0) }
            } label: {
                if notes {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("刘海歌词块")
                        Text("歌词块在岛左、岛下或岛右").font(.caption).foregroundStyle(.secondary)
                    }
                } else { Text("刘海歌词块") }
            }
        }
    }
}
