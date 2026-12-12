import Foundation

/// What Google Places knows about a restaurant that King County doesn't.
public struct PlaceDetails: Codable, Hashable, Sendable {
    public var cuisine: String?
    /// Average Google user rating, 1.0–5.0.
    public var rating: Double?
    public var ratingCount: Int?
    /// 0 (free) to 4 (very expensive).
    public var priceLevel: Int?
    /// The place's own Google Maps page (rating, reviews, photos).
    public var googleMapsURL: URL?
    /// The name the place goes by publicly, per Google.
    public var googleName: String?

    public init(cuisine: String? = nil, rating: Double? = nil, ratingCount: Int? = nil, priceLevel: Int? = nil, googleMapsURL: URL? = nil, googleName: String? = nil) {
        self.googleName = googleName
        self.cuisine = cuisine
        self.rating = rating
        self.ratingCount = ratingCount
        self.priceLevel = priceLevel
        self.googleMapsURL = googleMapsURL
    }
}

/// Looks up a restaurant's cuisine, rating and price level with Google's Places API
/// (New): one Text Search request per restaurant ("name, address"), reading Google's
/// `primaryType` / `primaryTypeDisplayName` (e.g. `thai_restaurant` / "Thai
/// Restaurant"), `rating`, `userRatingCount` and `priceLevel`.
///
/// Answers, including "nothing found", are cached on disk for 30 days, which is as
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

    public func details(for result: CleanRestaurantResult) async throws -> PlaceDetails {
        if let cached = await PlaceDetailsCache.shared.lookup(result.id) {
            return cached.details
        }
        let details = try await fetchDetails(for: result.place)
        await PlaceDetailsCache.shared.store(details, for: result.id)
        return details
    }

    private func fetchDetails(for place: PlaceCandidate) async throws -> PlaceDetails {
        let textQuery = [GoogleMapsLink.cleanedName(place.name), place.streetAddress, place.city, "WA"]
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
        request.setValue("places.primaryType,places.primaryTypeDisplayName,places.location,places.rating,places.userRatingCount,places.priceLevel,places.googleMapsUri,places.displayName", forHTTPHeaderField: "X-Goog-FieldMask")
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
        else { return PlaceDetails() }
        return PlaceDetails(
            cuisine: Self.label(primaryType: match.primaryType, displayName: match.primaryTypeDisplayName?.text),
            rating: match.rating,
            ratingCount: match.userRatingCount,
            priceLevel: match.priceLevel.flatMap(Self.priceLevels.firstIndex(of:)),
            googleMapsURL: match.googleMapsUri.flatMap(URL.init(string:)),
            googleName: match.displayName?.text
        )
    }

    /// Google's price level names, in order of their numeric level.
    private static let priceLevels = [
        "PRICE_LEVEL_FREE",
        "PRICE_LEVEL_INEXPENSIVE",
        "PRICE_LEVEL_MODERATE",
        "PRICE_LEVEL_EXPENSIVE",
        "PRICE_LEVEL_VERY_EXPENSIVE",
    ]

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
            let rating: Double?
            let userRatingCount: Int?
            let priceLevel: String?
            let googleMapsUri: String?
            let displayName: LocalizedText?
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

/// On-disk cache of Google answers keyed by King County business ID.
actor PlaceDetailsCache {
    static let shared = PlaceDetailsCache()
    private static let maxAge: TimeInterval = 30 * 24 * 60 * 60

    struct Entry: Codable {
        let details: PlaceDetails
        let fetched: Date
    }

    private var entries: [String: Entry]
    private let fileURL: URL?

    private init() {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CleanEater", isDirectory: true)
        fileURL = directory?.appendingPathComponent("place-details-cache.json")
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

    func store(_ details: PlaceDetails, for id: String) {
        entries[id] = Entry(details: details, fetched: Date())
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
