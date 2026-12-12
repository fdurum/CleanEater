import SwiftUI

/// The inspector pane for one restaurant.
struct RestaurantDetailView: View {
    let restaurant: Restaurant
    let isPinned: Bool
    let togglePin: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(restaurant.displayName)
                            .font(.title2)
                            .fontWeight(.semibold)
                            .textSelection(.enabled)
                        Spacer()
                        Button(action: togglePin) {
                            Image(systemName: isPinned ? "pin.fill" : "pin")
                                .foregroundStyle(isPinned ? Color.yellow : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(isPinned ? "Unpin" : "Pin")
                        .accessibilityLabel(isPinned ? "Unpin" : "Pin")
                    }
                    if let address = restaurant.address {
                        Text([address, restaurant.city].compactMap { $0 }.joined(separator: ", "))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if restaurant.displayName.caseInsensitiveCompare(restaurant.name) != .orderedSame {
                        Text("King County lists it as \(restaurant.name)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                StatusBadge(inspections: restaurant.inspections)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    if let cuisine = restaurant.cuisine {
                        row("Cuisine", cuisine)
                    }
                    if let rating = restaurant.rating {
                        let count = restaurant.ratingCount.map { " from \($0.formatted()) rating\($0 == 1 ? "" : "s")" } ?? ""
                        row("Google rating", "\(Format.rating(rating)) \u{2605}\(count)")
                    }
                    if let priceLevel = restaurant.priceLevel {
                        row("Price", Format.priceDescription(priceLevel))
                    }
                    if let streak = Format.cleanStreak(restaurant.inspections) {
                        row("Record", streak)
                    } else if let date = restaurant.inspections.lastViolationOnRecord {
                        row("Last violation", Format.date(date))
                    }
                    row("Inspections", "\(restaurant.inspections.inspectionCount) in the lookback window")
                    row("Violations", "\(restaurant.inspections.violationCount)")
                    if let category = restaurant.riskCategory {
                        row("Risk category", Format.riskDescription(category))
                    }
                    if let grade = restaurant.inspections.mostRecentGrade {
                        row("Most recent grade", grade)
                    }
                    if let date = restaurant.inspections.mostRecentInspectionDate {
                        row("Most recent inspection", Format.date(date))
                    }
                    if let date = restaurant.inspections.firstInspectionOnRecord {
                        row("First inspection on record", Format.date(date))
                    }
                    if !restaurant.inspections.historyCoversWindow {
                        row("History", "Shorter than the lookback window — likely a newer business")
                    }
                    if restaurant.inspections.wasClosed {
                        row("Closed by health department", "Yes, within the lookback window")
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    if let url = ExternalLinks.kingCountyReport(for: restaurant) {
                        link("King County Inspection Report", url)
                    }
                    if let url = ExternalLinks.googleMaps(for: restaurant) {
                        link("Google Reviews", url)
                    }
                    if let url = ExternalLinks.yelpSearch(for: restaurant) {
                        link("Find on Yelp", url)
                    }
                }

                Spacer()

                Text("Sources: King County Food Establishment Inspection Data; cuisine, rating and price from Google.")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            .padding()
        }
        .frame(minWidth: 260)
    }

    private func row(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
        }
    }

    private func link(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            Label(title, systemImage: "arrow.up.forward.square")
        }
    }
}
