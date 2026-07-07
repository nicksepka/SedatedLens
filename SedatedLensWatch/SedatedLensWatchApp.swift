import SwiftUI

@main
struct SedatedLensWatchApp: App {
    init() {
        // Activate early so viewfinder frames can arrive before first interaction.
        WatchSessionManager.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            RemoteShutterView()
        }
    }
}
