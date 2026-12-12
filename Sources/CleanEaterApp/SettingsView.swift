import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.lookbackYears) private var lookbackYears = SettingsDefault.lookbackYears
    @AppStorage(SettingsKey.showAllResults) private var showAllResults = SettingsDefault.showAllResults
    @State private var googlePlacesKey = GooglePlacesKey.load()

    var body: some View {
        Form {
            Stepper(value: $lookbackYears, in: 1...5) {
                Text("Lookback window: \(lookbackYears) year\(lookbackYears == 1 ? "" : "s")")
            }
            Toggle("Show all results by default", isOn: $showAllResults)

            Section {
                SecureField("Google Places API key", text: $googlePlacesKey)
                    .onChange(of: googlePlacesKey) { _, newValue in
                        GooglePlacesKey.save(newValue)
                    }
                Text("Used to look up each restaurant's cuisine. Needs \"Places API (New)\" enabled in Google Cloud. Stored in your Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
