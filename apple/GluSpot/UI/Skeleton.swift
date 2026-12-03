import SwiftUI

/// A resting shape where something is still loading.
struct Skeleton: View {
    var radius: CGFloat = 8
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { t in
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.primary.opacity(0.07 + 0.04 * sin(t.date.timeIntervalSinceReferenceDate * 3.6)))
        }
    }
}

struct SkeletonRows: View {
    let count: Int
    /// The cat turns over the placeholders (Android SkeletonRows).
    var cat = true
    var body: some View {
        VStack(spacing: 16) {
            ForEach(0..<count, id: \.self) { i in
                HStack(spacing: 12) {
                    Skeleton(radius: 8).frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 8) {
                        Skeleton(radius: 6).frame(width: CGFloat(130 + i * 37 % 90), height: 13)
                        Skeleton(radius: 5).frame(width: CGFloat(70 + i * 23 % 60), height: 10)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 20)
        .overlay(alignment: .top) {
            if cat { CatLoader().frame(width: count < 4 ? 40 : 84, height: count < 4 ? 40 : 84).padding(.top, count < 4 ? 24 : 150) }
        }
    }
}
