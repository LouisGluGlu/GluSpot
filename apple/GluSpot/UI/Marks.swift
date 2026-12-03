import SwiftUI

/// The platforms' own colours.
enum Brand {
    static let netease = Color(red: 0.925, green: 0.255, blue: 0.255)
    static let qq = Color(red: 0.19, green: 0.76, blue: 0.49)
    static let gluspot = Color(red: 1, green: 0.584, blue: 0)
}

/// The platforms a list comes from, as small lettered badges.
struct Marks: View {
    let platforms: [String]
    private static let look: [String: (String, Color)] = ["netease": ("网", Brand.netease), "qq": ("Q", Color(red: 0.19, green: 0.76, blue: 0.49)),
                                                          "apple": ("A", Color(red: 0.98, green: 0.18, blue: 0.28)), "kugou": ("酷", Color(red: 0.17, green: 0.64, blue: 0.98)),
                                                          "soda": ("汽", Color(Rgb(hex: 0x2A2A2E))), "kuwo": ("我", Color(Rgb(hex: 0xFF8A00))), "spotify": ("S", Color(Rgb(hex: 0x1DB954))),
                                                          "file": ("文", Color(Rgb(hex: 0x8E8E93)))]
    var body: some View {
        HStack(spacing: -6) {
            ForEach(Array(platforms.prefix(4).enumerated()), id: \.element) { i, p in
                let l = Self.look[p] ?? ("G", Brand.gluspot)
                Text(l.0).font(.system(size: 10, weight: .black)).foregroundStyle(.white).frame(width: 18, height: 18)
                    .background(l.1, in: .rect(cornerRadius: 5.5)).shadow(radius: 1).zIndex(Double(-i))
            }
        }
    }
}

/// A quick spring down to 96 %.
struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.96 : 1).animation(.appleBouncy, value: configuration.isPressed)
    }
}

/// The covers of a card, one behind another and a little higher.
struct StackedCovers: View {
    let arts: [String]
    var body: some View {
        GeometryReader { g in
            ForEach(Array(arts.prefix(3).enumerated()).reversed(), id: \.offset) { i, art in
                let d = Double(i)
                Cover(url: art, radius: 14).frame(width: g.size.width, height: g.size.width)
                    .scaleEffect(0.86 - d * 0.07).offset(y: g.size.width * (0.07 - d * 0.075)).opacity(1 - d * 0.22)
                    .shadow(color: .black.opacity(0.25), radius: 6 - d)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
