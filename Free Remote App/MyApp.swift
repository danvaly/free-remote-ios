import SwiftUI

@main struct MyApp: App {
    init() {
        // Create the model right away so the Apple Watch can reach it even if no screen is shown.
        _ = RemoteViewModel.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
