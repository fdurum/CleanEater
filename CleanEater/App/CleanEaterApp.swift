import SwiftUI

@main
struct CleanEaterApp: App {
    /// One set of pins for the whole app, shared by every window.
    @State private var pins = PinnedStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 900, minHeight: 520)
                .environment(pins)
        }

        Settings {
            SettingsView()
        }
    }
}
