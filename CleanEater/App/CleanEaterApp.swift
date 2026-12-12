import SwiftUI

@main
struct CleanEaterApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 900, minHeight: 520)
        }

        Settings {
            SettingsView()
        }
    }
}
