import Foundation

/// Display text for King County and Google values.
enum Format {
    static func riskNumeral(_ category: Int) -> String {
        switch category {
        case 1: return "I"
        case 2: return "II"
        case 3: return "III"
        default: return "\(category)"
        }
    }

    static func riskDescription(_ category: Int) -> String {
        switch category {
        case 1: return "Category I \u{2014} lowest risk"
        case 3: return "Category III \u{2014} highest risk"
        default: return "Category \(riskNumeral(category))"
        }
    }

    /// "4.6"
    static func rating(_ rating: Double) -> String {
        rating.formatted(.number.precision(.fractionLength(1)))
    }

    /// "4.6 (812)"
    static func rating(_ rating: Double, count: Int?) -> String {
        count.map { "\(self.rating(rating)) (\($0.formatted()))" } ?? self.rating(rating)
    }

    static func priceSymbol(_ level: Int) -> String {
        level == 0 ? "Free" : String(repeating: "$", count: level)
    }

    static func priceDescription(_ level: Int) -> String {
        switch level {
        case 0: return "Free"
        case 1: return "$ \u{2014} Inexpensive"
        case 2: return "$$ \u{2014} Moderate"
        case 3: return "$$$ \u{2014} Expensive"
        default: return "$$$$ \u{2014} Very expensive"
        }
    }

    /// "2 years, 1 month", "5 months", "less than a month".
    static func duration(since start: Date, until end: Date = Date()) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: start, to: end)
        let years = max(parts.year ?? 0, 0)
        let months = max(parts.month ?? 0, 0)
        let text = [
            years > 0 ? "\(years) year\(years == 1 ? "" : "s")" : nil,
            months > 0 ? "\(months) month\(months == 1 ? "" : "s")" : nil,
        ].compactMap { $0 }
        return text.isEmpty ? "less than a month" : text.joined(separator: ", ")
    }

    /// "November 2024"
    static func monthAndYear(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return formatter.string(from: date)
    }

    /// The clean age: "Clean for 2 years — every inspection since December 2024", or for a
    /// restaurant that isn't clean, "No violations for 1 year, 7 months — every inspection
    /// on record since April 2025". Nil when the latest inspection found violations.
    static func cleanStreak(_ inspections: InspectionSummary) -> String? {
        guard let since = inspections.cleanRunStart else { return nil }
        let qualifier = inspections.lastViolationOnRecord == nil ? "every inspection on record since" : "every inspection since"
        let lead = inspections.isClean ? "Clean for" : "No violations for"
        return "\(lead) \(duration(since: since)) \u{2014} \(qualifier) \(monthAndYear(since))"
    }

    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }
}
