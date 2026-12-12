import SwiftUI

/// Pinned restaurants and the filters.
struct Sidebar: View {
    @Bindable var filters: RestaurantFilters
    let pins: PinnedStore
    @Binding var selection: Set<Restaurant.ID>
    let setPinned: (Set<Restaurant.ID>, Bool) -> Void
    let share: (Set<Restaurant.ID>) -> SharedRestaurants

    var body: some View {
        List(selection: $selection) {
            Section {
                if pins.restaurants.isEmpty {
                    Text("Select a restaurant and press ⌘D to pin it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(pins.restaurants) { restaurant in
                        Label {
                            Text(restaurant.displayName)
                        } icon: {
                            Image(systemName: restaurant.inspections.isClean ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(restaurant.inspections.isClean ? Color.green : Color.orange)
                        }
                        .tag(restaurant.id)
                        .contextMenu {
                            // Right-clicking a selected row acts on the whole selection.
                            let ids = selection.contains(restaurant.id) ? selection : [restaurant.id]
                            Button("Unpin") { setPinned(ids, false) }
                            Divider()
                            Button {
                                SharePicker.showAtMouse(share(ids))
                            } label: {
                                Label("Share\u{2026}", systemImage: "square.and.arrow.up")
                            }
                            Button("Copy") { share(ids).copyToClipboard() }
                        }
                    }
                }
            } header: {
                HStack {
                    Text("Pinned")
                    Spacer()
                    if !pins.restaurants.isEmpty {
                        ShareButton(content: { share(pins.ids) }) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderless)
                        .help("Share all pinned restaurants")
                    }
                }
            }

            Section("Inspections") {
                Toggle("Clean only", isOn: Binding(get: { !filters.showAll }, set: { filters.showAll = !$0 }))
                    .help("Zero violations, never closed, and an \u{201c}Excellent\u{201d} grade on the latest inspection.")
                Toggle("Full history only", isOn: $filters.requireFullHistory)
                    .help("Hide places first inspected after the lookback window began, such as newly opened restaurants.")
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
        .listStyle(.sidebar)
        .onCopyCommand { selection.isEmpty ? [] : share(selection).itemProviders }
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
