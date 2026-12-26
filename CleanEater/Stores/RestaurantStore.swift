import Foundation
import Observation

/// Every active King County food business with its inspection record, from a local copy
/// of King County's data that's kept in sync, plus Google's details where looked up.
/// Shared by every window.
@MainActor
@Observable
final class RestaurantStore {
    /// Every business, in no particular order.
    private(set) var restaurants: [Restaurant] = []
    /// Bumped whenever `restaurants` changes, for cheap change tracking.
    private(set) var revision = 0
    /// When King County last changed its inspection data, as of the last check.
    private(set) var dataUpdated: Date?
    /// Reading the saved copy at launch.
    private(set) var isLoading = true
    private(set) var isSyncing = false
    private(set) var syncError: String?
    /// Why Google details aren't showing, when Google rejected the key.
    private(set) var googleErrorMessage: String?

    var hasData: Bool { !restaurants.isEmpty }

    @ObservationIgnored private var snapshot: Snapshot?
    @ObservationIgnored private var lookbackYears: Int
    @ObservationIgnored private var googleDetails: [Restaurant.ID: GoogleDetails] = [:]
    @ObservationIgnored private var indexByID: [Restaurant.ID: Int] = [:]
    @ObservationIgnored private var started = false
    @ObservationIgnored private var cuisineSearches: [String: Set<Restaurant.ID>] = [:]
    @ObservationIgnored private var googleInFlight = Set<Restaurant.ID>()
    @ObservationIgnored private var googleFailed = Set<Restaurant.ID>()
    /// Set when Google refuses the key or the daily limit is reached, until the key changes.
    @ObservationIgnored private var googleStopped = false

    /// After a new key is entered in Settings.
    func resetGoogleErrors() {
        googleStopped = false
        googleFailed = []
        googleErrorMessage = nil
    }
    @ObservationIgnored private let fileURL: URL?

    /// Check King County for new data this often.
    private static let checkInterval: TimeInterval = 6 * 60 * 60
    /// Download everything again at least this often, since the business list (new
    /// openings, closures) changes independently of the inspection data.
    private static let fullDownloadInterval: TimeInterval = 24 * 60 * 60

    init(lookbackYears: Int) {
        self.lookbackYears = lookbackYears
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CleanEater", isDirectory: true)
        if let directory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        fileURL = directory?.appendingPathComponent("king-county.json")
    }

    func restaurant(_ id: Restaurant.ID) -> Restaurant? {
        indexByID[id].map { restaurants[$0] }
    }

