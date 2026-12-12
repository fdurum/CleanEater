import SwiftUI

/// Restaurants as a sortable table.
struct RestaurantTable: View {
    let restaurants: [Restaurant]
    @Binding var selection: Set<Restaurant.ID>
    @Binding var sortOrder: [KeyPathComparator<Restaurant>]
    let isPinned: (Restaurant.ID) -> Bool
    let setPinned: (Set<Restaurant.ID>, Bool) -> Void
    let share: (Set<Restaurant.ID>) -> SharedRestaurants
    /// Double-clicking a row, or "Show on Map".
    let showOnMap: (Restaurant.ID) -> Void
    /// Why a row matched the search field ("Name" or "Google"), when that's worth saying.
    var matchReason: (Restaurant) -> String? = { _ in nil }

    var body: some View {
        Table(restaurants.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.displayName) { restaurant in
                HStack(spacing: 4) {
                    Text(restaurant.displayName)
                    if isPinned(restaurant.id) {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(.yellow)
                            .accessibilityLabel("Pinned")
                    }
                    if let reason = matchReason(restaurant) {
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                            .background(.quaternary, in: Capsule())
                            .help(reason == "Name" ? "Its name matches the search" : "Google says it serves what you searched for")
                    }
                }
            }
            TableColumn("Cuisine", value: \.sortCuisine) { restaurant in
                optionalText(restaurant.cuisine)
            }
            TableColumn("Address", value: \.sortAddress) { restaurant in
                Text(restaurant.address ?? "—")
                    .foregroundStyle(.secondary)
            }
            TableColumn("Status", value: \.sortStatus) { restaurant in
                StatusBadge(inspections: restaurant.inspections)
            }
            TableColumn("Clean For", value: \.sortCleanFor) { restaurant in
                if let since = restaurant.inspections.cleanRunStart {
                    Text(Format.duration(since: since))
                        .help(Format.cleanStreak(restaurant.inspections) ?? "")
                } else {
                    Text("—")
                }
            }
            .width(min: 90, ideal: 120)
            TableColumn("Risk", value: \.sortRisk) { restaurant in
                optionalText(restaurant.riskCategory.map(Format.riskNumeral))
            }
            .width(40)
            TableColumn("Inspections", value: \.inspections.inspectionCount) { restaurant in
                Text("\(restaurant.inspections.inspectionCount)")
            }
            TableColumn("Rating", value: \.sortRating) { restaurant in
                optionalText(restaurant.rating.map { Format.rating($0, count: restaurant.ratingCount) })
            }
            .width(min: 70, ideal: 80)
            TableColumn("Price", value: \.sortPrice) { restaurant in
                optionalText(restaurant.priceLevel.map(Format.priceSymbol))
            }
            .width(45)
            TableColumn("Links") { restaurant in
                HStack(spacing: 10) {
                    if let url = ExternalLinks.kingCountyReport(for: restaurant) {
                        Link("Report", destination: url)
                    }
                    if let url = ExternalLinks.googleMaps(for: restaurant) {
                        Link("Google", destination: url)
                    }
                    if let url = ExternalLinks.yelpSearch(for: restaurant) {
                        Link("Yelp", destination: url)
                    }
                }
            }
            .width(150)
        }
        .contextMenu(forSelectionType: Restaurant.ID.self) { ids in
            if !ids.isEmpty {
                if ids.count == 1, let id = ids.first {
                    Button("Show on Map") { showOnMap(id) }
                    Divider()
                }
                let allPinned = ids.allSatisfy(isPinned)
                Button(allPinned ? "Unpin" : "Pin") { setPinned(ids, !allPinned) }
                Divider()
                Button {
                    SharePicker.showAtMouse(share(ids))
                } label: {
                    Label("Share\u{2026}", systemImage: "square.and.arrow.up")
                }
                Button("Copy") { share(ids).copyToClipboard() }
            }
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first { showOnMap(id) }
        }
        .onCopyCommand { selection.isEmpty ? [] : share(selection).itemProviders }
    }

    private func optionalText(_ text: String?) -> some View {
        Text(text ?? "—")
            .foregroundStyle(text == nil ? .tertiary : .primary)
    }
}

/// Non-optional sort keys; unknown values sort last in ascending order.
private extension Restaurant {
    var sortCuisine: String { cuisine ?? "\u{FFFF}" }
    var sortAddress: String { address ?? "" }
    /// Clean first, then by number of violations.
    /// Clean, then Excellent, then the rest by violations, fewest first.
    var sortStatus: Int { inspections.standing == .other ? 2 + inspections.violationCount : inspections.standing.rawValue }
    var sortRisk: Int { riskCategory ?? 0 }
    /// Seconds without a violation; restaurants with no clean age sort below the rest.
    var sortCleanFor: Double { inspections.cleanRunStart.map { -$0.timeIntervalSinceNow } ?? -1 }
    var sortRating: Double { rating ?? -1 }
    var sortPrice: Int { priceLevel ?? -1 }
}
