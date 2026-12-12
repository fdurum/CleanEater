import Foundation

struct Coordinate: Hashable, Codable, Sendable {
    let latitude: Double
    let longitude: Double

    /// Meters, using an equirectangular approximation — accurate to well under a
    /// meter at neighborhood distances.
    func distance(to other: Coordinate) -> Double {
        let earthRadius = 6_371_000.0
        let meanLatitude = (latitude + other.latitude) / 2 * .pi / 180
        let dx = (other.longitude - longitude) * .pi / 180 * cos(meanLatitude)
        let dy = (other.latitude - latitude) * .pi / 180
        return earthRadius * (dx * dx + dy * dy).squareRoot()
    }
}

/// A latitude/longitude rectangle, e.g. the visible map area.
struct GeoBounds: Hashable, Sendable {
    let minLatitude: Double
    let minLongitude: Double
    let maxLatitude: Double
    let maxLongitude: Double
}

extension GeoBounds {
    func contains(_ coordinate: Coordinate) -> Bool {
        (minLatitude...maxLatitude).contains(coordinate.latitude)
            && (minLongitude...maxLongitude).contains(coordinate.longitude)
    }
}

extension GeoBounds {
    /// Roughly King County, for searches that cover all of it.
    static let kingCounty = GeoBounds(minLatitude: 47.08, minLongitude: -122.54, maxLatitude: 47.78, maxLongitude: -121.06)
}
