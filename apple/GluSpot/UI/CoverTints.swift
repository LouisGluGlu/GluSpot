import SwiftUI

/// Covers' main colours, found once each.
@MainActor @Observable
final class CoverTints {
    static let shared = CoverTints()
    private(set) var found: [String: Rgb] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func want(_ url: String) {
        guard !url.isEmpty, asked.insert(url).inserted, let u = Art.sized(url, 120) else { return }
        Task {
            guard let (d, _) = try? await URLSession.shared.data(from: u) else { asked.remove(url); return }
            let c = await Task.detached { UIImage(data: d).flatMap { Tint.album(CoverPalette.pool($0, 12)) } }.value
            if let c { withAnimation(.easeInOut(duration: 1.2)) { found[url] = c } }
        }
    }
}
