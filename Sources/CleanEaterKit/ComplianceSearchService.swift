import Foundation

/// End-to-end pipeline: search for places, look each one up in King County's
/// inspection data, and return every candidate together with its compliance summary
/// (the UI decides whether to show only clean ones or explain why each one qualifies).
public final class ComplianceSearchService {
    private let placeSearch: PlaceSearching
    private let inspectionService: KingCountyInspectionServiceProtocol
    private let businessMap: KingCountyBusinessMapService
    private let cuisineService: OpenStreetMapCuisineService
    private let lookbackYears: Int
    private let now: @Sendable () -> Date

    public init(
        placeSearch: PlaceSearching,
        inspectionService: KingCountyInspectionServiceProtocol,
        businessMap: KingCountyBusinessMapService = KingCountyBusinessMapService(),
        cuisineService: OpenStreetMapCuisineService = OpenStreetMapCuisineService(),
        lookbackYears: Int = 2,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.placeSearch = placeSearch
        self.inspectionService = inspectionService
        self.businessMap = businessMap
        self.cuisineService = cuisineService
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
        let cutoff = cutoffDate()
        let (businesses, truncated) = try await businessMap.fetchBusinesses(in: bounds)
        // Cuisine comes from OpenStreetMap in parallel with the inspection history.
        // It's a nice-to-have: if OSM is slow or down, results still show without it.
        async let cuisinesRequest = try? cuisineService.cuisines(for: businesses, in: bounds)
        let rows = try await inspectionService.fetchInspections(businessIDs: businesses.map(\.businessID), since: cutoff)
        let cuisines = await cuisinesRequest ?? [:]
        let rowsByBusiness = Dictionary(grouping: rows) { $0.businessID ?? "" }

        let results = businesses.map { business -> CleanRestaurantResult in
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
                    lastGrade: summary.lastGrade
                ),
                riskCategory: business.riskCategory,
                cuisine: cuisines[business.businessID]
            )
        }
        return BrowseResult(results: results, truncated: truncated)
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
