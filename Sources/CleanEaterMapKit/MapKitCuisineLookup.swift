import Foundation
import MapKit

/// Supplies cuisine labels for King County businesses, keyed by business ID.
/// Best-effort: an empty result just means no cuisine is shown.
public protocol CuisineLookup: Sendable {
    func cuisines(for businesses: [KingCountyBusinessPoint], in bounds: GeoBounds) async -> [String: String]
}

/// Finds cuisine with Apple Maps. Apple doesn't expose a cuisine field, but its search
/// understands cuisine queries, so this runs one search per cuisine over the map area
/// ("Thai restaurant", "Pizza", ...) and labels each King County business with the
/// cuisines whose search returned it (matched by distance and name).
public struct MapKitCuisineLookup: CuisineLookup {
    /// Label shown in the app, and the query sent to Apple Maps.
    private static let cuisines: [(label: String, query: String)] = [
        ("Thai", "Thai restaurant"),
        ("Vietnamese", "Vietnamese restaurant"),
        ("Chinese", "Chinese restaurant"),
        ("Japanese", "Japanese restaurant"),
        ("Korean", "Korean restaurant"),
        ("Indian", "Indian restaurant"),
        ("Mexican", "Mexican restaurant"),
        ("Italian", "Italian restaurant"),
        ("Pizza", "Pizza"),
        ("Burgers", "Burgers"),
        ("Mediterranean", "Mediterranean restaurant"),
        ("Ethiopian", "Ethiopian restaurant"),
        ("Seafood", "Seafood restaurant"),
        ("American", "American restaurant"),
        ("Coffee", "Coffee shop"),
        ("Bakery", "Bakery"),
    ]

    /// King County's point and Apple's pin for the same business can sit a little apart.
    private static let maxMatchDistanceMeters = 120.0
    private static let minNameSimilarity = 0.5
    /// A place returned by many different cuisine searches is Apple padding out sparse
    /// results with whatever's nearby, not a real cuisine signal.
    private static let maxLabelsPerPlace = 2

    public init() {}

    public func cuisines(for businesses: [KingCountyBusinessPoint], in bounds: GeoBounds) async -> [String: String] {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: (bounds.minLatitude + bounds.maxLatitude) / 2,
                longitude: (bounds.minLongitude + bounds.maxLongitude) / 2
            ),
            span: MKCoordinateSpan(
                latitudeDelta: bounds.maxLatitude - bounds.minLatitude,
                longitudeDelta: bounds.maxLongitude - bounds.minLongitude
            )
        )

        // Every search at once; a failed or throttled one just contributes nothing.
        let hits = await withTaskGroup(of: [(index: Int, name: String, coordinate: Coordinate)].self) { group in
            for (index, cuisine) in Self.cuisines.enumerated() {
                group.addTask {
                    let request = MKLocalSearch.Request()
                    request.naturalLanguageQuery = cuisine.query
                    request.region = region
                    request.resultTypes = .pointOfInterest
                    guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
                    return response.mapItems.compactMap { item -> (index: Int, name: String, coordinate: Coordinate)? in
                        guard let name = item.name else { return nil }
                        let c = item.placemark.coordinate
                        return (index: index, name: name, coordinate: Coordinate(latitude: c.latitude, longitude: c.longitude))
                    }
                }
            }
            var all: [(index: Int, name: String, coordinate: Coordinate)] = []
            for await batch in group { all.append(contentsOf: batch) }
            return all
        }
        guard !hits.isEmpty else { return [:] }

        var cuisineIndexes: [String: Set<Int>] = [:]
        for business in businesses {
            for hit in hits
            where Self.distanceMeters(business.coordinate, hit.coordinate) <= Self.maxMatchDistanceMeters
                && RestaurantMatcher.nameSimilarity(business.name, hit.name) >= Self.minNameSimilarity {
                cuisineIndexes[business.businessID, default: []].insert(hit.index)
            }
        }

        return cuisineIndexes.compactMapValues { indexes in
            guard indexes.count <= Self.maxLabelsPerPlace else { return nil }
            return indexes.sorted().map { Self.cuisines[$0].label }.joined(separator: ", ")
        }
    }

    /// Equirectangular approximation — accurate to well under a meter at these distances.
    static func distanceMeters(_ a: Coordinate, _ b: Coordinate) -> Double {
        let earthRadius = 6_371_000.0
        let meanLat = (a.latitude + b.latitude) / 2 * .pi / 180
        let dx = (b.longitude - a.longitude) * .pi / 180 * cos(meanLat)
        let dy = (b.latitude - a.latitude) * .pi / 180
        return earthRadius * (dx * dx + dy * dy).squareRoot()
    }
}
