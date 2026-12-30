import SwiftUI

@main
struct LinderoApp: App {
    @StateObject private var store = BrowserStore()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
        }
        .onChange(of: phase) {
            if phase == .active { store.followSystemAppearance() } else { store.saveEverything() }
        }
    }
}
