import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.lookbackYears) private var lookbackYears = SettingsDefault.lookbackYears
    @State private var googlePlacesKey = GooglePlacesKey.load()

    var body: some View {
        Form {
            Stepper(value: $lookbackYears, in: 1...5) {
                Text("Lookback window: \(lookbackYears) year\(lookbackYears == 1 ? "" : "s")")
            }

            Section {
                SecureField("Google Places API key", text: $googlePlacesKey)
                    .onChange(of: googlePlacesKey) { _, newValue in
                        GooglePlacesKey.save(newValue)
                    }
                Text("Used for each restaurant's cuisine, rating, price and Google Maps link. Needs \u{201c}Places API (New)\u{201d} enabled in Google Cloud. Stored in your Keychain.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
