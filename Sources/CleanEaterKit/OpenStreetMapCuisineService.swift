import Foundation

/// Looks up cuisine for King County businesses using OpenStreetMap's `cuisine` tag,
/// fetched for a map area in one Overpass API request.
///
/// King County records no cuisine at all, so each King County business is matched to
/// the nearest OSM place with a similar name. OSM coverage is volunteer-maintained:
/// many places will simply have no cuisine.
public final class OpenStreetMapCuisineService: @unchecked Sendable {
    private static let endpoint = URL(string: "https://overpass-api.de/api/interpreter")!
    /// How far an OSM place may be from King County's point and still count as the same business.
    private static let maxMatchDistanceMeters = 75.0
    private static let minNameSimilarity = 0.5

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    struct Place {
        let name: String
        let cuisine: String
        let coordinate: Coordinate
    }

    /// - Returns: Cuisine labels (e.g. "Thai, Vietnamese") keyed by King County business ID.
    public func cuisines(for businesses: [KingCountyBusinessPoint], in bounds: GeoBounds) async throws -> [String: String] {
        let places = try await fetchPlaces(in: bounds)
        guard !places.isEmpty else { return [:] }

        var result: [String: String] = [:]
        for business in businesses {
            var best: (score: Double, place: Place)?
            for place in places where Self.distanceMeters(business.coordinate, place.coordinate) <= Self.maxMatchDistanceMeters {
                let score = RestaurantMatcher.nameSimilarity(business.name, place.name)
                if score >= Self.minNameSimilarity, score > (best?.score ?? 0) {
                    best = (score, place)
                }
            }
            if let best {
                result[business.businessID] = Self.formatted(best.place.cuisine)
            }
        }
        return result
    }

    func fetchPlaces(in bounds: GeoBounds) async throws -> [Place] {
        let bbox = "\(bounds.minLatitude),\(bounds.minLongitude),\(bounds.maxLatitude),\(bounds.maxLongitude)"
        let query = """
        [out:json][timeout:15];
        (node["cuisine"]["name"](\(bbox));way["cuisine"]["name"](\(bbox)););
        out center tags;
        """

        var request = URLRequest(url: Self.endpoint, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = [URLQueryItem(name: "data", value: query)]
        request.httpBody = body.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
            .data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }

        let decoded = try JSONDecoder().decode(OverpassResponse.self, from: data)
        return decoded.elements.compactMap { element in
            guard let name = element.tags?["name"], let cuisine = element.tags?["cuisine"] else { return nil }
            let lat = element.lat ?? element.center?.lat
            let lon = element.lon ?? element.center?.lon
            guard let lat, let lon else { return nil }
            return Place(name: name, cuisine: cuisine, coordinate: Coordinate(latitude: lat, longitude: lon))
        }
    }

    /// `"thai;vietnamese"` → `"Thai, Vietnamese"`, `"coffee_shop"` → `"Coffee Shop"`.
    static func formatted(_ tag: String) -> String {
        tag.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: " ").capitalized }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// Equirectangular approximation — accurate to well under a meter at these distances.
    static func distanceMeters(_ a: Coordinate, _ b: Coordinate) -> Double {
        let earthRadius = 6_371_000.0
        let meanLat = (a.latitude + b.latitude) / 2 * .pi / 180
        let dx = (b.longitude - a.longitude) * .pi / 180 * cos(meanLat)
        let dy = (b.latitude - a.latitude) * .pi / 180
        return earthRadius * (dx * dx + dy * dy).squareRoot()
    }

    private struct OverpassResponse: Decodable {
        let elements: [Element]

        struct Element: Decodable {
            let lat: Double?
            let lon: Double?
            let center: Center?
            let tags: [String: String]?
        }

        struct Center: Decodable {
            let lat: Double
            let lon: Double
        }
    }
}
