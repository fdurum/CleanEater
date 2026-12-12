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
    @State private var selection: Set<Restaurant.ID> = []
    @State private var showInspector = false
    @State private var sortOrder: [KeyPathComparator<Restaurant>] = []
    @State private var hasGoogleKey = !GooglePlacesKey.load().isEmpty
    @State private var cameraPosition: MapCameraPosition = .region(SavedMapRegion.load() ?? MKCoordinateRegion.seattle)
    @State private var visibleRegion: MKCoordinateRegion? = SavedMapRegion.load() ?? MKCoordinateRegion.seattle

    var body: some View {
        NavigationSplitView {
            Sidebar(filters: filters, pins: pins, selection: $selection, setPinned: setPinned, shareText: shareText)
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
        .navigationTitle("CleanEater")
        .navigationSubtitle(subtitle)
        .onChange(of: selection) { _, newValue in
            if !newValue.isEmpty { showInspector = true }
            if newValue.count == 1, viewMode == .map,
               let pin = pins.restaurants.first(where: { newValue.contains($0.id) }) {
                showOnMap(pin)
            }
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

    /// The restaurants for some IDs, from the search or the pins, in display order.
    private func restaurants(_ ids: Set<Restaurant.ID>) -> [Restaurant] {
        var seen = Set<Restaurant.ID>()
        return (searchResults + pins.restaurants + search.restaurants).filter { ids.contains($0.id) && seen.insert($0.id).inserted }
    }

    private var selectedRestaurants: [Restaurant] {
        restaurants(selection)
    }

    private func shareText(_ ids: Set<Restaurant.ID>) -> String {
        ShareText.text(for: restaurants(ids), lookbackYears: lookbackYears)
    }

    /// The map selects one restaurant at a time.
    private var mapSelection: Binding<Restaurant.ID?> {
        Binding(
            get: { selection.count == 1 ? selection.first : nil },
            set: { selection = $0.map { [$0] } ?? [] }
        )
    }

    private var subtitle: String {
        guard search.hasSearched else { return "Search an area on the map to begin" }
        let shown = searchResults.count
        return "\(shown) shown of \(search.restaurants.count) in this area"
    }

    private func setPinned(_ ids: Set<Restaurant.ID>, _ pinned: Bool) {
        for restaurant in restaurants(ids) where pins.isPinned(restaurant.id) != pinned {
            pins.toggle(restaurant)
        }
    }

    /// Centers the map on a restaurant, keeping the current zoom unless it's zoomed far out.
    private func showOnMap(_ restaurant: Restaurant) {
        let span = visibleRegion.map { $0.span.latitudeDelta < 0.1 ? $0.span : MKCoordinateRegion.seattle.span }
            ?? MKCoordinateRegion.seattle.span
        withAnimation {
            cameraPosition = .region(MKCoordinateRegion(center: restaurant.coordinate.clLocationCoordinate, span: span))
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
                selection: mapSelection,
                pinnedOnly: $mapPinnedOnly,
                cameraPosition: $cameraPosition,
                visibleRegion: $visibleRegion,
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
                    description: Text("Switch to Map, move to the area you want, and click \u{201c}Search This Area.\u{201d}")
                )
            } else if searchResults.isEmpty {
                ContentUnavailableView("No Matching Restaurants", systemImage: "fork.knife", description: Text(emptyDescription))
            } else {
                RestaurantTable(
                    restaurants: searchResults,
                    selection: $selection,
                    sortOrder: $sortOrder,
                    isPinned: pins.isPinned,
                    setPinned: setPinned,
                    shareText: shareText
                )
            }
        }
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
                ShareLink(item: shareText(selection), subject: Text(ShareText.subject(for: selected))) {
                    Label("Share\u{2026}", systemImage: "square.and.arrow.up")
                }
            }
        } else {
            ContentUnavailableView("No Selection", systemImage: "fork.knife.circle", description: Text("Select a restaurant to see its record."))
        }
    }

    private var emptyDescription: String {
        "Nothing here passes the filters for the last \(lookbackYears) year\(lookbackYears == 1 ? "" : "s"). Loosen them in the sidebar to see more."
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
            ShareLink(item: shareText(selection), subject: Text(ShareText.subject(for: selectedRestaurants))) {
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
}
