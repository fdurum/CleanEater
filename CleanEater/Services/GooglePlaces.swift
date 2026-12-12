import Foundation

/// Google Places API (New): one Text Search request per restaurant ("name, address"),
/// for its cuisine, rating, price level, public name and Google Maps link.
///
/// Every field requested here is in Google's top billing tier because of rating and
/// price, so adding more fields from that tier doesn't change the cost. Answers,
/// including "nothing found", are cached for 30 days — as long as Google's terms allow.
struct GooglePlaces: Sendable {
    private static let endpoint = URL(string: "https://places.googleapis.com/v1/places:searchText")!
    private static let fieldMask = [
        "places.location", "places.displayName", "places.primaryType", "places.primaryTypeDisplayName",
        "places.rating", "places.userRatingCount", "places.priceLevel", "places.googleMapsUri",
        "places.types", "places.formattedAddress",
    ].joined(separator: ",")
    /// Google's pin must be this close to King County's to count as the same place.
    private static let maxMatchDistance = 150.0
    /// Google's names, in order of their numeric level.
    private static let priceLevels = [
        "PRICE_LEVEL_FREE", "PRICE_LEVEL_INEXPENSIVE", "PRICE_LEVEL_MODERATE",
        "PRICE_LEVEL_EXPENSIVE", "PRICE_LEVEL_VERY_EXPENSIVE",
    ]

    let apiKey: String
    var session: URLSession = .shared

    func details(for restaurant: Restaurant) async throws -> GoogleDetails {
        if let cached = await GoogleDetailsCache.shared.details(for: restaurant) {
            return cached
        }
        let details = try await fetchDetails(for: restaurant)
        await GoogleDetailsCache.shared.store(details, for: restaurant.id)
        return details
    }

    /// Looks up several restaurants, at most six requests at a time, handing each answer
    /// to `receive` as it arrives. Requests that fail are skipped, to be retried later;
    /// a rejected key stops everything and is returned.
    @MainActor
    static func loadDetails(
        for restaurants: [Restaurant],
        apiKey: String,
        receive: (Restaurant.ID, GoogleDetails) -> Void
    ) async -> GooglePlacesError? {
        let places = GooglePlaces(apiKey: apiKey)
        return await withTaskGroup(of: (Restaurant.ID, Result<GoogleDetails, Error>).self) { group in
            var pending = restaurants[...]
            func startNext() -> Bool {
                guard let restaurant = pending.popFirst() else { return false }
                group.addTask {
                    do { return (restaurant.id, .success(try await places.details(for: restaurant))) }
                    catch { return (restaurant.id, .failure(error)) }
                }
                return true
            }
            for _ in 0..<6 {
                if !startNext() { break }
            }

            while let (id, outcome) = await group.next() {
                switch outcome {
                case .success(let details):
                    receive(id, details)
                case .failure(let error as GooglePlacesError) where error.isKeyProblem:
                    group.cancelAll()
                    return error
                case .failure:
                    break
                }
                if !Task.isCancelled { _ = startNext() }
            }
            return nil
        }
    }

