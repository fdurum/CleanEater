import Foundation

/// Looks up a restaurant's cuisine with Google's Places API (New): one Text Search
/// request per restaurant ("name, address"), reading Google's `primaryType` /
/// `primaryTypeDisplayName` (e.g. `thai_restaurant` / "Thai Restaurant").
///
/// Answers, including "no cuisine found", are cached on disk for 30 days, which is as
/// long as Google's terms allow Places content to be kept.
public struct GooglePlacesCuisineService: Sendable {
    private static let endpoint = URL(string: "https://places.googleapis.com/v1/places:searchText")!
    /// Google's pin must be this close to King County's point to count as the same place.
    private static let maxMatchDistanceMeters = 150.0

    private let apiKey: String
    private let session: URLSession

    public init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    /// - Returns: A label like "Thai", or nil when Google has no specific cuisine.
    public func cuisine(for result: CleanRestaurantResult) async throws -> String? {
        if let cached = await CuisineCache.shared.lookup(result.id) {
            return cached.cuisine
        }
        let cuisine = try await fetchCuisine(for: result.place)
        await CuisineCache.shared.store(cuisine, for: result.id)
        return cuisine
    }

    private func fetchCuisine(for place: PlaceCandidate) async throws -> String? {
        let textQuery = [YelpLink.cleanedName(place.name), place.streetAddress, place.city, "WA"]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        let body = SearchRequest(
            textQuery: textQuery,
            pageSize: 1,
            locationBias: .init(circle: .init(
                center: .init(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude),
                radius: 500
            ))
        )

        var request = URLRequest(url: Self.endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue("places.primaryType,places.primaryTypeDisplayName,places.location", forHTTPHeaderField: "X-Goog-FieldMask")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let message = (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error.message
            throw GooglePlacesError(statusCode: http.statusCode, message: message)
        }

        let decoded = try JSONDecoder().decode(SearchResponse.self, from: data)
        guard let match = decoded.places?.first,
              let location = match.location,
              Self.distanceMeters(place.coordinate, Coordinate(latitude: location.latitude, longitude: location.longitude)) <= Self.maxMatchDistanceMeters
        else { return nil }
        return Self.label(primaryType: match.primaryType, displayName: match.primaryTypeDisplayName?.text)
    }

    /// "Thai Restaurant" → "Thai"; "Coffee Shop" stays; a plain "Restaurant" → nil.
    static func label(primaryType: String?, displayName: String?) -> String? {
        guard let displayName, !displayName.isEmpty, primaryType != "restaurant" else { return nil }
        let suffix = " Restaurant"
        if displayName.hasSuffix(suffix), displayName.count > suffix.count {
            return String(displayName.dropLast(suffix.count))
        }
        return displayName
    }

    /// Equirectangular approximation — accurate to well under a meter at these distances.
    static func distanceMeters(_ a: Coordinate, _ b: Coordinate) -> Double {
        let earthRadius = 6_371_000.0
        let meanLat = (a.latitude + b.latitude) / 2 * .pi / 180
        let dx = (b.longitude - a.longitude) * .pi / 180 * cos(meanLat)
        let dy = (b.latitude - a.latitude) * .pi / 180
        return earthRadius * (dx * dx + dy * dy).squareRoot()
    }

    private struct SearchRequest: Encodable {
        let textQuery: String
        let pageSize: Int
        let locationBias: LocationBias

        struct LocationBias: Encodable { let circle: Circle }
        struct Circle: Encodable { let center: LatLng; let radius: Double }
        struct LatLng: Encodable { let latitude: Double; let longitude: Double }
    }

    private struct SearchResponse: Decodable {
        let places: [Place]?

        struct Place: Decodable {
            let primaryType: String?
            let primaryTypeDisplayName: LocalizedText?
            let location: LatLng?
        }
        struct LocalizedText: Decodable { let text: String }
        struct LatLng: Decodable { let latitude: Double; let longitude: Double }
    }

    private struct ErrorResponse: Decodable {
        let error: Body
        struct Body: Decodable { let message: String }
    }
}

public struct GooglePlacesError: LocalizedError {
    public let statusCode: Int
    public let message: String?

    public var errorDescription: String? {
        "Google Places error \(statusCode)" + (message.map { ": \($0)" } ?? "")
    }

    /// The key is missing, wrong, or not allowed to use Places — retrying won't help.
    public var isAuthorizationProblem: Bool { statusCode == 400 || statusCode == 401 || statusCode == 403 }
}

/// On-disk cache of cuisine answers keyed by King County business ID.
actor CuisineCache {
    static let shared = CuisineCache()
    private static let maxAge: TimeInterval = 30 * 24 * 60 * 60

    struct Entry: Codable {
        let cuisine: String?
        let fetched: Date
    }

    private var entries: [String: Entry]
    private let fileURL: URL?

    private init() {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CleanEater", isDirectory: true)
        fileURL = directory?.appendingPathComponent("cuisine-cache.json")
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            let cutoff = Date().addingTimeInterval(-Self.maxAge)
            entries = saved.filter { $0.value.fetched > cutoff }
        } else {
            entries = [:]
        }
    }

    func lookup(_ id: String) -> Entry? {
        guard let entry = entries[id], entry.fetched > Date().addingTimeInterval(-Self.maxAge) else { return nil }
        return entry
    }

    func store(_ cuisine: String?, for id: String) {
        entries[id] = Entry(cuisine: cuisine, fetched: Date())
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
