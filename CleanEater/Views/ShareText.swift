import Foundation

/// Text describing restaurants, for the Share menu and Copy. Kept to a few short lines
/// per restaurant, so it reads well in Mail and Messages alike.
///
///     Cantinetta — Italian · $$$ · 4.3★ (596)
///     3650 Wallingford Ave N, Seattle
///     Clean: no violations in 1 inspection over the past year
///     Google Maps: https://maps.google.com/?cid=11791213424388461949
///     Inspection report: https://experience.arcgis.com/…
enum ShareText {
    static func text(for restaurants: [Restaurant], lookbackYears: Int) -> String {
        restaurants.map { entry(for: $0, lookbackYears: lookbackYears) }.joined(separator: "\n\n")
    }

    /// For Mail's subject line.
    static func subject(for restaurants: [Restaurant]) -> String {
        restaurants.count == 1 ? restaurants[0].displayName : "\(restaurants.count) restaurants"
    }

    private static func entry(for restaurant: Restaurant, lookbackYears: Int) -> String {
        let details = [
            restaurant.cuisine,
            restaurant.priceLevel.map(Format.priceSymbol),
            restaurant.rating.map { rating in
                "\(Format.rating(rating))\u{2605}" + (restaurant.ratingCount.map { " (\($0.formatted()))" } ?? "")
            },
        ].compactMap { $0 }

        var lines = [([restaurant.displayName] + (details.isEmpty ? [] : [details.joined(separator: " \u{00B7} ")])).joined(separator: " \u{2014} ")]
        if let address = restaurant.displayAddress {
            lines.append(address)
        }
        lines.append(record(restaurant.inspections, lookbackYears: lookbackYears))
        if let url = ExternalLinks.googleMaps(for: restaurant) {
            lines.append("Google Maps: \(url.absoluteString)")
        }
        if let url = ExternalLinks.kingCountyReport(for: restaurant) {
            lines.append("Inspection report: \(url.absoluteString)")
        }
        return lines.joined(separator: "\n")
    }

    /// "Clean: no violations in 2 inspections over the past year"
    private static func record(_ inspections: InspectionSummary, lookbackYears: Int) -> String {
        let period = lookbackYears == 1 ? "the past year" : "the past \(lookbackYears) years"
        let count = inspections.inspectionCount
        let visits = "\(count) inspection\(count == 1 ? "" : "s")"
        if count == 0 {
            return "Not inspected in \(period)"
        }
        if inspections.isClean {
            return "Clean: no violations in \(visits) over \(period)"
        }
        let violations = inspections.violationCount
        var text = violations == 0
            ? "No violations in \(visits) over \(period), but not graded Excellent"
            : "\(violations) violation\(violations == 1 ? "" : "s") in \(visits) over \(period)"
        if inspections.wasClosed {
            text += "; closed by the health department"
        }
        return text
    }
}
