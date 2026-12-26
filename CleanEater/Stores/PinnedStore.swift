import Foundation
import Observation

/// Restaurants the user has pinned. Saved between launches with their last known
/// details, and kept current from King County's data.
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

    func restaurant(_ id: Restaurant.ID) -> Restaurant? {
        restaurants.first { $0.id == id }
    }

    /// Takes the current record (and any newer Google answer) for each pin from King
    /// County's data. Pins no longer in it, such as closed businesses, keep their last details.
    func update(using current: (Restaurant.ID) -> Restaurant?) {
        let updated = restaurants.map { pin -> Restaurant in
            guard var newer = current(pin.id) else { return pin }
            newer.google = newer.google ?? pin.google
            return newer
        }
        if updated != restaurants {
            replace(with: updated)
        }
    }

    /// Fills in Google details for pins that don't have them yet.
    /// Runs on its own rather than in the caller's task, so nothing cancels requests
    /// already sent (and paid for) before their answers are saved.
    func loadGoogleDetails(apiKey: String, allowNetwork: Bool = true) {
        guard !allowNetwork || !apiKey.isEmpty else { return }
        let targets = restaurants.filter { $0.needsGoogleLookup && !googleInFlight.contains($0.id) }
        guard !targets.isEmpty else { return }
        googleInFlight.formUnion(targets.map(\.id))
        Task {
            _ = await GooglePlaces.loadDetails(for: targets, apiKey: apiKey, allowNetwork: allowNetwork) { id, details in
                if let index = restaurants.firstIndex(where: { $0.id == id }) {
                    restaurants[index].google = details
                }
            }
            googleInFlight.subtract(targets.map(\.id))
            save()
        }
    }

    @ObservationIgnored private var googleInFlight = Set<Restaurant.ID>()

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
