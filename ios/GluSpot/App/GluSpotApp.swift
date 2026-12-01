import SwiftUI

@main
struct GluSpotApp: App {
    @State private var model: AppModel

    init() {
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 256 << 20)
        _model = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(model.player)
                .preferredColorScheme(model.theme.scheme)
                .tint(Color(red: 1, green: 0.36, blue: 0.48))
                .task { await model.restore() }
        }
    }
}
