import MapKit
import SwiftUI

struct ContentView: View {
    @State private var search = SearchModel()
    /// Shared by every window, so a pin made in one shows in all of them.
    @Environment(PinnedStore.self) private var pins
    @State private var filters = RestaurantFilters()

    @AppStorage(SettingsKey.lookbackYears) private var lookbackYears = SettingsDefault.lookbackYears
    @AppStorage(SettingsKey.googlePlacesKeyRevision) private var googleKeyRevision = ""
    @AppStorage(SettingsKey.source) private var source: RestaurantSource = .area

    @State private var viewMode: ViewMode = .map
    /// The toolbar search field: narrows what's shown as you type; Return searches all of King County.
    @State private var nameQuery = ""
    @State private var selection: Set<Restaurant.ID> = []
    @State private var showInspector = false
    @State private var sortOrder: [KeyPathComparator<Restaurant>] = []
    @State private var hasGoogleKey = !GooglePlacesKey.load().isEmpty
    @State private var cameraPosition: MapCameraPosition = .region(SavedMapRegion.load() ?? MKCoordinateRegion.seattle)
    @State private var visibleRegion: MKCoordinateRegion? = SavedMapRegion.load() ?? MKCoordinateRegion.seattle

    var body: some View {
        NavigationSplitView {
            Sidebar(source: $source, filters: filters, pins: pins, share: share)
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
        } detail: {
            content
                .safeAreaInset(edge: .bottom) { googleNotice }
                .inspector(isPresented: $showInspector) {
                    inspector
                        .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
                }
                .toolbar { toolbar }
        }
        .searchable(text: $nameQuery, placement: .toolbar, prompt: "Restaurant Name")
        .onSubmit(of: .search) { searchKingCounty() }
        .navigationTitle("CleanEater")
        .navigationSubtitle(subtitle)
        .onChange(of: selection) { _, newValue in
            if !newValue.isEmpty { showInspector = true }
        }
        .onChange(of: source) { _, newSource in
            selection = selection.filter { id in listResults.contains { $0.id == id } }
            if newSource == .pinned, viewMode == .map { fitMapToPins() }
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

    /// The list: the search's results, or every pin, narrowed by the search field.
    private var listResults: [Restaurant] {
        (source == .pinned ? pins.restaurants : searchResults).filter(matchesName)
    }

    /// The map: the search plus every pin wherever it is, or only pins, narrowed by the search field.
    private var mapResults: [Restaurant] {
        if source == .pinned { return pins.restaurants.filter(matchesName) }
        let shown = Set(searchResults.map(\.id))
        return (searchResults + pins.restaurants.filter { !shown.contains($0.id) }).filter(matchesName)
    }

    /// Whether a restaurant's Google or King County name contains every word typed in
    /// the search field, ignoring case and punctuation.
    private func matchesName(_ restaurant: Restaurant) -> Bool {
        let words = KingCountyBusinessMap.searchWords(in: nameQuery)
        guard !words.isEmpty else { return true }
        let names = [restaurant.displayName, restaurant.name, restaurant.matchedGoogle?.name]
            .compactMap { $0 }
            .flatMap(KingCountyBusinessMap.searchWords(in:))
            .joined(separator: " ")
        return words.allSatisfy(names.contains)
    }

    /// Return in the search field: every King County business with that name, wherever it is.
    private func searchKingCounty() {
        let name = nameQuery.trimmingCharacters(in: .whitespaces)
        // A single letter would match most of the county.
        guard KingCountyBusinessMap.searchWords(in: name).contains(where: { $0.count >= 2 }) else { return }
        source = .area
        selection = []
        Task {
            await search.search(named: name, lookbackYears: lookbackYears)
            let found = searchResults.isEmpty ? search.restaurants : searchResults
            fitMap(to: found.map(\.coordinate))
        }
    }

    /// Google is asked about everything passing the King County filters. Rating and price
    /// filters can't apply until Google has answered.
    private var googleLookupIDs: Set<Restaurant.ID> {
        Set(search.restaurants.filter(filters.passesInspectionFilters).map(\.id))
    }

    /// The restaurants for some IDs, from the search or the pins, in display order.
    private func restaurants(_ ids: Set<Restaurant.ID>) -> [Restaurant] {
        var seen = Set<Restaurant.ID>()
        return (searchResults + pins.restaurants + search.restaurants).filter { ids.contains($0.id) && seen.insert($0.id).inserted }
    }

    private var selectedRestaurants: [Restaurant] {
        restaurants(selection)
    }

    private func share(_ ids: Set<Restaurant.ID>) -> SharedRestaurants {
        ShareText.content(for: restaurants(ids), lookbackYears: lookbackYears)
    }

    /// The map selects one restaurant at a time.
    private var mapSelection: Binding<Restaurant.ID?> {
        Binding(
            get: { selection.count == 1 ? selection.first : nil },
            set: { selection = $0.map { [$0] } ?? [] }
        )
    }

    private var subtitle: String {
        if source == .pinned {
            let count = pins.restaurants.count
            if listResults.count < count {
                return "\(listResults.count) of \(count) pinned match \u{201c}\(nameQuery)\u{201d}"
            }
            return "\(count) pinned restaurant\(count == 1 ? "" : "s")"
        }
        guard search.hasSearched else { return "Search an area on the map, or a name, to begin" }
        let shown = listResults.count
        if let name = search.searchedName {
            return "\(shown) shown of \(search.restaurants.count) named \u{201c}\(name)\u{201d}"
        }
        return "\(shown) shown of \(search.restaurants.count) in this area"
    }

    private func setPinned(_ ids: Set<Restaurant.ID>, _ pinned: Bool) {
        for restaurant in restaurants(ids) where pins.isPinned(restaurant.id) != pinned {
            pins.toggle(restaurant)
        }
    }

    /// Switches to the map, centered on a restaurant.
    private func showOnMap(_ id: Restaurant.ID) {
        guard let restaurant = restaurants([id]).first else { return }
        selection = [id]
        viewMode = .map
        center(on: restaurant)
    }

    /// Zooms the map to fit every pin.
    private func fitMapToPins() {
        fitMap(to: pins.restaurants.map(\.coordinate))
    }

    private func fitMap(to coordinates: [Coordinate]) {
        guard let minLat = coordinates.map(\.latitude).min(), let maxLat = coordinates.map(\.latitude).max(),
              let minLon = coordinates.map(\.longitude).min(), let maxLon = coordinates.map(\.longitude).max()
        else { return }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.3, 0.01), longitudeDelta: max((maxLon - minLon) * 1.3, 0.01))
        )
        move(to: region)
    }

    /// Centers the map on a restaurant, keeping the current zoom unless it's zoomed far out.
    private func center(on restaurant: Restaurant) {
        let span = visibleRegion.map { $0.span.latitudeDelta < 0.1 ? $0.span : MKCoordinateRegion.seattle.span }
            ?? MKCoordinateRegion.seattle.span
        move(to: MKCoordinateRegion(center: restaurant.coordinate.clLocationCoordinate, span: span))
    }

    /// Also records the region as the map's last one, because a map that's just
    /// appearing (after switching from the list) restores that and would undo the move.
    private func move(to region: MKCoordinateRegion) {
        visibleRegion = region
        withAnimation { cameraPosition = .region(region) }
    }

    @ViewBuilder
    private var content: some View {
        switch viewMode {
        case .map:
            RestaurantMapView(
                restaurants: mapResults,
                pinnedIDs: pins.ids,
                search: search,
                selection: mapSelection,
                showingPinned: source == .pinned,
                cameraPosition: $cameraPosition,
                visibleRegion: $visibleRegion,
                searchArea: { bounds in
                    source = .area
                    Task { await search.search(in: bounds, lookbackYears: lookbackYears) }
                }
            )
        case .list where source == .pinned:
            if pins.restaurants.isEmpty {
                ContentUnavailableView(
                    "No Pinned Restaurants",
                    systemImage: "pin",
                    description: Text("Select a restaurant and press \u{2318}D to pin it.")
                )
            } else if listResults.isEmpty {
                ContentUnavailableView.search(text: nameQuery)
            } else {
                table(listResults)
            }
        case .list:
            if let errorMessage = search.errorMessage {
                ContentUnavailableView("Search Problem", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
            } else if !search.hasSearched {
                ContentUnavailableView(
                    "Nothing Searched Yet",
                    systemImage: "map",
                    description: Text("Switch to Map, move to the area you want, and click \u{201c}Search This Area.\u{201d}")
                )
            } else if listResults.isEmpty {
                ContentUnavailableView("No Matching Restaurants", systemImage: "fork.knife", description: Text(emptyDescription))
            } else {
                table(listResults)
            }
        }
    }

    private func table(_ restaurants: [Restaurant]) -> some View {
        RestaurantTable(
            restaurants: restaurants,
            selection: $selection,
            sortOrder: $sortOrder,
            isPinned: pins.isPinned,
            setPinned: setPinned,
            share: share,
            showOnMap: showOnMap
        )
    }

    @ViewBuilder
    private var inspector: some View {
        let selected = selectedRestaurants
        if selected.count == 1, let restaurant = selected.first {
            RestaurantDetailView(
                restaurant: restaurant,
                isPinned: pins.isPinned(restaurant.id),
                togglePin: { pins.toggle(restaurant) }
            )
        } else if selected.count > 1 {
            ContentUnavailableView {
                Label("\(selected.count) Restaurants Selected", systemImage: "fork.knife")
            } description: {
                Text(selected.map(\.displayName).joined(separator: "\n"))
            } actions: {
                ShareButton(content: { share(selection) }) {
                    Label("Share\u{2026}", systemImage: "square.and.arrow.up")
                }
            }
        } else {
            ContentUnavailableView("No Selection", systemImage: "fork.knife.circle", description: Text("Select a restaurant to see its record."))
        }
    }

    private var emptyDescription: String {
        if let name = search.searchedName, search.restaurants.isEmpty {
            return "No active King County business has \u{201c}\(name)\u{201d} in its name. It may be registered under another name, such as its owner's company."
        }
        if !searchResults.isEmpty {
            return "Nothing here matches \u{201c}\(nameQuery)\u{201d}. Press Return in the search field to look for it across King County."
        }
        return "Nothing here passes the filters for the last \(lookbackYears) year\(lookbackYears == 1 ? "" : "s"). Loosen them in the sidebar to see more."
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
        ToolbarItem(placement: .principal) {
            Picker("View", selection: $viewMode) {
                ForEach(ViewMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .help("Show results on a map or in a table")
        }
        ToolbarItem {
            let allPinned = !selection.isEmpty && selection.allSatisfy(pins.isPinned)
            Button {
                setPinned(selection, !allPinned)
            } label: {
                Label(allPinned ? "Unpin" : "Pin", systemImage: allPinned ? "pin.slash" : "pin")
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(selection.isEmpty)
            .help(allPinned ? "Unpin the selected restaurants (⌘D)" : "Pin the selected restaurants (⌘D)")
        }
        ToolbarItem {
            ShareButton(content: { share(selection) }) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .disabled(selection.isEmpty)
            .help("Share the selected restaurants")
        }
        ToolbarItem {
            Button {
                showInspector.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help("Show or hide the restaurant details (⌥⌘I)")
        }
    }

    private struct GoogleLookup: Equatable {
        let ids: Set<Restaurant.ID>
        let keyRevision: String
    }

    private enum ViewMode: String, CaseIterable, Identifiable {
        case map, list

        var id: Self { self }

        var title: String {
            switch self {
            case .map: return "Map"
            case .list: return "List"
            }
        }

        var systemImage: String {
            switch self {
            case .map: return "map"
            case .list: return "list.bullet"
            }
        }
    }
}

#Preview {
    ContentView()
        .environment(PinnedStore())
}
