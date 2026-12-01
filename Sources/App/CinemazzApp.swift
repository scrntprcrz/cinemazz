import SwiftUI

@main
struct CinemazzApp: App {
    @StateObject private var settings = SettingsStore()
    @StateObject private var taste = TasteStore()

    init() {
        TorrentSession.removeAbandonedDownloads()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(taste)
                .preferredColorScheme(.dark)
        }
    }
}
