import SwiftUI

/// What to show (the map area, the whole county, or the pins), then the filters.
struct Sidebar: View {
    @Binding var source: RestaurantSource
    @Bindable var filters: RestaurantFilters
    let pins: PinnedStore
    let share: (Set<Restaurant.ID>) -> SharedRestaurants
    @AppStorage(SettingsKey.googleLookups) private var googleLookups = true
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        List(selection: sourceSelection) {
            Section {
                Label("On the Map", systemImage: "map")
                    .tag(RestaurantSource.area)
                Label("All of King County", systemImage: "building.2")
                    .tag(RestaurantSource.county)
                Label("Pinned", systemImage: "pin")
                    .badge(pins.restaurants.count)
                    .tag(RestaurantSource.pinned)
                    .contextMenu {
                        Button {
                            SharePicker.showAtMouse(share(pins.ids))
                        } label: {
                            Label("Share All Pinned\u{2026}", systemImage: "square.and.arrow.up")
                        }
                        Button("Copy All Pinned") { share(pins.ids).copyToClipboard() }
                    }
            }

            Group {
                Section("Inspections") {
                    Picker("Show", selection: $filters.show) {
                        Text("Clean").tag(RestaurantFilters.Show.clean)
                            .help("Graded \u{201c}Excellent\u{201d}, with no violations for the whole lookback window.")
                        Text("Excellent").tag(RestaurantFilters.Show.excellent)
                            .help("Graded \u{201c}Excellent\u{201d} on the latest inspection, including clean ones.")
                        Text("All restaurants").tag(RestaurantFilters.Show.all)
                    }
                    .pickerStyle(.radioGroup)
                }

                Section("Risk Category") {
                    ForEach(1...3, id: \.self) { category in
                        Toggle(Format.riskDescription(category), isOn: membership(category, in: $filters.riskCategories))
                    }
                }

                Section("Google") {
                    Picker("Rating", selection: $filters.minimumRating) {
                        Text("Any").tag(0.0)
                        ForEach(RestaurantFilters.ratingChoices, id: \.self) { rating in
                            Text("\(Format.rating(rating))+ \u{2605}").tag(rating)
                        }
                    }
                    .help("Places without a Google rating are hidden while a minimum is set.")
                    ForEach(1...4, id: \.self) { level in
                        Toggle(Format.priceDescription(level), isOn: membership(level, in: $filters.priceLevels))
                    }
                }
            }
            // Pinned restaurants are always shown, so the filters don't apply to them.
            .disabled(source == .pinned)

            Section("Google Lookups") {
                Toggle("Look up on Google", isOn: $googleLookups)
                    .help("Off, nothing is sent to Google (which charges per request). Cuisine, rating and price already saved still show.")
                Button("Show Saved Places\u{2026}") { openWindow(id: GoogleCacheView.windowID) }
                    .buttonStyle(.link)
            }
        }
        .listStyle(.sidebar)
    }

    /// The sidebar always has one source selected; clicking empty space doesn't clear it.
    private var sourceSelection: Binding<RestaurantSource?> {
        Binding(get: { source }, set: { if let new = $0 { source = new } })
    }

    /// A checkbox binding for whether `value` is in a set.
    private func membership(_ value: Int, in set: Binding<Set<Int>>) -> Binding<Bool> {
        Binding(
            get: { set.wrappedValue.contains(value) },
            set: { isOn in
                if isOn { set.wrappedValue.insert(value) } else { set.wrappedValue.remove(value) }
            }
        )
    }
}
