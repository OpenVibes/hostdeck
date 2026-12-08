import SwiftUI
#if canImport(HostdeckKit)
import HostdeckKit
#endif

@main
struct HostdeckApp: App {
    @StateObject private var model = DeckModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint(HDTheme.lime)
        }
    }
}
