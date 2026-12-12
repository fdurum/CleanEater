import SwiftUI

struct RestaurantDetailView: View {
    let result: CleanRestaurantResult
    let isPinned: Bool
    let onTogglePin: () -> Void

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        return formatter
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(result.place.name)
                            .font(.title2)
                            .fontWeight(.semibold)
                        Spacer()
                        Button(action: onTogglePin) {
                            Image(systemName: isPinned ? "pin.fill" : "pin")
                                .foregroundStyle(isPinned ? Color.yellow : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(isPinned ? "Unpin" : "Pin")
                        .accessibilityLabel(isPinned ? "Unpin" : "Pin")
                    }
                    if let address = result.place.streetAddress {
                        Text([address, result.place.city].compactMap { $0 }.joined(separator: ", "))
                            .foregroundStyle(.secondary)
                    }
                }

                StatusBadge(summary: result.summary)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    if let cuisine = result.cuisine {
                        detailRow(label: "Cuisine", value: cuisine)
                    }
                    if let rating = result.rating {
                        let count = result.ratingCount.map { " from \($0.formatted()) rating\($0 == 1 ? "" : "s")" } ?? ""
                        detailRow(label: "Google rating", value: "\(rating.formatted(.number.precision(.fractionLength(1)))) \u{2605}\(count)")
                    }
                    if let priceLevel = result.priceLevel {
                        detailRow(label: "Price", value: GoogleLabels.priceDescription(priceLevel))
                    }
                    detailRow(label: "Inspections", value: "\(result.summary.inspectionCount) since this app's lookback window began")
                    detailRow(label: "Violations", value: "\(result.summary.violationCount)")
                    if let riskCategory = result.riskCategory {
                        detailRow(label: "Risk category", value: RiskCategoryLabel.description(riskCategory))
                    }
                    if let lastGrade = result.summary.lastGrade {
                        detailRow(label: "Most recent grade", value: lastGrade)
                    }
                    if let mostRecent = result.summary.mostRecentInspectionDate {
                        detailRow(label: "Most recent inspection", value: Self.dateFormatter.string(from: mostRecent))
                    }
                    if let first = result.summary.firstInspectionOnRecord {
                        detailRow(label: "First inspection on record", value: Self.dateFormatter.string(from: first))
                    }
                    if !result.summary.historyCoversWindow {
                        detailRow(label: "History", value: "Shorter than the lookback window — likely a newer business")
                    }
                    if result.summary.wasEverClosed {
                        detailRow(label: "Closed by health department", value: "Yes, within the lookback window")
                    }
                }

                if let businessID = result.summary.businessID,
                   let reportURL = KingCountyLink.inspectionReportURL(businessID: businessID) {
                    Link(destination: reportURL) {
                        Label("View King County Inspection Report", systemImage: "arrow.up.forward.square")
                    }
                }

                if let googleURL = GoogleMapsLink.url(for: result) {
                    Link(destination: googleURL) {
                        Label("Google Reviews", systemImage: "arrow.up.forward.square")
                    }
                }

                if let yelpURL = YelpLink.searchURL(for: result) {
                    Link(destination: yelpURL) {
                        Label("Find on Yelp", systemImage: "arrow.up.forward.square")
                    }
                }

                Spacer()

                Text("Sources: King County Food Establishment Inspection Data; cuisine, rating and price from Google")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            .padding()
        }
        .frame(minWidth: 260)
    }

    private func detailRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
        }
    }
}
