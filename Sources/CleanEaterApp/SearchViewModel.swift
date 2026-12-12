import Foundation

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var cuisineQuery: String = ""
    @Published var locationText: String = ""
    @Published private(set) var results: [CleanRestaurantResult] = []
    @Published private(set) var isSearching = false
    @Published var errorMessage: String?
    @Published var selection: CleanRestaurantResult.ID?
    /// Set after a `browse`: how many businesses King County actually had on file in
    /// the sampled zip codes, before capping/geocoding trimmed it down to `results`.
    @Published private(set) var browseTotalMatchCount: Int?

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
            browseTotalMatchCount = nil
            results = try await service.searchCleanRestaurants(query: cuisineQuery, near: center, radiusMeters: radiusMeters)
                .sorted(by: Self.resultOrdering)
            selection = nil
        } catch {
            errorMessage = Self.friendlyMessage(for: error)
            results = []
        }
    }

    /// Every food establishment King County has on file in whatever zip codes
    /// `sampleCoordinates` (typically a map region's center + corners) fall in —
    /// independent of any typed query, for "browse this map region" rather than
    /// searching for a cuisine. Queries King County directly rather than going
    /// through MapKit, so results aren't limited by Apple's point-of-interest index.
    func browse(sampleCoordinates: [Coordinate], lookbackYears: Int) async {
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }

        do {
            let zipCodes = await resolveZipCodes(for: sampleCoordinates)
            guard !zipCodes.isEmpty else {
                throw SearchError.noZipCodeInView
            }
            let service = makeComplianceSearchService(lookbackYears: lookbackYears)
            let browseResult = try await service.browseCleanRestaurants(zipCodes: zipCodes)
            results = browseResult.results
            browseTotalMatchCount = browseResult.totalMatched
            selection = nil
        } catch {
            errorMessage = Self.friendlyMessage(for: error)
            results = []
            browseTotalMatchCount = nil
        }
    }

    private func resolveZipCodes(for coordinates: [Coordinate]) async -> [String] {
        var zipCodes: Set<String> = []
        for coordinate in coordinates {
            if let zipCode = await geocoder.postalCode(at: coordinate) {
                zipCodes.insert(zipCode)
            }
        }
        return Array(zipCodes)
    }

    private func makeComplianceSearchService(lookbackYears: Int) -> ComplianceSearchService {
        ComplianceSearchService(
            placeSearch: placeSearch,
            inspectionService: KingCountyInspectionService(),
            geocoder: geocoder,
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
        case noZipCodeInView

        var errorDescription: String? {
            switch self {
            case .missingLocation:
                return "Enter a neighborhood, city, or address to search near, e.g. \"Capitol Hill, Seattle.\""
            case .noZipCodeInView:
                return "Couldn't determine a zip code for this area. Try panning to a different spot."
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