    private func fetchDetails(for restaurant: Restaurant) async throws -> GoogleDetails {
        let body = SearchRequest(
            textQuery: "\(restaurant.publicName), \(restaurant.searchLocation)",
            // A few candidates, since the top answer can be the building rather than the restaurant.
            pageSize: 5,
            locationBias: .init(circle: .init(
                center: .init(latitude: restaurant.coordinate.latitude, longitude: restaurant.coordinate.longitude),
                radius: 500
            ))
        )
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(Self.fieldMask, forHTTPHeaderField: "X-Goog-FieldMask")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(statusCode) else {
            let message = (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error.message
            throw GooglePlacesError(statusCode: statusCode, message: message)
        }

        let nearby = (try JSONDecoder().decode(SearchResponse.self, from: data).places ?? []).filter { place in
            guard let location = place.location else { return false }
            return restaurant.coordinate.distance(to: Coordinate(latitude: location.latitude, longitude: location.longitude)) <= Self.maxMatchDistance
        }
        // Best: a name that matches King County's. Otherwise a food business at the same
        // street address and suite, for restaurants that go by another name than King
        // County's ("Haerfest" for "FREMONT HARVEST"). Not the building itself.
        let byName = nearby.first { place in
            place.displayName.map { BusinessName.plausiblySame(kingCounty: restaurant.name, google: $0.text) } ?? false
        }
        let byAddress = nearby.first { place in
            place.isFoodOrDrink && BusinessName.sameStreetAddress(kingCounty: restaurant.address, google: place.formattedAddress)
        }
        guard let place = byName ?? byAddress else {
            return GoogleDetails(matchVersion: GoogleDetails.currentMatchVersion)
        }

        return GoogleDetails(
            cuisine: Self.cuisine(primaryType: place.primaryType, displayName: place.primaryTypeDisplayName?.text),
            rating: place.rating,
            ratingCount: place.userRatingCount,
            priceLevel: place.priceLevel.flatMap(Self.priceLevels.firstIndex(of:)),
            googleMapsURL: place.googleMapsUri.flatMap(URL.init(string:)),
            googleName: place.displayName?.text,
            matchVersion: GoogleDetails.currentMatchVersion
        )
    }

    /// "Thai Restaurant" → "Thai"; "Coffee Shop" stays; a plain "Restaurant" → nil.
    static func cuisine(primaryType: String?, displayName: String?) -> String? {
        guard let displayName, !displayName.isEmpty, primaryType != "restaurant" else { return nil }
        let suffix = " Restaurant"
        if displayName.hasSuffix(suffix), displayName.count > suffix.count {
            return String(displayName.dropLast(suffix.count))
        }
        return displayName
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
            let location: LatLng?
            let displayName: LocalizedText?
            let primaryType: String?
            let primaryTypeDisplayName: LocalizedText?
            let rating: Double?
            let userRatingCount: Int?
            let priceLevel: String?
            let googleMapsUri: String?
            let types: [String]?
            let formattedAddress: String?

            /// A restaurant, café, bar, bakery, grocery and the like; not, say, the
            /// apartment building a restaurant is in.
            var isFoodOrDrink: Bool {
                if primaryType?.hasSuffix("_restaurant") == true { return true }
                return !Set(types ?? []).isDisjoint(with: Self.foodTypes)
            }

            private static let foodTypes: Set<String> = [
                "restaurant", "food", "cafe", "coffee_shop", "bar", "pub", "wine_bar", "bakery",
                "meal_takeaway", "meal_delivery", "ice_cream_shop", "dessert_shop", "deli",
                "sandwich_shop", "food_court", "brewery", "winery", "catering_service",
                "grocery_store", "supermarket", "convenience_store", "food_store", "liquor_store",
            ]
        }
        struct LocalizedText: Decodable { let text: String }
        struct LatLng: Decodable { let latitude: Double; let longitude: Double }
    }

    private struct ErrorResponse: Decodable {
        let error: Body
        struct Body: Decodable { let message: String }
    }
}

struct GooglePlacesError: LocalizedError {
    let statusCode: Int
    let message: String?

    var errorDescription: String? {
        "Google Places error \(statusCode)" + (message.map { ": \($0)" } ?? "")
    }

    /// The key is missing, wrong, or not allowed to use Places — retrying won't help.
    var isKeyProblem: Bool { [400, 401, 403].contains(statusCode) }
}

/// Google answers on disk, keyed by King County business ID.
actor GoogleDetailsCache {
    static let shared = GoogleDetailsCache()
    private static let maxAge: TimeInterval = 30 * 24 * 60 * 60

    private struct Entry: Codable {
        let details: GoogleDetails
        let fetched: Date
    }

    private var entries: [String: Entry] = [:]
    private let fileURL: URL?

    private init() {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CleanEater", isDirectory: true)
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        fileURL = directory?.appendingPathComponent("place-details-cache.json")
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = saved.filter { $0.value.fetched.timeIntervalSinceNow > -Self.maxAge }
        }
    }

    func details(for restaurant: Restaurant) -> GoogleDetails? {
        guard let entry = entries[restaurant.id], entry.fetched.timeIntervalSinceNow > -Self.maxAge else { return nil }
        // Answers saved before the current checks: ask again if there's too little to
        // check, or if they're for a different place, such as the building a restaurant is in.
        if entry.details.matchVersion == nil {
            if entry.details.needsRecheck { return nil }
            if let name = entry.details.googleName, !BusinessName.plausiblySame(kingCounty: restaurant.name, google: name) {
                return nil
            }
        }
        return entry.details
    }

    func store(_ details: GoogleDetails, for id: String) {
        entries[id] = Entry(details: details, fetched: Date())
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
