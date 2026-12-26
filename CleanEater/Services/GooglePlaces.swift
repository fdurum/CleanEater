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

    func details(for restaurant: Restaurant, allowNetwork: Bool = true) async throws -> GoogleDetails {
        if let cached = await GoogleDetailsCache.shared.details(for: restaurant) {
            return cached
        }
        guard allowNetwork else { throw CancellationError() }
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
        allowNetwork: Bool = true,
        receive: (Restaurant.ID, GoogleDetails) -> Void
    ) async -> GooglePlacesError? {
        let places = GooglePlaces(apiKey: apiKey)
        return await withTaskGroup(of: (Restaurant.ID, Result<GoogleDetails, Error>).self) { group in
            var pending = restaurants[...]
            func startNext() -> Bool {
                guard let restaurant = pending.popFirst() else { return false }
                group.addTask {
                    do { return (restaurant.id, .success(try await places.details(for: restaurant, allowNetwork: allowNetwork))) }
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
                case .failure(let error as GooglePlacesError) where error.stopsEverything:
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

    /// A place Google found for a cuisine or dish search, with its details.
    struct FoundPlace: Sendable {
        let coordinate: Coordinate
        let name: String
        let address: String?
        let details: GoogleDetails
    }

    /// Places Google says serve something ("pho", "thai") inside an area: up to three
    /// pages of 20, so at most 60 places and three requests.
    func places(serving query: String, in bounds: GeoBounds) async throws -> [FoundPlace] {
        var found: [FoundPlace] = []
        var pageToken: String?
        for _ in 0..<3 {
            let body = AreaSearchRequest(
                textQuery: query,
                pageSize: 20,
                pageToken: pageToken,
                locationRestriction: .init(rectangle: .init(
                    low: .init(latitude: bounds.minLatitude, longitude: bounds.minLongitude),
                    high: .init(latitude: bounds.maxLatitude, longitude: bounds.maxLongitude)
                ))
            )
            let response = try await send(body, fieldMask: Self.fieldMask + ",nextPageToken")
            for place in response.places ?? [] where place.isFoodOrDrink {
                guard let location = place.location, let name = place.displayName?.text else { continue }
                found.append(FoundPlace(
                    coordinate: Coordinate(latitude: location.latitude, longitude: location.longitude),
                    name: name,
                    address: place.formattedAddress,
                    details: details(from: place)
                ))
            }
            guard let next = response.nextPageToken, !next.isEmpty else { break }
            pageToken = next
        }
        return found
    }

    private func fetchDetails(for restaurant: Restaurant) async throws -> GoogleDetails {
        let byNameSearch = try await search("\(restaurant.publicName), \(restaurant.searchLocation)", near: restaurant)
        if let place = byNameSearch.first(where: { place in
            place.displayName.map { BusinessName.plausiblySame(kingCounty: restaurant.name, google: $0.text) } ?? false
        }) {
            return details(from: place)
        }
        if let place = try await placeGoingByAnotherName(restaurant, alreadyFound: byNameSearch) {
            return details(from: place)
        }
        return GoogleDetails(matchVersion: GoogleDetails.currentMatchVersion)
    }

    /// A restaurant whose public name differs from King County's ("Haerfest" for
    /// "FREMONT HARVEST"): the food business Google has at the same street address that
    /// isn't one of the other King County businesses there. Google's suite numbers can be
    /// wrong (it puts Doce Donut Co, King County's suite 103, in 104), so they only break ties.
    private func placeGoingByAnotherName(_ restaurant: Restaurant, alreadyFound: [SearchResponse.Place]) async throws -> SearchResponse.Place? {
        guard let street = restaurant.address?.split(separator: ",").first.map(String.init) else { return nil }
        let atAddress = try await search("restaurant at \(street), \(restaurant.city ?? "Seattle"), WA", near: restaurant)
        var seen = Set<String>()
        let candidates = (alreadyFound + atAddress).filter { place in
            place.isFoodOrDrink
                && BusinessName.sameStreet(kingCounty: restaurant.address, google: place.formattedAddress)
                && seen.insert(place.displayName?.text ?? "").inserted
        }
        guard !candidates.isEmpty else { return nil }

        let neighbours = (try? await KingCountyBusinessMap().businesses(atStreet: street))?
            .filter { $0.id != restaurant.id } ?? []
        let unclaimed = candidates.filter { place in
            guard let name = place.displayName?.text else { return false }
            return !neighbours.contains { BusinessName.plausiblySame(kingCounty: $0.name, google: name) }
        }
        if unclaimed.count == 1 { return unclaimed[0] }
        let sameSuite = unclaimed.filter {
            BusinessName.sameSuite(kingCounty: restaurant.address, google: $0.formattedAddress) == true
        }
        return sameSuite.count == 1 ? sameSuite[0] : nil
    }

    /// Up to five places for a text search, kept only if near King County's location.
    private func search(_ text: String, near restaurant: Restaurant) async throws -> [SearchResponse.Place] {
        let body = SearchRequest(
            textQuery: text,
            pageSize: 5,
            locationBias: .init(circle: .init(
                center: .init(latitude: restaurant.coordinate.latitude, longitude: restaurant.coordinate.longitude),
                radius: 500
            ))
        )
        return (try await send(body, fieldMask: Self.fieldMask).places ?? []).filter { place in
            guard let location = place.location else { return false }
            return restaurant.coordinate.distance(to: Coordinate(latitude: location.latitude, longitude: location.longitude)) <= Self.maxMatchDistance
        }
    }

    private func send(_ body: some Encodable, fieldMask: String) async throws -> SearchResponse {
        guard GoogleUsage.spend() else { throw GooglePlacesError.dailyLimitReached }
        var request = URLRequest(url: Self.endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(fieldMask, forHTTPHeaderField: "X-Goog-FieldMask")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(statusCode) else {
            let message = (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error.message
            throw GooglePlacesError(statusCode: statusCode, message: message)
        }
        return try JSONDecoder().decode(SearchResponse.self, from: data)
    }

    private func details(from place: SearchResponse.Place) -> GoogleDetails {
        GoogleDetails(
            cuisine: Self.cuisine(primaryType: place.primaryType, displayName: place.primaryTypeDisplayName?.text),
            rating: place.rating,
            ratingCount: place.userRatingCount,
            priceLevel: place.priceLevel.flatMap(Self.priceLevels.firstIndex(of:)),
            googleMapsURL: place.googleMapsUri.flatMap(URL.init(string:)),
            googleName: place.displayName?.text,
            matchVersion: GoogleDetails.currentMatchVersion
        )
    }

    /// "Thai Restaurant" or "Italian restaurant" → "Thai", "Italian"; "Coffee Shop" stays;
    /// a plain "Restaurant" → nil.
    static func cuisine(primaryType: String?, displayName: String?) -> String? {
        guard let displayName, !displayName.isEmpty, primaryType != "restaurant" else { return nil }
        let suffix = " restaurant"
        if displayName.lowercased().hasSuffix(suffix), displayName.count > suffix.count {
            return String(displayName.dropLast(suffix.count))
        }
        return displayName.prefix(1).uppercased() + displayName.dropFirst()
    }


    private struct SearchRequest: Encodable {
        let textQuery: String
        let pageSize: Int
        let locationBias: LocationBias

        struct LocationBias: Encodable { let circle: Circle }
        struct Circle: Encodable { let center: LatLng; let radius: Double }
        struct LatLng: Encodable { let latitude: Double; let longitude: Double }
    }

    private struct AreaSearchRequest: Encodable {
        let textQuery: String
        let pageSize: Int
        let pageToken: String?
        let locationRestriction: Restriction

        struct Restriction: Encodable { let rectangle: Rectangle }
        struct Rectangle: Encodable { let low: SearchRequest.LatLng; let high: SearchRequest.LatLng }
    }

    private struct SearchResponse: Decodable {
        let places: [Place]?
        let nextPageToken: String?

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

    /// The key is missing, wrong or not allowed to use Places, or a daily limit is
    /// reached: retrying won't help.
    var stopsEverything: Bool { [400, 401, 403, 429].contains(statusCode) }

    static let dailyLimitReached = GooglePlacesError(
        statusCode: 429,
        message: "CleanEater stopped at its limit of \(GoogleUsage.dailyLimit) Google requests today"
    )
}

/// Counts Google requests per day and refuses any past a hard limit, so a bug or a
/// zoomed-out map can never run up a large bill.
enum GoogleUsage {
    static let dailyLimit = 300
    private static let lock = NSLock()
    private static let dayKey = "googleUsageDay"
    private static let countKey = "googleUsageCount"

    /// Requests made today.
    static var today: Int {
        lock.withLock {
            UserDefaults.standard.string(forKey: dayKey) == currentDay ? UserDefaults.standard.integer(forKey: countKey) : 0
        }
    }

    /// Counts one request, or returns false if today's limit is reached.
    static func spend() -> Bool {
        lock.withLock {
            let defaults = UserDefaults.standard
            let day = currentDay
            var count = defaults.string(forKey: dayKey) == day ? defaults.integer(forKey: countKey) : 0
            guard count < dailyLimit else { return false }
            count += 1
            defaults.set(day, forKey: dayKey)
            defaults.set(count, forKey: countKey)
            return true
        }
    }

    private static var currentDay: String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }
}

/// Google answers on disk, keyed by King County business ID.
actor GoogleDetailsCache {
    static let shared = GoogleDetailsCache()
    static let maxAge: TimeInterval = 30 * 24 * 60 * 60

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

    struct SavedAnswer: Identifiable, Sendable {
        let id: String
        let details: GoogleDetails
        let fetched: Date
        var expires: Date { fetched.addingTimeInterval(GoogleDetailsCache.maxAge) }
    }

    /// Every saved answer that hasn't expired, newest first.
    func allAnswers() -> [SavedAnswer] {
        entries
            .filter { $0.value.fetched.timeIntervalSinceNow > -Self.maxAge }
            .map { SavedAnswer(id: $0.key, details: $0.value.details, fetched: $0.value.fetched) }
            .sorted { $0.fetched > $1.fetched }
    }

    func details(for restaurant: Restaurant) -> GoogleDetails? {
        guard let entry = entries[restaurant.id], entry.fetched.timeIntervalSinceNow > -Self.maxAge else { return nil }
        // Answers saved before the current checks: ask again if there's too little to
        // check, or if they're for a different place, such as the building a restaurant is in.
        if entry.details.isFromOlderRules {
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
