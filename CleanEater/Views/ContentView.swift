import MapKit
import SwiftUI

struct ContentView: View {
    @State private var search = SearchModel()
    @State private var pins = PinnedStore()
    @State private var filters = RestaurantFilters()

    @AppStorage(SettingsKey.lookbackYears) private var lookbackYears = SettingsDefault.lookbackYears
    @AppStorage(SettingsKey.googlePlacesKeyRevision) private var googleKeyRevision = ""
    @AppStorage(SettingsKey.mapPinnedOnly) private var mapPinnedOnly = false

    @State private var viewMode: ViewMode = .map
    @State private var selection: Restaurant.ID?
    @State private var showInspector = false
    @State private var sortOrder: [KeyPathComparator<Restaurant>] = []
    @State private var hasGoogleKey = !GooglePlacesKey.load().isEmpty
    @State private var cameraPosition: MapCameraPosition = .region(SavedMapRegion.load() ?? MKCoordinateRegion.seattle)
    @State private var visibleRegion: MKCoordinateRegion? = SavedMapRegion.load() ?? MKCoordinateRegion.seattle

    var body: some View {
        NavigationStack {
            content
                .safeAreaInset(edge: .bottom) { googleNotice }
                .navigationTitle("CleanEater")
                .toolbar { toolbar }
        }
        .inspector(isPresented: $showInspector) {
            if let restaurant = selectedRestaurant {
                RestaurantDetailView(
                    restaurant: restaurant,
                    isPinned: pins.isPinned(restaurant.id),
                    togglePin: { pins.toggle(restaurant) }
                )
            } else {
                ContentUnavailableView("No Selection", systemImage: "fork.knife.circle")
            }
        }
        .onChange(of: selection) { _, newValue in
            showInspector = newValue != nil
        }
        .onChange(of: search.restaurants) { _, restaurants in
            pins.update(from: restaurants)
        }
        .onChange(of: googleKeyRevision) {
            hasGoogleKey = !GooglePlacesKey.load().isEmpty
        }
        .task(id: lookbackYears) {
            await pins.refresh(lookbackYears: lookbackYears)
        }
        .task(id: GoogleLookup(ids: googleLookupIDs, keyRevision: googleKeyRevision)) {
            await search.loadGoogleDetails(for: googleLookupIDs, apiKey: GooglePlacesKey.load())
        }
        .task(id: GoogleLookup(ids: pins.ids, keyRevision: googleKeyRevision)) {
            await pins.loadGoogleDetails(apiKey: GooglePlacesKey.load())
        }
    }

    // MARK: - What's shown

    /// The search results passing the filters. Pinned ones within the search ignore the filters.
    private var searchResults: [Restaurant] {
        search.restaurants.filter { pins.isPinned($0.id) || filters.passes($0) }
    }

    /// The map: the search plus every pin wherever it is, or only pins.
    private var mapResults: [Restaurant] {
        if mapPinnedOnly { return pins.restaurants }
        let shown = Set(searchResults.map(\.id))
        return searchResults + pins.restaurants.filter { !shown.contains($0.id) }
    }

    /// Google is asked about everything passing the King County filters. Rating and price
    /// filters can't apply until Google has answered.
    private var googleLookupIDs: Set<Restaurant.ID> {
        Set(search.restaurants.filter(filters.passesInspectionFilters).map(\.id))
    }

    private var selectedRestaurant: Restaurant? {
        guard let selection else { return nil }
        return search.restaurants.first { $0.id == selection } ?? pins.restaurants.first { $0.id == selection }
    }

