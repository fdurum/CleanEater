import Foundation

/// The result of aggregating a business's inspection rows over a lookback window.
public struct RestaurantComplianceSummary: Hashable, Sendable, Codable {
    public let inspectionCount: Int
    public let violationCount: Int
    public let mostRecentInspectionDate: Date?
    public let wasEverClosed: Bool
    /// King County's stable identifier for this business location (see
    /// `FoodEstablishmentInspection.businessID`), carried through so the UI can link
    /// out to King County's own inspection report without depending on name text.
    public let businessID: String?
    /// The `grade` (e.g. `"Excellent"`) recorded on the most recent inspection in the
    /// window — King County's own letter/word grade, distinct from `inspectionResult`.
    public let lastGrade: String?
    /// The earliest inspection King County has on record for this business, at any date.
    public let firstInspectionOnRecord: Date?
    /// True when the business was already being inspected before the lookback window
    /// began, so its clean record covers the whole window rather than just since it opened.
    public let historyCoversWindow: Bool

    public init(
        inspectionCount: Int,
        violationCount: Int,
        mostRecentInspectionDate: Date?,
        wasEverClosed: Bool,
        businessID: String? = nil,
        lastGrade: String? = nil,
        firstInspectionOnRecord: Date? = nil,
        historyCoversWindow: Bool = true
    ) {
        self.inspectionCount = inspectionCount
        self.violationCount = violationCount
        self.mostRecentInspectionDate = mostRecentInspectionDate
        self.wasEverClosed = wasEverClosed
        self.businessID = businessID
        self.lastGrade = lastGrade
        self.firstInspectionOnRecord = firstInspectionOnRecord
        self.historyCoversWindow = historyCoversWindow
    }

    /// "Zero violations" as defined for CleanEater: at least one inspection occurred
    /// in the window, none of them had a cited violation, the business was never
    /// closed by the health department during that window, and its most recent
    /// inspection carried King County's "Excellent" grade.
    public var isClean: Bool {
        inspectionCount > 0
            && violationCount == 0
            && !wasEverClosed
            && (lastGrade?.caseInsensitiveCompare("Excellent") == .orderedSame)
    }
}

/// A place plus its King County compliance record, ready to display.
public struct CleanRestaurantResult: Identifiable, Hashable, Sendable, Codable {
    public let place: PlaceCandidate
    public let summary: RestaurantComplianceSummary
    /// King County's risk category, 1 (lowest) to 3 (highest), when known.
    public let riskCategory: Int?
    /// Cuisine from Google Places (e.g. "Thai"), filled in after the search.
    public var cuisine: String?
    /// Google user rating (1.0–5.0) and how many people rated, filled in after the search.
    public var rating: Double?
    public var ratingCount: Int?
    /// Google price level, 0 (free) to 4 (very expensive).
    public var priceLevel: Int?
    /// Google Maps page for the place, where its reviews are.
    public var googleMapsURL: URL?
    /// The restaurant's public name per Google (King County's may be a legal name).
    public var googleName: String?

    /// The Google-sourced fields together.
    public var placeDetails: PlaceDetails {
        get { PlaceDetails(cuisine: cuisine, rating: rating, ratingCount: ratingCount, priceLevel: priceLevel, googleMapsURL: googleMapsURL, googleName: googleName) }
        set {
            googleMapsURL = newValue.googleMapsURL
            googleName = newValue.googleName
            cuisine = newValue.cuisine
            rating = newValue.rating
            ratingCount = newValue.ratingCount
            priceLevel = newValue.priceLevel
        }
    }

    public var id: String { place.id }

    public init(place: PlaceCandidate, summary: RestaurantComplianceSummary, riskCategory: Int? = nil, cuisine: String? = nil) {
        self.place = place
        self.summary = summary
        self.riskCategory = riskCategory
        self.cuisine = cuisine
    }
}
