import Foundation

/// Plain text describing restaurants, for the Share menu and Copy. Plain text with
/// links works everywhere: Messages, Mail, Notes, a chat app.
enum ShareText {
    static func text(for restaurants: [Restaurant], lookbackYears: Int) -> String {
        restaurants.map { entry(for: $0, lookbackYears: lookbackYears) }.joined(separator: "\n\n")
    }

    /// For Mail's subject line.
    static func subject(for restaurants: [Restaurant]) -> String {
        restaurants.count == 1 ? restaurants[0].displayName : "\(restaurants.count) restaurants"
    }

    private static func entry(for restaurant: Restaurant, lookbackYears: Int) -> String {
        var lines = [restaurant.displayName]
        if let address = restaurant.address {
            lines.append([address, restaurant.city?.localizedCapitalized].compactMap { $0 }.joined(separator: ", "))
        }
        lines.append(record(restaurant.inspections, lookbackYears: lookbackYears))

        let google = [
            restaurant.cuisine,
            restaurant.rating.map { rating in
                "\(Format.rating(rating)) \u{2605}" + (restaurant.ratingCount.map { " (\($0.formatted()))" } ?? "")
            },
            restaurant.priceLevel.map(Format.priceSymbol),
        ].compactMap { $0 }
        if !google.isEmpty {
            lines.append(google.joined(separator: " \u{00B7} "))
        }

        if let url = ExternalLinks.googleMaps(for: restaurant) {
            lines.append("Google Maps: \(url.absoluteString)")
        }
        if let url = ExternalLinks.kingCountyReport(for: restaurant) {
            lines.append("King County inspections: \(url.absoluteString)")
        }
        return lines.joined(separator: "\n")
    }

    /// "Clean: 3 inspections in the last 2 years, no violations"
    private static func record(_ inspections: InspectionSummary, lookbackYears: Int) -> String {
        let period = "in the last \(lookbackYears) year\(lookbackYears == 1 ? "" : "s")"
        let visits = "\(inspections.inspectionCount) inspection\(inspections.inspectionCount == 1 ? "" : "s")"
        if inspections.isClean {
            return "Clean: \(visits) \(period), no violations"
        }
        var text = "\(inspections.violationCount) violation\(inspections.violationCount == 1 ? "" : "s") over \(visits) \(period)"
        if inspections.wasClosed {
            text += ", closed by the health department"
        }
        return text
    }
}
