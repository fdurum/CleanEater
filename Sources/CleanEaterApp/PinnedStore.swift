import Foundation

/// Restaurants the user has pinned. They're saved between launches with their last
/// known details, shown on the map and list whatever the current search or filters,
/// and have their King County records refreshed when the app opens.
@MainActor
final class PinnedStore: ObservableObject {
    /// Most recently pinned first.
    @Published private(set) var pinned: [CleanRestaurantResult] = []
    @Published private(set) var isRefreshing = false

    private(set) var pinnedIDs: Set<String> = []
    /// Pins Google has already been asked about this session.
    private var cuisineRequested: Set<String> = []

    private let fileURL: URL? = {
        guard let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("CleanEater", isDirectory: true) else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("pinned-restaurants.json")
    }()

    init() {
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([CleanRestaurantResult].self, from: data) {
            setPinned(saved, save: false)
        }
    }

    func isPinned(_ id: CleanRestaurantResult.ID) -> Bool {
        pinnedIDs.contains(id)
    }

    func toggle(_ result: CleanRestaurantResult) {
        if isPinned(result.id) {
            setPinned(pinned.filter { $0.id != result.id })
        } else {
            setPinned([result] + pinned)
        }
    }

    /// Picks up newer details (e.g. a cuisine that just arrived) for pinned restaurants
    /// that also appear in the current search.
    func update(from results: [CleanRestaurantResult]) {
        let byID = Dictionary(results.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        let updated = pinned.map { pin -> CleanRestaurantResult in
            guard var fresh = byID[pin.id] else { return pin }
            if fresh.placeDetails == PlaceDetails() { fresh.placeDetails = pin.placeDetails }
            if fresh != pin { changed = true }
            return fresh
        }
        if changed { setPinned(updated) }
    }

    /// Re-fetches every pinned restaurant's King County record in one batch.
    func refresh(lookbackYears: Int) async {
        guard !pinned.isEmpty else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let service = ComplianceSearchService(
            placeSearch: MapKitPlaceSearchProvider(),
            inspectionService: KingCountyInspectionService(),
            lookbackYears: lookbackYears
        )
        let businesses = pinned.map { pin in
            KingCountyBusinessPoint(
                businessID: pin.id,
                name: pin.place.name,
                address: pin.place.streetAddress,
                city: pin.place.city,
                coordinate: pin.place.coordinate,
                riskCategory: pin.riskCategory
            )
        }
        // Offline or King County unavailable: keep showing the last saved details.
        guard let fresh = try? await service.results(for: businesses) else { return }

        // Pins may have changed while the request was in flight; only update those
        // still pinned, keeping what Google already told us.
        let freshByID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        setPinned(pinned.map { pin in
            guard var updated = freshByID[pin.id] else { return pin }
            updated.placeDetails = pin.placeDetails
            return updated
        })
    }

    /// Looks up cuisine, rating and price with Google Places for pins that don't have a
    /// rating yet, a few at a time. Cached answers (30 days) come back without a request.
    func loadCuisines(apiKey: String) async {
        guard !apiKey.isEmpty else { return }
        let targets = pinned.filter { $0.rating == nil && !cuisineRequested.contains($0.id) }
        guard !targets.isEmpty else { return }
        let service = GooglePlacesCuisineService(apiKey: apiKey)

        await withTaskGroup(of: (String, PlaceDetails?).self) { group in
            var nextIndex = 0
            while nextIndex < targets.count {
                // Keep at most 6 requests in flight.
                if nextIndex >= 6, let finished = await group.next() {
                    apply(id: finished.0, details: finished.1)
                }
                if Task.isCancelled { break }
                let target = targets[nextIndex]
                nextIndex += 1
                group.addTask { await Self.lookUpCuisine(target, with: service) }
            }
            for await finished in group {
                apply(id: finished.0, details: finished.1)
            }
        }
    }

    /// `details` is nil when the request failed, so it'll be retried next launch.
    private func apply(id: String, details: PlaceDetails?) {
        guard let details else { return }
        cuisineRequested.insert(id)
        guard let index = pinned.firstIndex(where: { $0.id == id }), details != PlaceDetails() else { return }
        var updated = pinned
        updated[index].placeDetails = details
        setPinned(updated)
    }

    nonisolated private static func lookUpCuisine(_ target: CleanRestaurantResult, with service: GooglePlacesCuisineService) async -> (String, PlaceDetails?) {
        (target.id, try? await service.details(for: target))
    }

    private func setPinned(_ newValue: [CleanRestaurantResult], save: Bool = true) {
        pinned = newValue
        pinnedIDs = Set(newValue.map(\.id))
        guard save, let fileURL, let data = try? JSONEncoder().encode(newValue) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
