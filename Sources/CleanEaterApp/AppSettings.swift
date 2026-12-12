import Foundation
import MapKit
import Security

/// `@AppStorage` key names, shared between `ContentView` and `SettingsView` so both
/// read/write the same `UserDefaults` entries without risking a typo'd string.
///
/// (Deliberately not an `ObservableObject` wrapping `@AppStorage` properties: that
/// combination doesn't reliably publish changes to SwiftUI. Each view declares its
/// own `@AppStorage` bindings using these keys instead.)
enum SettingsKey {
    static let lookbackYears = "lookbackYears"
    static let searchRadiusMiles = "searchRadiusMiles"
    static let showAllResults = "showAllResults"
    /// Which risk categories to show, stored as their digits, e.g. "13".
    static let riskCategories = "riskCategories"
    /// Hide businesses whose inspection history starts partway through the lookback window.
    static let requireFullHistory = "requireFullHistory"
    /// Minimum Google rating to show; 0 means any.
    static let minimumRating = "minimumRating"
    /// Which Google price levels to show, stored as digits 1–4, e.g. "12".
    static let priceLevels = "priceLevels"
    /// The map shows only pinned restaurants.
    static let mapPinnedOnly = "mapPinnedOnly"
    /// Changes whenever the Google Places key is saved (the key itself is in the Keychain).
    static let googlePlacesKeyRevision = "googlePlacesKeyRevision"
}

enum SettingsDefault {
    static let lookbackYears = 2
    static let searchRadiusMiles = 3.0
    static let showAllResults = false
    static let riskCategories = "123"
    static let requireFullHistory = true
    static let minimumRating = 0.0
    static let priceLevels = "1234"
}

/// Remembers where the map was last left, so it reopens there after the map view is
/// rebuilt (switching from List) or the app is relaunched.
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

/// The Google Places API key, kept in the user's Keychain rather than preferences.
enum GooglePlacesKey {
    private static let service = "CleanEater.GooglePlaces"
    private static let account = "apiKey"

    static func load() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        if !trimmed.isEmpty {
            var attributes = query
            attributes[kSecValueData as String] = Data(trimmed.utf8)
            SecItemAdd(attributes as CFDictionary, nil)
        }
        // Lets views that use the key notice it changed.
        UserDefaults.standard.set(UUID().uuidString, forKey: SettingsKey.googlePlacesKeyRevision)
    }
}
