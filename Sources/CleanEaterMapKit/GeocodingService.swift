#if canImport(CoreLocation)
import CoreLocation

/// Turns a free-text location ("Capitol Hill, Seattle") into a coordinate, so the
/// "where" field in the UI doesn't require the user to grant location access. Also
/// works the other way (coordinate -> zip code), for figuring out which King County
/// zip codes a map region covers.
public struct GeocodingService: AddressGeocoding {
    private let geocoder = CLGeocoder()

    public init() {}

    public enum GeocodingError: Error {
        case noResults
    }

    public func coordinate(for locationText: String) async throws -> Coordinate {
        let placemarks = try await geocoder.geocodeAddressString(locationText)
        guard let coordinate = placemarks.first?.location?.coordinate else {
            throw GeocodingError.noResults
        }
        return Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// The US zip code containing `coordinate`, or `nil` if Apple's reverse geocoder
    /// doesn't have one (open water, outside the US, etc.) rather than throwing —
    /// callers sampling several points expect some of them to come back empty.
    public func postalCode(at coordinate: Coordinate) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let placemarks = try? await geocoder.reverseGeocodeLocation(location) else {
            return nil
        }
        return placemarks.first?.postalCode
    }
}
#endif
