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

    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }
}
