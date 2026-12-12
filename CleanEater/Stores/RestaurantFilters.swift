import Foundation
import Observation

/// The toolbar filters, saved between launches.
@MainActor
@Observable
final class RestaurantFilters {
    /// Off: only restaurants meeting the clean bar.
    var showAll: Bool { didSet { defaults.set(showAll, forKey: Keys.showAll) } }
    /// 1 (lowest risk) to 3.
    var riskCategories: Set<Int> { didSet { defaults.set(Self.encode(riskCategories), forKey: Keys.riskCategories) } }
    /// Hide businesses first inspected after the lookback window began.
    var requireFullHistory: Bool { didSet { defaults.set(requireFullHistory, forKey: Keys.requireFullHistory) } }
    /// Minimum Google rating; 0 means any.
    var minimumRating: Double { didSet { defaults.set(minimumRating, forKey: Keys.minimumRating) } }
    /// Google price levels 1 ($) to 4 ($$$$); free counts as 1.
    var priceLevels: Set<Int> { didSet { defaults.set(Self.encode(priceLevels), forKey: Keys.priceLevels) } }

    static let allRiskCategories: Set<Int> = [1, 2, 3]
    static let allPriceLevels: Set<Int> = [1, 2, 3, 4]
    static let ratingChoices: [Double] = [3.5, 4.0, 4.5]

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showAll = defaults.bool(forKey: Keys.showAll)
        riskCategories = Self.decode(defaults.string(forKey: Keys.riskCategories)) ?? Self.allRiskCategories
        requireFullHistory = defaults.object(forKey: Keys.requireFullHistory) as? Bool ?? true
        minimumRating = defaults.double(forKey: Keys.minimumRating)
        priceLevels = Self.decode(defaults.string(forKey: Keys.priceLevels)) ?? Self.allPriceLevels
    }

    /// Everything King County tells us: clean bar, risk category, history.
    func passesInspectionFilters(_ restaurant: Restaurant) -> Bool {
        (showAll || restaurant.inspections.isClean)
            && (restaurant.riskCategory.map(riskCategories.contains) ?? (riskCategories == Self.allRiskCategories))
            && (!requireFullHistory || restaurant.inspections.historyCoversWindow)
    }

    /// Rating and price, which only arrive from Google after the search. With a minimum
    /// rating set, unrated places are hidden; with prices narrowed, unpriced ones are.
    func passesGoogleFilters(_ restaurant: Restaurant) -> Bool {
        let ratingOK = minimumRating <= 0 || (restaurant.rating ?? 0) >= minimumRating
        let priceOK = restaurant.priceLevel.map { priceLevels.contains(max($0, 1)) } ?? (priceLevels == Self.allPriceLevels)
        return ratingOK && priceOK
    }

    func passes(_ restaurant: Restaurant) -> Bool {
        passesInspectionFilters(restaurant) && passesGoogleFilters(restaurant)
    }

    /// Stored as digits, e.g. [1, 3] → "13".
    private static func encode(_ values: Set<Int>) -> String {
        values.sorted().map(String.init).joined()
    }

    private static func decode(_ text: String?) -> Set<Int>? {
        text.map { Set($0.compactMap(\.wholeNumberValue)) }
    }

    private enum Keys {
        static let showAll = "showAllResults"
        static let riskCategories = "riskCategories"
        static let requireFullHistory = "requireFullHistory"
        static let minimumRating = "minimumRating"
        static let priceLevels = "priceLevels"
    }
}
