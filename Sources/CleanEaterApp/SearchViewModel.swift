import Foundation

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var cuisineQuery: String = ""
    @Published var locationText: String = ""
    @Published private(set) var results: [CleanRestaurantResult] = []
    @Published private(set) var isSearching = false
    @Published var errorMessage: String?
    @Published var selection: CleanRestaurantResult.ID?
    /// Set after a `browse` when King County's map layer capped the results, so the
    /// area had more businesses than are shown.
    @Published private(set) var browseWasTruncated = false
    /// Why cuisines aren't showing, when Google Places refused the requests.
    @Published private(set) var cuisineErrorMessage: String?
    /// Restaurants whose cuisine has already been asked for since the last search.
    private var cuisineRequested: Set<String> = []

    private let geocoder = GeocodingService()
    private let placeSearch = MapKitPlaceSearchProvider()

    var selectedResult: CleanRestaurantResult? {
        results.first { $0.id == selection }
    }

    /// - Parameters mirror the persisted settings in `SettingsKey`; the view reads
    ///   `@AppStorage` and passes values in, keeping this model free of SwiftUI.
    func search(lookbackYears: Int, radiusMiles: Double) async {
        guard !cuisineQuery.trimmingCharacters(in: .whitespaces).isEmpty else {
            errorMessage = "Enter what you're looking for, e.g. \"Thai food.\""
            return
        }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        do {
            let center = try await resolveCenter()
            let service = makeComplianceSearchService(lookbackYears: lookbackYears)
            let radiusMeters = radiusMiles * 1609.34
            browseWasTruncated = false
            results = try await service.searchCleanRestaurants(query: cuisineQuery, near: center, radiusMeters: radiusMeters)
                .sorted(by: Self.resultOrdering)
            selection = nil
        } catch {
            errorMessage = Self.friendlyMessage(for: error)
            results = []
        }
    }

    /// Every active food business King County has on file inside `bounds` — for
    /// "browse this map region" rather than searching for a cuisine.
    func browse(bounds: GeoBounds, lookbackYears: Int) async {
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        do {
            let service = makeComplianceSearchService(lookbackYears: lookbackYears)
            let browseResult = try await service.browseCleanRestaurants(in: bounds)
            results = browseResult.results
            browseWasTruncated = browseResult.truncated
            cuisineRequested = []
            cuisineErrorMessage = nil
            selection = nil
        } catch {
            errorMessage = Self.friendlyMessage(for: error)
            results = []
            browseWasTruncated = false
        }
    }

    /// Fills in cuisine for the given restaurants (the ones currently shown), a few
    /// requests at a time, updating the results as answers arrive. Cached answers come
    /// back instantly; each restaurant is only asked about once per search.
    func loadCuisines(for ids: [String], apiKey: String) async {
        guard !apiKey.isEmpty else { return }
        let pending = ids.filter { !cuisineRequested.contains($0) }
        guard !pending.isEmpty else { return }
        cuisineErrorMessage = nil

        let service = GooglePlacesCuisineService(apiKey: apiKey)
        let byID = Dictionary(results.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let targets = pending.compactMap { byID[$0] }
        let maxConcurrent = 6

        await withTaskGroup(of: (String, Result<PlaceDetails, Error>).self) { group in
            var nextIndex = 0
            var stopped = false

            while nextIndex < min(maxConcurrent, targets.count) {
                let target = targets[nextIndex]
                nextIndex += 1
                group.addTask { await Self.lookUpCuisine(target, with: service) }
            }

            for await (id, outcome) in group {
                switch outcome {
                case .success(let details):
                    cuisineRequested.insert(id)
                    if let index = results.firstIndex(where: { $0.id == id }) {
                        results[index].placeDetails = details
                    }
                case .failure(let error as GooglePlacesError) where error.isAuthorizationProblem:
                    // A bad key fails every request the same way; stop asking.
                    cuisineErrorMessage = "Google details unavailable — \(error.localizedDescription)"
                    stopped = true
                    group.cancelAll()
                case .failure:
                    // Network hiccup or cancellation: left to be retried next time.
                    break
                }

                if !stopped, !Task.isCancelled, nextIndex < targets.count {
                    let target = targets[nextIndex]
                    nextIndex += 1
                    group.addTask { await Self.lookUpCuisine(target, with: service) }
                }
            }
        }
    }

    nonisolated private static func lookUpCuisine(_ target: CleanRestaurantResult, with service: GooglePlacesCuisineService) async -> (String, Result<PlaceDetails, Error>) {
        do {
            return (target.id, .success(try await service.details(for: target)))
        } catch {
            return (target.id, .failure(error))
        }
    }

    private func makeComplianceSearchService(lookbackYears: Int) -> ComplianceSearchService {
        ComplianceSearchService(
            placeSearch: placeSearch,
            inspectionService: KingCountyInspectionService(),
            lookbackYears: lookbackYears
        )
    }

    /// Clean restaurants first, then alphabetical within each group.
    private static func resultOrdering(_ lhs: CleanRestaurantResult, _ rhs: CleanRestaurantResult) -> Bool {
        if lhs.summary.isClean != rhs.summary.isClean {
            return lhs.summary.isClean && !rhs.summary.isClean
        }
        return lhs.place.name.localizedCaseInsensitiveCompare(rhs.place.name) == .orderedAscending
    }

    private func resolveCenter() async throws -> Coordinate {
        let trimmedLocation = locationText.trimmingCharacters(in: .whitespaces)
        guard !trimmedLocation.isEmpty else {
            throw SearchError.missingLocation
        }
        return try await geocoder.coordinate(for: trimmedLocation)
    }

    private enum SearchError: LocalizedError {
        case missingLocation

        var errorDescription: String? {
            switch self {
            case .missingLocation:
                return "Enter a neighborhood, city, or address to search near, e.g. \"Capitol Hill, Seattle.\""
            }
        }
    }

    private static func friendlyMessage(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        if let serviceError = error as? KingCountyInspectionServiceError {
            switch serviceError {
            case .invalidQuery:
                return "Couldn't build a search query from that input."
            case .badResponse(let statusCode):
                return "King County's inspection data service returned an error (status \(statusCode))."
            }
        }
        return "Something went wrong: \(error.localizedDescription)"
    }
}
