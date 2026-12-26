import Foundation
import MapKit
import Security

/// `@AppStorage` keys shared between views.
enum SettingsKey {
    static let lookbackYears = "lookbackYears"
    /// Changes whenever the Google Places key is saved; the key itself is in the Keychain.
    static let googlePlacesKeyRevision = "googlePlacesKeyRevision"
    /// What the window shows: the searched area or the pinned restaurants.
    static let source = "source"
    /// Whether the app may send requests to Google. Off, only saved answers are shown.
    static let googleLookups = "googleLookups"
}

/// What the window shows, chosen in the sidebar: what's in the visible map area, all of
/// King County, or the pins. The toolbar chooses map or list.
enum RestaurantSource: String, CaseIterable, Identifiable {
    case area, county, pinned

    var id: Self { self }
}

enum SettingsDefault {
    static let lookbackYears = 2
}

/// Where the map was last left, so it reopens there.
enum SavedMapRegion {
    private static let key = "lastMapRegion"

    static func load() -> MKCoordinateRegion? {
        guard let values = UserDefaults.standard.array(forKey: key) as? [Double], values.count == 4 else { return nil }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: values[0], longitude: values[1]),
            span: MKCoordinateSpan(latitudeDelta: values[2], longitudeDelta: values[3])
        )
    }

    static func save(_ region: MKCoordinateRegion) {
        UserDefaults.standard.set(
            [region.center.latitude, region.center.longitude, region.span.latitudeDelta, region.span.longitudeDelta],
            forKey: key
        )
    }
}

/// The Google Places API key, kept in the Keychain rather than preferences.
enum GooglePlacesKey {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "CleanEater.GooglePlaces",
        kSecAttrAccount as String: "apiKey",
    ]

    static func load() -> String {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(query as CFDictionary)
        if !trimmed.isEmpty {
            var attributes = query
            attributes[kSecValueData as String] = Data(trimmed.utf8)
            SecItemAdd(attributes as CFDictionary, nil)
        }
        UserDefaults.standard.set(UUID().uuidString, forKey: SettingsKey.googlePlacesKeyRevision)
    }
}

extension Coordinate {
    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

extension MKCoordinateRegion {
    var bounds: GeoBounds {
        GeoBounds(
            minLatitude: center.latitude - span.latitudeDelta / 2,
            minLongitude: center.longitude - span.longitudeDelta / 2,
            maxLatitude: center.latitude + span.latitudeDelta / 2,
            maxLongitude: center.longitude + span.longitudeDelta / 2
        )
    }

    /// Downtown Seattle, for the first launch.
    static let seattle = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 47.6062, longitude: -122.3321),
        span: MKCoordinateSpan(latitudeDelta: 0.06, longitudeDelta: 0.09)
    )
}
