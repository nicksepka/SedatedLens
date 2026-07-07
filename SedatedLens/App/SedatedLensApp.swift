import SwiftUI

@main
struct SedatedLensApp: App {
    init() {
        // Bring the watch link up early so a remote shutter press works even
        // before the camera screen has finished appearing.
        PhoneSessionManager.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(SLDesign.amber)
        }
    }
}
