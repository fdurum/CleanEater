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
            if fresh.cuisine == nil { fresh.cuisine = pin.cuisine }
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
        // still pinned, keeping the cuisine Google already gave us.
        let freshByID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        setPinned(pinned.map { pin in
            guard var updated = freshByID[pin.id] else { return pin }
            updated.cuisine = pin.cuisine
            return updated
        })
    }

    private func setPinned(_ newValue: [CleanRestaurantResult], save: Bool = true) {
        pinned = newValue
        pinnedIDs = Set(newValue.map(\.id))
        guard save, let fileURL, let data = try? JSONEncoder().encode(newValue) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
