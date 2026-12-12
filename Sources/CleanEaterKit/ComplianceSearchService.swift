import Foundation

/// End-to-end pipeline: search for places, look each one up in King County's
/// inspection data, and return every candidate together with its compliance summary
/// (the UI decides whether to show only clean ones or explain why each one qualifies).
public final class ComplianceSearchService {
    private let placeSearch: PlaceSearching
    private let inspectionService: KingCountyInspectionServiceProtocol
    private let businessMap: KingCountyBusinessMapService
    private let lookbackYears: Int
    private let now: @Sendable () -> Date

    public init(
        placeSearch: PlaceSearching,
        inspectionService: KingCountyInspectionServiceProtocol,
        businessMap: KingCountyBusinessMapService = KingCountyBusinessMapService(),
        lookbackYears: Int = 2,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.placeSearch = placeSearch
        self.inspectionService = inspectionService
        self.businessMap = businessMap
        self.lookbackYears = lookbackYears
        self.now = now
    }

    /// - Returns: One result per place found, each carrying its compliance summary.
    ///   Callers that only want "zero violations in the last N years" should filter
    ///   on `result.summary.isClean`.
    public func searchCleanRestaurants(query: String, near center: Coordinate, radiusMeters: Double) async throws -> [CleanRestaurantResult] {
        let cutoff = cutoffDate()
        let places = try await placeSearch.search(query: query, near: center, radiusMeters: radiusMeters)

        var results: [CleanRestaurantResult] = []
        results.reserveCapacity(places.count)

        // Sequential rather than a task group: Socrata's public tier applies fairly
        // aggressive per-client rate limits, and this keeps request volume predictable.
        for place in places {
            let rows = try await inspectionService.fetchInspections(matchingName: place.name, since: cutoff, limit: 1000)
            let matched = RestaurantMatcher.matchingRows(for: place, in: rows)
            let summary = InspectionAggregator.summarize(rows: matched, since: cutoff)
            results.append(CleanRestaurantResult(place: place, summary: summary))
        }
        return results
    }

    /// Every active business King County has on file inside `bounds`, located by King
    /// County's own geocoded points (no MapKit, no geocoding), with inspection history
    /// pulled in bulk by `business_id` — two round-trips regardless of result count.
    public func browseCleanRestaurants(in bounds: GeoBounds) async throws -> BrowseResult {
        let (businesses, truncated) = try await businessMap.fetchBusinesses(in: bounds)
        return BrowseResult(results: try await results(for: businesses), truncated: truncated)
    }

    /// Current inspection summaries for specific King County businesses — used by
    /// browsing and to refresh pinned restaurants.
    public func results(for businesses: [KingCountyBusinessPoint]) async throws -> [CleanRestaurantResult] {
        guard !businesses.isEmpty else { return [] }
        let cutoff = cutoffDate()
        let ids = businesses.map(\.businessID)
        async let rowsRequest = inspectionService.fetchInspections(businessIDs: ids, since: cutoff)
        async let firstDatesRequest = inspectionService.fetchFirstInspectionDates(businessIDs: ids)
        let rows = try await rowsRequest
        let firstDates = try await firstDatesRequest
        let rowsByBusiness = Dictionary(grouping: rows) { $0.businessID ?? "" }

        return businesses.map { business -> CleanRestaurantResult in
            let summary = InspectionAggregator.summarize(rows: rowsByBusiness[business.businessID] ?? [], since: cutoff)
            let place = PlaceCandidate(
                id: business.businessID,
                name: business.name,
                streetAddress: business.address,
                city: business.city,
                coordinate: business.coordinate
            )
            return CleanRestaurantResult(
                place: place,
                summary: RestaurantComplianceSummary(
                    inspectionCount: summary.inspectionCount,
                    violationCount: summary.violationCount,
                    mostRecentInspectionDate: summary.mostRecentInspectionDate,
                    wasEverClosed: summary.wasEverClosed,
                    businessID: business.businessID,
                    lastGrade: summary.lastGrade,
                    firstInspectionOnRecord: firstDates[business.businessID],
                    historyCoversWindow: firstDates[business.businessID].map { $0 <= cutoff } ?? false
                ),
                riskCategory: business.riskCategory
            )
        }
    }

    private func cutoffDate() -> Date {
        Calendar(identifier: .gregorian).date(byAdding: .year, value: -lookbackYears, to: now()) ?? now()
    }
}

public struct BrowseResult: Sendable {
    public let results: [CleanRestaurantResult]
    /// True when King County's map layer hit its per-request cap, so some businesses
    /// in the area aren't included.
    public let truncated: Bool
}
