import Foundation

/// End-to-end pipeline: search for places, look each one up in King County's
/// inspection data, and return every candidate together with its compliance summary
/// (the UI decides whether to show only clean ones or explain why each one qualifies).
public final class ComplianceSearchService {
    /// How many businesses `browseCleanRestaurants` will actually geocode and return.
    /// A dense zip code can easily have several hundred food establishments on file,
    /// and geocoding is one network round-trip per business — unbounded, that's both
    /// slow and likely to get rate-limited. Clean restaurants (sorted first) are the
    /// ones most worth spending that budget on.
    public static let maxBrowseResults = 40

    /// How many addresses `browseCleanRestaurants` geocodes at once. Apple's geocoder
    /// queues requests to the same host regardless, but keeping explicit concurrency
    /// modest avoids firing dozens of requests in the same instant.
    private static let geocodingConcurrency = 5

    private let placeSearch: PlaceSearching
    private let inspectionService: KingCountyInspectionServiceProtocol
    private let geocoder: AddressGeocoding
    private let lookbackYears: Int
    private let now: @Sendable () -> Date

    public init(
        placeSearch: PlaceSearching,
        inspectionService: KingCountyInspectionServiceProtocol,
        geocoder: AddressGeocoding,
        lookbackYears: Int = 2,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.placeSearch = placeSearch
        self.inspectionService = inspectionService
        self.geocoder = geocoder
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

    /// Everything King County has on file in `zipCodes`, with no MapKit search and no
    /// name/address matching — King County's own data is already the source of truth
    /// for which businesses exist, so this queries it directly and geocodes just the
    /// handful of results that make the cut.
    ///
    /// - Returns: `results` (clean first, most recently inspected first, capped at
    ///   `maxBrowseResults`) and `totalMatched`, the number of businesses found before
    ///   that cap — so the UI can say "showing 40 of 212" rather than imply that's everything.
    public func browseCleanRestaurants(zipCodes: [String]) async throws -> BrowseResult {
        let cutoff = cutoffDate()
        let rows = try await inspectionService.fetchInspections(zipCodes: zipCodes, since: cutoff, limit: 5000)
        let grouped = InspectionAggregator.groupedByBusiness(rows: rows, since: cutoff)
            .sorted(by: Self.browseOrdering)

        let capped = Array(grouped.prefix(Self.maxBrowseResults))
        let results = await geocodedResults(for: capped)
        return BrowseResult(results: results, totalMatched: grouped.count)
    }

    private func geocodedResults(for groups: [GroupedInspection]) async -> [CleanRestaurantResult] {
        var results: [CleanRestaurantResult] = []
        results.reserveCapacity(groups.count)
        let geocoder = self.geocoder

        var remaining = groups[...]
        while !remaining.isEmpty {
            let batch = remaining.prefix(Self.geocodingConcurrency)
            remaining = remaining.dropFirst(batch.count)

            let batchResults = await withTaskGroup(of: CleanRestaurantResult?.self) { group in
                for candidate in batch {
                    group.addTask { await Self.geocodedResult(for: candidate, geocoder: geocoder) }
                }
                var collected: [CleanRestaurantResult] = []
                for await result in group {
                    if let result { collected.append(result) }
                }
                return collected
            }
            results.append(contentsOf: batchResults)
        }
        return results
    }

    private static func geocodedResult(for group: GroupedInspection, geocoder: AddressGeocoding) async -> CleanRestaurantResult? {
        guard let address = group.address else { return nil }
        let fullAddress = [address, group.city, "WA"].compactMap { $0 }.joined(separator: ", ")
        guard let coordinate = try? await geocoder.coordinate(for: fullAddress) else { return nil }

        let place = PlaceCandidate(
            id: group.summary.businessID ?? "\(group.name)|\(address)",
            name: group.name,
            streetAddress: address,
            city: group.city,
            coordinate: coordinate
        )
        return CleanRestaurantResult(place: place, summary: group.summary)
    }

    /// Clean restaurants first, then most recently inspected first — favors showing
    /// businesses King County is actively keeping tabs on within the geocoding cap.
    private static func browseOrdering(_ lhs: GroupedInspection, _ rhs: GroupedInspection) -> Bool {
        if lhs.summary.isClean != rhs.summary.isClean {
            return lhs.summary.isClean && !rhs.summary.isClean
        }
        let lhsDate = lhs.summary.mostRecentInspectionDate ?? .distantPast
        let rhsDate = rhs.summary.mostRecentInspectionDate ?? .distantPast
        return lhsDate > rhsDate
    }

    private func cutoffDate() -> Date {
        Calendar(identifier: .gregorian).date(byAdding: .year, value: -lookbackYears, to: now()) ?? now()
    }
}

public struct BrowseResult: Sendable {
    public let results: [CleanRestaurantResult]
    public let totalMatched: Int
}
