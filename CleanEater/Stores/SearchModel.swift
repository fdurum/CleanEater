import Foundation
import Observation

/// The current search, of a map area or of King County by name, and its results.
@MainActor
@Observable
final class SearchModel {
    private(set) var restaurants: [Restaurant] = []
    private(set) var isSearching = false
    private(set) var hasSearched = false
    private(set) var errorMessage: String?
    /// King County's map capped the results, so the area had more than are shown.
    private(set) var wasTruncated = false
    /// Why Google details aren't showing, when Google rejected the key.
    private(set) var googleErrorMessage: String?
    /// The name searched for, when the results are from a name search rather than an area.
    private(set) var searchedName: String?

    func search(in bounds: GeoBounds, lookbackYears: Int) async {
        await run(name: nil) { try await RestaurantSearch(lookbackYears: lookbackYears).restaurants(in: bounds) }
    }

    func search(named name: String, lookbackYears: Int) async {
        await run(name: name) { try await RestaurantSearch(lookbackYears: lookbackYears).restaurants(named: name) }
    }

    private func run(name: String?, _ search: () async throws -> (restaurants: [Restaurant], truncated: Bool)) async {
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        do {
            let found = try await search()
            searchedName = name
            restaurants = found.restaurants
            wasTruncated = found.truncated
        } catch {
            errorMessage = error.localizedDescription
            restaurants = []
            wasTruncated = false
        }
        hasSearched = true
        googleErrorMessage = nil
    }

    /// Fills in Google details for these restaurants, skipping ones already looked up.
    func loadGoogleDetails(for ids: Set<Restaurant.ID>, apiKey: String) async {
        guard !apiKey.isEmpty else { return }
        let targets = restaurants.filter { ids.contains($0.id) && $0.google == nil }
        guard !targets.isEmpty else { return }

        let error = await GooglePlaces.loadDetails(for: targets, apiKey: apiKey) { id, details in
            if let index = restaurants.firstIndex(where: { $0.id == id }) {
                restaurants[index].google = details
            }
        }
        googleErrorMessage = error.map { "Google details unavailable — \($0.localizedDescription)" }
    }
}
