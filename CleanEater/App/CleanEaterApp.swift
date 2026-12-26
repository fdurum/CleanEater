import SwiftUI

@main
struct CleanEaterApp: App {
    /// King County's data, and the pins: one of each for the whole app, shared by every window.
    @State private var store = RestaurantStore(
        lookbackYears: UserDefaults.standard.object(forKey: SettingsKey.lookbackYears) as? Int ?? SettingsDefault.lookbackYears
    )
    @State private var pins = PinnedStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 900, minHeight: 520)
                .environment(store)
                .environment(pins)
        }

        Window("Saved Google Places", id: GoogleCacheView.windowID) {
            GoogleCacheView()
                .frame(minWidth: 700, minHeight: 360)
                .environment(store)
                .environment(pins)
        }

        Settings {
            SettingsView()
        }
    }
}
