import Foundation
import Observation

/// Restaurants the user has pinned. Saved between launches with their last known
/// details, and refreshed from King County when the app opens.
@MainActor
@Observable
final class PinnedStore {
    /// Most recently pinned first.
    private(set) var restaurants: [Restaurant] = []
    private(set) var ids: Set<Restaurant.ID> = []

    @ObservationIgnored private let fileURL: URL?

    init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CleanEater", isDirectory: true)
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        fileURL = directory?.appendingPathComponent("pins.json")

        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([Restaurant].self, from: data) {
            replace(with: saved, save: false)
        } else if let legacyURL = directory?.appendingPathComponent("pinned-restaurants.json"),
                  let data = try? Data(contentsOf: legacyURL),
                  let legacy = try? JSONDecoder().decode([LegacyPin].self, from: data) {
            // Pins from before this format; their records come back on the next refresh.
            replace(with: legacy.map { Restaurant(listing: $0.listing, inspections: .empty) })
        }
    }

    func isPinned(_ id: Restaurant.ID) -> Bool {
        ids.contains(id)
    }

    func toggle(_ restaurant: Restaurant) {
        if isPinned(restaurant.id) {
            replace(with: restaurants.filter { $0.id != restaurant.id })
        } else {
            replace(with: [restaurant] + restaurants)
        }
    }

    /// Takes newer details (a fresher record, Google's answer) from the current search
    /// for pinned restaurants that appear in it.
    func update(from searchResults: [Restaurant]) {
        let fresh = Dictionary(searchResults.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let updated = restaurants.map { pin -> Restaurant in
            guard var newer = fresh[pin.id] else { return pin }
            newer.google = newer.google ?? pin.google
            return newer
        }
        if updated != restaurants {
            replace(with: updated)
        }
    }

    /// Re-fetches every pin's King County record in one batch. Offline, the saved
    /// details stay.
    func refresh(lookbackYears: Int) async {
        guard !restaurants.isEmpty,
              let fresh = try? await RestaurantSearch(lookbackYears: lookbackYears).restaurants(for: restaurants.map(\.listing))
        else { return }
        let byID = Dictionary(fresh.map { ($0.id, $0.inspections) }, uniquingKeysWith: { first, _ in first })
        // Pins may have changed while the request was out; only update those still here.
        replace(with: restaurants.map { pin in
            var updated = pin
            updated.inspections = byID[pin.id] ?? pin.inspections
            return updated
        })
    }

    /// Fills in Google details for pins that don't have them yet.
    func loadGoogleDetails(apiKey: String) async {
        guard !apiKey.isEmpty else { return }
        let targets = restaurants.filter { $0.google == nil || $0.google?.hasOutdatedCacheFormat == true || $0.hasMismatchedGoogle }
        guard !targets.isEmpty else { return }
        _ = await GooglePlaces.loadDetails(for: targets, apiKey: apiKey) { id, details in
            if let index = restaurants.firstIndex(where: { $0.id == id }) {
                restaurants[index].google = details
            }
        }
        save()
    }

    private func replace(with newValue: [Restaurant], save shouldSave: Bool = true) {
        restaurants = newValue
        ids = Set(newValue.map(\.id))
        if shouldSave { save() }
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(restaurants) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    /// The parts of the old pin format needed to rebuild a pin.
    private struct LegacyPin: Decodable {
        let place: Place
        let riskCategory: Int?

        struct Place: Decodable {
            let id: String
            let name: String
            let streetAddress: String?
            let city: String?
            let coordinate: Coordinate
        }

        var listing: BusinessListing {
            BusinessListing(id: place.id, name: place.name, address: place.streetAddress, city: place.city, coordinate: place.coordinate, riskCategory: riskCategory)
        }
    }
}