    private func togglePin(_ id: Restaurant.ID) {
        if let restaurant = search.restaurants.first(where: { $0.id == id }) ?? pins.restaurants.first(where: { $0.id == id }) {
            pins.toggle(restaurant)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewMode {
        case .map:
            RestaurantMapView(
                restaurants: mapResults,
                pinnedIDs: pins.ids,
                search: search,
                selection: $selection,
                pinnedOnly: $mapPinnedOnly,
                cameraPosition: $cameraPosition,
                visibleRegion: $visibleRegion,
                togglePin: togglePin,
                searchArea: { bounds in
                    Task { await search.search(in: bounds, lookbackYears: lookbackYears) }
                }
            )
        case .list:
            if let errorMessage = search.errorMessage {
                ContentUnavailableView("Search Problem", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
            } else if !search.hasSearched {
                ContentUnavailableView(
                    "Nothing Searched Yet",
                    systemImage: "map",
                    description: Text("Switch to Map, move to the area you want, and click \u{201c}Search This Area.\u{201d} The results show up here too.")
                )
            } else if searchResults.isEmpty {
                ContentUnavailableView("No Clean Restaurants Here", systemImage: "fork.knife", description: Text(emptyDescription))
            } else {
                table(searchResults)
            }
        case .pinned:
            if pins.restaurants.isEmpty {
                ContentUnavailableView(
                    "No Pinned Restaurants",
                    systemImage: "pin",
                    description: Text("Select a restaurant and click Pin (⌘D), or right-click it. Pinned restaurants stay on the map across searches.")
                )
            } else {
                table(pins.restaurants)
            }
        }
    }

    private func table(_ restaurants: [Restaurant]) -> some View {
        RestaurantTable(
            restaurants: restaurants,
            selection: $selection,
            sortOrder: $sortOrder,
            isPinned: pins.isPinned,
            togglePin: togglePin
        )
    }

    private var emptyDescription: String {
        "Nothing in this area had zero King County violations and an \u{201c}Excellent\u{201d} grade over the last \(lookbackYears) year\(lookbackYears == 1 ? "" : "s"). Turn on \u{201c}Show All Results\u{201d}, turn off \u{201c}Full History Only\u{201d}, or widen the Risk, Rating or Price filter."
    }

    @ViewBuilder
    private var googleNotice: some View {
        let message = search.restaurants.isEmpty ? nil
            : search.googleErrorMessage
            ?? (hasGoogleKey ? nil : "Add a Google Places API key in Settings (⌘,) to see cuisine, rating and price.")
        if let message {
            Label(message, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.thinMaterial, in: Capsule())
                .padding(.bottom, 10)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem {
            Picker("View", selection: $viewMode) {
                ForEach(ViewMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        ToolbarItem {
            let isPinned = selection.map(pins.isPinned) ?? false
            Button {
                if let selection { togglePin(selection) }
            } label: {
                Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin")
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(selection == nil)
            .help(isPinned ? "Unpin this restaurant (⌘D)" : "Pin this restaurant so it stays on the map (⌘D)")
        }
        ToolbarItem {
            Menu(riskMenuTitle) {
                ForEach(1...3, id: \.self) { category in
                    Toggle(Format.riskDescription(category), isOn: membership(category, in: $filters.riskCategories))
                }
            }
            .help("King County's risk category: I is lowest (e.g. pre-packaged food), III is highest (complex cooking).")
        }
        ToolbarItem {
            Menu(filters.minimumRating > 0 ? "Rating: \(Format.rating(filters.minimumRating))+" : "Rating: Any") {
                Picker("Minimum Google Rating", selection: $filters.minimumRating) {
                    Text("Any Rating").tag(0.0)
                    ForEach(RestaurantFilters.ratingChoices, id: \.self) { rating in
                        Text("\(Format.rating(rating)) Stars and Up").tag(rating)
                    }
                }
                .pickerStyle(.inline)
            }
            .help("Minimum Google user rating. Places without a rating are hidden while this is set.")
        }
        ToolbarItem {
            Menu(priceMenuTitle) {
                ForEach(1...4, id: \.self) { level in
                    Toggle(Format.priceDescription(level), isOn: membership(level, in: $filters.priceLevels))
                }
            }
            .help("Google price level. Places without a known price are hidden once you narrow this.")
        }
        ToolbarItem {
            Toggle("Full History Only", isOn: $filters.requireFullHistory)
                .toggleStyle(.checkbox)
                .help("Hide places first inspected after the lookback window began, such as newly opened restaurants.")
        }
        ToolbarItem {
            Toggle("Show All Results", isOn: $filters.showAll)
                .toggleStyle(.checkbox)
                .help("When off, only restaurants meeting the clean bar are shown.")
        }
    }

    private var riskMenuTitle: String {
        menuTitle("Risk", selected: filters.riskCategories, all: RestaurantFilters.allRiskCategories, label: Format.riskNumeral)
    }

    private var priceMenuTitle: String {
        menuTitle("Price", selected: filters.priceLevels, all: RestaurantFilters.allPriceLevels, label: Format.priceSymbol)
    }

    private func menuTitle(_ name: String, selected: Set<Int>, all: Set<Int>, label: (Int) -> String) -> String {
        if selected == all { return "\(name): Any" }
        if selected.isEmpty { return "\(name): None" }
        return "\(name): " + selected.sorted().map(label).joined(separator: ", ")
    }

    /// A checkbox binding for whether `value` is in a set.
    private func membership(_ value: Int, in set: Binding<Set<Int>>) -> Binding<Bool> {
        Binding(
            get: { set.wrappedValue.contains(value) },
            set: { isOn in
                if isOn { set.wrappedValue.insert(value) } else { set.wrappedValue.remove(value) }
            }
        )
    }

    private struct GoogleLookup: Equatable {
        let ids: Set<Restaurant.ID>
        let keyRevision: String
    }

    private enum ViewMode: String, CaseIterable, Identifiable {
        case list, map, pinned

        var id: Self { self }

        var title: String {
            switch self {
            case .list: return "List"
            case .map: return "Map"
            case .pinned: return "Pinned"
            }
        }
    }
}

#Preview {
    ContentView()
}