    /// Reads the saved copy, then syncs if it's stale. Safe to call from every window.
    func start() async {
        guard !started else { return }
        started = true
        if let fileURL {
            snapshot = await Task.detached(priority: .userInitiated) {
                try? JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fileURL))
            }.value
        }
        isLoading = false
        rebuild()
        await syncIfStale()
    }

    func setLookbackYears(_ years: Int) {
        guard years != lookbackYears else { return }
        lookbackYears = years
        rebuild()
    }

    func syncIfStale() async {
        let checked = snapshot?.checked ?? .distantPast
        if Date().timeIntervalSince(checked) > Self.checkInterval {
            await sync()
        }
    }

    /// Downloads King County's data again, unless it hasn't changed since the last
    /// download and that was recent. `force` always downloads.
    func sync(force: Bool = false) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let inspections = KingCountyInspections()
        do {
            let changed = try? await inspections.lastChanged()
            if !force, var current = snapshot, let changed, let known = current.dataUpdated, changed <= known,
               Date().timeIntervalSince(current.downloaded) < Self.fullDownloadInterval {
                current.checked = Date()
                snapshot = current
                save(current)
                syncError = nil
                return
            }
            async let listings = KingCountyBusinessMap().allActiveBusinesses()
            async let visits = inspections.allVisits()
            let now = Date()
            let fresh = Snapshot(
                downloaded: now,
                checked: now,
                dataUpdated: changed,
                listings: try await listings,
                visits: try await visits
            )
            snapshot = fresh
            rebuild()
            save(fresh)
            syncError = nil
        } catch {
            syncError = "Couldn\u{2019}t update King County\u{2019}s data \u{2014} \(error.localizedDescription)"
        }
    }

    /// Fills in Google details for these restaurants, skipping ones already looked up,
    /// being looked up, or that failed this session.
    ///
    /// The lookups run on their own rather than in the caller's task, so moving the map
    /// doesn't cancel requests already sent (and paid for) before their answers are cached.
    func loadGoogleDetails(for ids: Set<Restaurant.ID>, apiKey: String, allowNetwork: Bool = true) {
        guard !allowNetwork || (!apiKey.isEmpty && !googleStopped) else { return }
        let targets = ids
            .filter { !googleInFlight.contains($0) && !googleFailed.contains($0) }
            .compactMap { restaurant($0) }
            .filter(\.needsGoogleLookup)
        guard !targets.isEmpty else { return }
        googleInFlight.formUnion(targets.map(\.id))

        Task {
            var answered = Set<Restaurant.ID>()
            let error = await GooglePlaces.loadDetails(for: targets, apiKey: apiKey, allowNetwork: allowNetwork) { id, details in
                answered.insert(id)
                googleDetails[id] = details
                if let index = indexByID[id] {
                    restaurants[index].google = details
                    revision += 1
                }
            }
            let ids = Set(targets.map(\.id))
            googleInFlight.subtract(ids)
            // Don't keep retrying failures; they're tried again next launch. With lookups
            // off, nothing failed: there just wasn't a saved answer.
            if allowNetwork { googleFailed.formUnion(ids.subtracting(answered)) }
            if let error {
                googleStopped = true
                googleErrorMessage = "Google details unavailable \u{2014} \(error.localizedDescription)"
            }
        }
    }

    /// The King County restaurants Google says serve something ("pho") in an area. Their
    /// Google details are filled in along the way, so they aren't looked up again.
    /// Searches are remembered for this session, so panning back costs nothing.
    func restaurants(serving query: String, in bounds: GeoBounds, apiKey: String) async -> Set<Restaurant.ID>? {
        guard !apiKey.isEmpty, !googleStopped else { return nil }
        let key = Self.cuisineSearchKey(query, bounds)
        if let cached = cuisineSearches[key] { return cached }
        let found: [GooglePlaces.FoundPlace]
        do {
            // Not cancelled with the caller: pages Google has returned are paid for, so
            // they're always kept, even if the search text changes meanwhile.
            found = try await Task { try await GooglePlaces(apiKey: apiKey).places(serving: query, in: bounds) }.value
            googleErrorMessage = nil
        } catch {
            googleErrorMessage = "Google search unavailable \u{2014} \(error.localizedDescription)"
            if (error as? GooglePlacesError)?.stopsEverything == true { googleStopped = true }
            return nil
        }

        var ids = Set<Restaurant.ID>()
        for place in found {
            guard let index = Self.match(place, among: restaurants, others: found) else { continue }
            ids.insert(restaurants[index].id)
            if restaurants[index].matchedGoogle == nil {
                restaurants[index].google = place.details
                googleDetails[restaurants[index].id] = place.details
                await GoogleDetailsCache.shared.store(place.details, for: restaurants[index].id)
            }
        }
        cuisineSearches[key] = ids
        revision += 1
        return ids
    }

    /// The King County business a Google place is: one nearby with a plausibly matching
    /// name, or else the only one at the same street address that isn't another place Google found.
    private static func match(_ place: GooglePlaces.FoundPlace, among restaurants: [Restaurant], others: [GooglePlaces.FoundPlace]) -> Int? {
        let nearby = restaurants.indices.filter { restaurants[$0].coordinate.distance(to: place.coordinate) <= 150 }
        if let index = nearby.first(where: { BusinessName.plausiblySame(kingCounty: restaurants[$0].name, google: place.name) }) {
            return index
        }
        let sameStreet = nearby.filter { index in
            let restaurant = restaurants[index]
            return BusinessName.sameStreet(kingCounty: restaurant.address, google: place.address)
                && !others.contains { $0.name != place.name && BusinessName.plausiblySame(kingCounty: restaurant.name, google: $0.name) }
        }
        if sameStreet.count == 1 { return sameStreet[0] }
        let sameSuite = sameStreet.filter { BusinessName.sameSuite(kingCounty: restaurants[$0].address, google: place.address) == true }
        return sameSuite.count == 1 ? sameSuite[0] : nil
    }

    /// Rounded so that a tiny nudge of the map reuses the last search.
    private static func cuisineSearchKey(_ query: String, _ bounds: GeoBounds) -> String {
        let r = { (value: Double) in (value * 200).rounded() / 200 }
        return "\(query.lowercased())|\(r(bounds.minLatitude)),\(r(bounds.minLongitude)),\(r(bounds.maxLatitude)),\(r(bounds.maxLongitude))"
    }

    private func rebuild() {
        guard let snapshot else { return }
        let windowStart = Calendar(identifier: .gregorian).date(byAdding: .year, value: -lookbackYears, to: Date()) ?? Date()
        restaurants = snapshot.listings.map { listing in
            Restaurant(
                listing: listing,
                inspections: InspectionSummary(visits: snapshot.visits[listing.id] ?? [], windowStart: windowStart),
                google: googleDetails[listing.id]
            )
        }
        indexByID = Dictionary(restaurants.indices.map { (restaurants[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        dataUpdated = snapshot.dataUpdated ?? snapshot.downloaded
        revision += 1
    }

    private func save(_ snapshot: Snapshot) {
        guard let fileURL else { return }
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    /// The saved copy of King County's data.
    private struct Snapshot: Codable, Sendable {
        /// When everything was last downloaded.
        var downloaded: Date
        /// When King County was last asked whether anything had changed.
        var checked: Date
        /// When King County last changed its inspection data.
        var dataUpdated: Date?
        var listings: [BusinessListing]
        var visits: [String: [InspectionVisit]]
    }
}
