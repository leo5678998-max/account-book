import SwiftUI

@main
struct HeroAccountBookApp: App {
    @StateObject private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(store.palette.accent)
                .task {
                    await store.refreshAll(silent: true)
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        Task {
                            await store.refreshAll(silent: true)
                        }
                    } else {
                        store.isAssetsRevealed = false
                    }
                }
        }
    }
}
