import Foundation

/// Finds King County businesses and attaches their inspection records.
struct RestaurantSearch: Sendable {
    let lookbackYears: Int
    var businessMap = KingCountyBusinessMap()
    var inspections = KingCountyInspections()

    /// Every active business King County lists inside `bounds`, with its record.
    func restaurants(in bounds: GeoBounds) async throws -> (restaurants: [Restaurant], truncated: Bool) {
        let (listings, truncated) = try await businessMap.businesses(in: bounds)
        return (try await restaurants(for: listings), truncated)
    }

    /// Current records for specific businesses, e.g. to refresh pinned ones.
    func restaurants(for listings: [BusinessListing]) async throws -> [Restaurant] {
        guard !listings.isEmpty else { return [] }
        let windowStart = Calendar(identifier: .gregorian).date(byAdding: .year, value: -lookbackYears, to: Date()) ?? Date()
        let ids = listings.map(\.id)

        async let rowsRequest = inspections.rows(for: ids, since: windowStart)
        async let firstDatesRequest = inspections.firstInspectionDates(for: ids)
        async let lastViolationsRequest = inspections.lastViolationDates(for: ids)
        let rowsByBusiness = Dictionary(grouping: try await rowsRequest) { $0.businessID ?? "" }
        let firstDates = try await firstDatesRequest
        let lastViolations = try await lastViolationsRequest

        return listings.map { listing in
            Restaurant(
                listing: listing,
                inspections: InspectionSummary(
                    rows: rowsByBusiness[listing.id] ?? [],
                    windowStart: windowStart,
                    firstInspectionOnRecord: firstDates[listing.id],
                    lastViolationOnRecord: lastViolations[listing.id]
                )
            )
        }
    }
}
