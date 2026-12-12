import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.lookbackYears) private var lookbackYears = SettingsDefault.lookbackYears
    @AppStorage(SettingsKey.showAllResults) private var showAllResults = SettingsDefault.showAllResults

    var body: some View {
        Form {
            Stepper(value: $lookbackYears, in: 1...5) {
                Text("Lookback window: \(lookbackYears) year\(lookbackYears == 1 ? "" : "s")")
            }
            Toggle("Show all results by default", isOn: $showAllResults)
        }
        .padding(20)
        .frame(width: 340)
    }
}
