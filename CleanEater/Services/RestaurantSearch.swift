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

    func restaurants(named name: String) async throws -> (restaurants: [Restaurant], truncated: Bool) {
        let (listings, truncated) = try await businessMap.businesses(named: name)
        return (try await restaurants(for: listings), truncated)
    }

    /// Current records for specific businesses, e.g. to refresh pinned ones.
    func restaurants(for listings: [BusinessListing]) async throws -> [Restaurant] {
        guard !listings.isEmpty else { return [] }
        let windowStart = Calendar(identifier: .gregorian).date(byAdding: .year, value: -lookbackYears, to: Date()) ?? Date()
        let ids = listings.map(\.id)

        async let rowsRequest = inspections.rows(for: ids, since: windowStart)
        async let historyRequest = inspections.history(for: ids)
        let rowsByBusiness = Dictionary(grouping: try await rowsRequest) { $0.businessID ?? "" }
        let histories = try await historyRequest

        return listings.map { listing in
            Restaurant(
                listing: listing,
                inspections: InspectionSummary(
                    rows: rowsByBusiness[listing.id] ?? [],
                    windowStart: windowStart,
                    history: histories[listing.id]
                )
            )
        }
    }
}
