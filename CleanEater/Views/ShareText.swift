import Foundation

/// Text describing restaurants, for the Share menu and Copy. Kept to a few short lines
/// per restaurant, so it reads well in Mail and Messages alike.
///
///     Cantinetta — Italian · $$$ · 4.3★ (596)
///     3650 Wallingford Ave N, Seattle
///     Clean for 1 year, 5 months — every inspection since June 2025
///     Google Review: https://maps.google.com/?cid=11791213424388461949
///     Inspection report: https://experience.arcgis.com/…
/// What the Share menu and Copy hand over: a rich version for Mail, Notes and other
/// rich-text apps, with the links behind words, and a plain version with full URLs for
/// Messages and plain-text fields.
struct SharedRestaurants {
    let plainText: String
    let html: String
    let subject: String
}

enum ShareText {
    static func content(for restaurants: [Restaurant], lookbackYears: Int) -> SharedRestaurants {
        SharedRestaurants(
            plainText: text(for: restaurants, lookbackYears: lookbackYears),
            html: html(for: restaurants, lookbackYears: lookbackYears),
            subject: subject(for: restaurants)
        )
    }

    static func text(for restaurants: [Restaurant], lookbackYears: Int) -> String {
        restaurants.map { restaurant in
            let entry = Entry(restaurant, lookbackYears: lookbackYears)
            let heading = ([entry.name] + (entry.details.map { [$0] } ?? [])).joined(separator: " \u{2014} ")
            let links = entry.links.map { "\($0.title): \($0.url.absoluteString)" }
            return ([heading] + entry.lines + links).joined(separator: "\n")
        }
        .joined(separator: "\n\n")
    }

    /// The same text as HTML: a bold name, and the links behind their titles. No font
    /// size is set, so it pastes at the destination's normal size.
    static func html(for restaurants: [Restaurant], lookbackYears: Int) -> String {
        let body = restaurants.map { restaurant in
            let entry = Entry(restaurant, lookbackYears: lookbackYears)
            let heading = "<b>\(escape(entry.name))</b>" + (entry.details.map { " \u{2014} " + escape($0) } ?? "")
            let links = entry.links
                .map { "<a href=\"\(escape($0.url.absoluteString))\">\(escape($0.title))</a>" }
                .joined(separator: " \u{00B7} ")
            let lines = [heading] + entry.lines.map(escape) + (links.isEmpty ? [] : [links])
            return lines.joined(separator: "<br>")
        }
        // Blank lines rather than paragraphs: Notes drops paragraph spacing.
        .joined(separator: "<br><br>\n")
        return """
        <html><head><meta charset="utf-8"></head>\
        <body style="font-family: -apple-system, 'Helvetica Neue', sans-serif">\(body)</body></html>
        """
    }

    /// For Mail's subject line.
    static func subject(for restaurants: [Restaurant]) -> String {
        restaurants.count == 1 ? restaurants[0].displayName : "\(restaurants.count) restaurants"
    }

    /// One restaurant's text, before it's laid out as plain text or HTML.
    private struct Entry {
        let name: String
        /// "Italian · $$$ · 4.3★ (596)"
        let details: String?
        /// The address and the inspection record.
        let lines: [String]
        let links: [(title: String, url: URL)]

        init(_ restaurant: Restaurant, lookbackYears: Int) {
            name = restaurant.displayName
            let parts = [
                restaurant.cuisine,
                restaurant.priceLevel.map(Format.priceSymbol),
                restaurant.rating.map { rating in
                    "\(Format.rating(rating))\u{2605}" + (restaurant.ratingCount.map { " (\($0.formatted()))" } ?? "")
                },
            ].compactMap { $0 }
            details = parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
            lines = [restaurant.displayAddress].compactMap { $0 }
                + [ShareText.record(restaurant.inspections, lookbackYears: lookbackYears)]
            links = [
                ExternalLinks.googleMaps(for: restaurant).map { ("Google Review", $0) },
                ExternalLinks.kingCountyReport(for: restaurant).map { ("Inspection report", $0) },
            ].compactMap { $0 }
        }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// "Clean for 1 year, 5 months — every inspection since June 2025", or the violations.
    fileprivate static func record(_ inspections: InspectionSummary, lookbackYears: Int) -> String {
        if let streak = Format.cleanStreak(inspections) {
            // Graded below Excellent despite no recent violations: say so.
            if !inspections.isExcellent, let grade = inspections.mostRecentGrade {
                return streak + "; graded \(grade)"
            }
            return streak
        }
        guard let latest = inspections.mostRecentInspectionDate else { return "No inspections on record" }
        let period = lookbackYears == 1 ? "the past year" : "the past \(lookbackYears) years"
        let count = inspections.inspectionCount
        var text = count == 0
            ? "Violations at its last inspection, in \(Format.monthAndYear(latest))"
            : "\(inspections.violationCount) violation\(inspections.violationCount == 1 ? "" : "s") in \(count) inspection\(count == 1 ? "" : "s") over \(period)"
        if inspections.wasClosed {
            text += "; closed by the health department"
        }
        return text
    }

}
