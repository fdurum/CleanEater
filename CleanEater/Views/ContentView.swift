import MapKit
import SwiftUI

struct ContentView: View {
    /// King County's data, kept locally and shared by every window.
    @Environment(RestaurantStore.self) private var store
    /// Shared by every window, so a pin made in one shows in all of them.
    @Environment(PinnedStore.self) private var pins
    @State private var filters = RestaurantFilters()

    @AppStorage(SettingsKey.lookbackYears) private var lookbackYears = SettingsDefault.lookbackYears
    @AppStorage(SettingsKey.googlePlacesKeyRevision) private var googleKeyRevision = ""
    @AppStorage(SettingsKey.source) private var source: RestaurantSource = .area
    @AppStorage(SettingsKey.googleLookups) private var googleLookups = true

    @State private var viewMode: ViewMode = .map
    /// The toolbar search field: narrows what's shown as you type.
    @State private var nameQuery = ""
    /// What Return in the search field asked Google about ("pho"), while the field still says it.
    @State private var servingQuery: String?
    /// The restaurants Google says serve `servingQuery` in the area searched.
    @State private var servingIDs: Set<Restaurant.ID> = []
    @State private var isSearchingGoogle = false
    /// The area Google was asked about, fixed when Return is pressed: moving the map
    /// afterwards doesn't ask Google again (each search is up to three paid requests).
    @State private var servingSearchBounds: GeoBounds?
    @State private var selection: Set<Restaurant.ID> = []
    @State private var showInspector = false
    @State private var sortOrder: [KeyPathComparator<Restaurant>] = []
    @State private var hasGoogleKey = !GooglePlacesKey.load().isEmpty
    @State private var cameraPosition: MapCameraPosition = .region(SavedMapRegion.load() ?? MKCoordinateRegion.seattle)
    @State private var visibleRegion: MKCoordinateRegion? = SavedMapRegion.load() ?? MKCoordinateRegion.seattle

    /// More markers than this make the map sluggish.
    private static let maxMarkers = 500

    var body: some View {
        let results = self.results
        NavigationSplitView {
            Sidebar(source: $source, filters: filters, pins: pins, share: share)
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 320)
        } detail: {
            Group {
                if !store.hasData {
                    firstLaunch
                } else {
                    content(results)
                }
            }
            .safeAreaInset(edge: .bottom) { notice }
            .inspector(isPresented: $showInspector) {
                inspector
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 400)
            }
            .toolbar { toolbar }
        }
        .searchable(text: $nameQuery, placement: .toolbar, prompt: "Name or Cuisine")
        .searchSuggestions { searchSuggestions }
        .onSubmit(of: .search) { findPlacesServing() }
        .onChange(of: nameQuery) { _, newValue in
            if let servingQuery, newValue.trimmingCharacters(in: .whitespaces).lowercased() != servingQuery.lowercased() {
                self.servingQuery = nil
                servingIDs = []
            }
        }
        .task(id: ServingSearch(query: servingQuery, bounds: servingSearchBounds, keyRevision: googleKeyRevision)) {
            await runServingSearch()
        }
        .navigationTitle("CleanEater")
        .navigationSubtitle(subtitle(results))
        .onChange(of: selection) { _, newValue in
            if !newValue.isEmpty { showInspector = true }
        }
        .onChange(of: source) { _, newSource in
            if newSource == .pinned, viewMode == .map { fitMapToPins() }
        }
        .onChange(of: store.revision) {
            pins.update(using: { store.restaurant($0) })
        }
        .onChange(of: googleKeyRevision) {
            hasGoogleKey = !GooglePlacesKey.load().isEmpty
            store.resetGoogleErrors()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await store.syncIfStale() }
        }
        .task {
            await store.start()
        }
        .task(id: lookbackYears) {
            store.setLookbackYears(lookbackYears)
            pins.update(using: { store.restaurant($0) })
        }
        .task(id: GoogleLookup(ids: googleLookupIDs, keyRevision: googleKeyRevision, enabled: googleLookups)) {
            // Wait for the map to settle, so passing over an area doesn't look it up.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            store.loadGoogleDetails(for: googleLookupIDs, apiKey: GooglePlacesKey.load(), allowNetwork: googleLookups)
        }
        .task(id: GoogleLookup(ids: pins.ids, keyRevision: googleKeyRevision, enabled: googleLookups)) {
            await pins.loadGoogleDetails(apiKey: GooglePlacesKey.load(), allowNetwork: googleLookups)
        }
        .onChange(of: googleLookups) { _, enabled in
            if enabled { store.resetGoogleErrors() }
        }
    }

    // MARK: - What's shown

    /// The restaurants for the sidebar's choice, passing the filters (pins ignore them)
    /// and narrowed by the search field.
    private var results: [Restaurant] {
        let candidates: [Restaurant]
        switch source {
        case .pinned:
            return pins.restaurants.filter(matchesPinnedSearch)
        case .county:
            candidates = store.restaurants
        case .area:
            guard let bounds = visibleRegion?.bounds else { return [] }
            candidates = store.restaurants.filter { bounds.contains($0.coordinate) }
        }
        return candidates.filter { (pins.isPinned($0.id) || filters.passes($0)) && matchesSearch($0) }
    }

    /// The search field: a name match, or one Google says serves what was searched for.
    private func matchesSearch(_ restaurant: Restaurant) -> Bool {
        matchesName(restaurant) || servingIDs.contains(restaurant.id)
    }

    /// Why a restaurant is shown, when the search field is in use.
    private func matchReason(_ restaurant: Restaurant) -> String? {
        guard servingQuery != nil else { return nil }
        return matchesName(restaurant) ? "Name" : servingIDs.contains(restaurant.id) ? "Google" : nil
    }

    /// The map: the results plus every pin wherever it is, at most `maxMarkers`, pins and
    /// the best records first.
    private func mapResults(_ results: [Restaurant]) -> (shown: [Restaurant], total: Int) {
        var all = results
        if source != .pinned {
            let shown = Set(results.map(\.id))
            all += pins.restaurants.filter { !shown.contains($0.id) && matchesSearch($0) }
        }
        guard all.count > Self.maxMarkers else { return (all, all.count) }
        let ranked = all.sorted { a, b in
            let pa = pins.isPinned(a.id), pb = pins.isPinned(b.id)
            if pa != pb { return pa }
            return a.inspections.standing < b.inspections.standing
        }
        return (Array(ranked.prefix(Self.maxMarkers)), all.count)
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

    /// Pins are searched by name and by the cuisine Google already gave them, which is free.
    private func matchesPinnedSearch(_ restaurant: Restaurant) -> Bool {
        guard let servingQuery else { return matchesName(restaurant) }
        return matchesName(restaurant)
            || restaurant.matchedGoogle?.cuisine?.localizedCaseInsensitiveContains(servingQuery) == true
    }

    /// Where Google is asked: the visible map area, or all of King County. At most 60
    /// places come back, so a county-wide search of a common cuisine is incomplete.
    private var servingBounds: GeoBounds? {
        switch source {
        case .pinned: return nil
        case .county: return .kingCounty
        case .area: return visibleRegion?.bounds
        }
    }

    /// Return in the search field.
    private func findPlacesServing() {
        let query = nameQuery.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else { return }
        servingQuery = query
        servingSearchBounds = servingBounds
    }

    /// Runs when Return is pressed (or the key changes). To search a new area, move the
    /// map and press Return again; areas already searched this session cost nothing.
    private func runServingSearch() async {
        guard let query = servingQuery, let bounds = servingSearchBounds, hasGoogleKey, googleLookups else {
            servingIDs = []
            return
        }
        isSearchingGoogle = true
        defer { isSearchingGoogle = false }
        if let ids = await store.restaurants(serving: query, in: bounds, apiKey: GooglePlacesKey.load()) {
            servingIDs = ids
        }
    }

    @ViewBuilder
    private var searchSuggestions: some View {
        let query = nameQuery.trimmingCharacters(in: .whitespaces)
        if query.count >= 2, servingQuery == nil, source != .pinned {
            Button {
                findPlacesServing()
            } label: {
                Label("Find Places Serving \u{201c}\(query)\u{201d}", systemImage: "fork.knife")
            }
            .disabled(!hasGoogleKey || !googleLookups)
        }
    }

    /// Google is asked about whatever is selected, plus, when the map is zoomed in to a
    /// neighbourhood, the clean restaurants nearest its center, at most `maxAreaLookups`.
    /// Pins are looked up separately. Zoomed out, nothing is looked up automatically:
    /// a city's worth of clean restaurants would be over a thousand paid requests.
    private var googleLookupIDs: Set<Restaurant.ID> {
        var ids = selection
        guard let region = visibleRegion, region.span.latitudeDelta <= Self.maxLookupSpan else { return ids }
        let bounds = region.bounds
        let center = Coordinate(latitude: region.center.latitude, longitude: region.center.longitude)
        let nearest = store.restaurants
            .filter { $0.inspections.isClean && bounds.contains($0.coordinate) }
            .sorted { $0.coordinate.distance(to: center) < $1.coordinate.distance(to: center) }
            .prefix(Self.maxAreaLookups)
        ids.formUnion(nearest.map(\.id))
        return ids
    }

    /// About 4 km top to bottom.
    private static let maxLookupSpan = 0.04
    private static let maxAreaLookups = 40

    /// The restaurants for some IDs, from King County's data or the pins.
    private func restaurants(_ ids: Set<Restaurant.ID>) -> [Restaurant] {
        ids.compactMap { store.restaurant($0) ?? pins.restaurant($0) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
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

    private func subtitle(_ results: [Restaurant]) -> String {
        guard store.hasData else { return "" }
        var count: String
        switch source {
        case .pinned:
            let total = pins.restaurants.count
            count = results.count < total
                ? "\(results.count) of \(total) pinned match \u{201c}\(nameQuery)\u{201d}"
                : "\(total) pinned restaurant\(total == 1 ? "" : "s")"
        case .county:
            count = "\(results.count) in King County"
        case .area:
            count = "\(results.count) on the map"
        }
        if let servingQuery {
            count += isSearchingGoogle
                ? " \u{00b7} asking Google about \u{201c}\(servingQuery)\u{201d}\u{2026}"
                : " \u{00b7} named or serving \u{201c}\(servingQuery)\u{201d}"
        }
        guard let updated = store.dataUpdated else { return count }
        let age = updated.formatted(.relative(presentation: .named))
        return "\(count) \u{00b7} King County data updated \(age)"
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
    private var firstLaunch: some View {
        if let error = store.syncError, !store.isSyncing {
            ContentUnavailableView {
                Label("Couldn\u{2019}t Download King County Data", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("Try Again") { Task { await store.sync(force: true) } }
            }
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Downloading King County inspection data\u{2026}")
                    .font(.headline)
                Text("This happens once. Afterwards only changes are fetched.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func content(_ results: [Restaurant]) -> some View {
        switch viewMode {
        case .map:
            let markers = mapResults(results)
            RestaurantMapView(
                restaurants: markers.shown,
                pinnedIDs: pins.ids,
                selection: mapSelection,
                cameraPosition: $cameraPosition,
                visibleRegion: $visibleRegion,
                note: markers.shown.count < markers.total
                    ? "Showing \(markers.shown.count) of \(markers.total) \u{2014} zoom in to see all"
                    : nil
            )
        case .list where source == .pinned && pins.restaurants.isEmpty:
            ContentUnavailableView(
                "No Pinned Restaurants",
                systemImage: "pin",
                description: Text("Select a restaurant and press \u{2318}D to pin it.")
            )
        case .list:
            if results.isEmpty {
                ContentUnavailableView("No Matching Restaurants", systemImage: "fork.knife", description: Text(emptyDescription))
            } else {
                table(results)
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
            showOnMap: showOnMap,
            matchReason: matchReason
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
        if servingQuery != nil {
            return "Nothing here that passes the filters is named or, according to Google, serves \u{201c}\(nameQuery)\u{201d}. Try moving the map or loosening the filters."
        }
        if !nameQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            return source == .county
                ? "No King County business matching the filters has \u{201c}\(nameQuery)\u{201d} in its name. It may be registered under another name, such as its owner\u{2019}s company."
                : "No name here matches \u{201c}\(nameQuery)\u{201d}. Press Return to ask Google which places serve it, or choose All of King County to search names everywhere."
        }
        if source == .pinned { return "No pinned restaurant matches." }
        return "Nothing here passes the filters for the last \(lookbackYears) year\(lookbackYears == 1 ? "" : "s"). Loosen them in the sidebar, or move the map."
    }

    @ViewBuilder
    private var notice: some View {
        let message: String? = {
            guard store.hasData else { return nil }
            if let error = store.syncError { return "Couldn\u{2019}t update King County data: \(error)" }
            if let error = store.googleErrorMessage { return error }
            if !googleLookups { return "Google lookups are off \u{2014} showing only saved cuisine, rating and price." }
            return hasGoogleKey ? nil : "Add a Google Places API key in Settings (\u{2318},) to see cuisine, rating and price."
        }()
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
                Task { await store.sync(force: true) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(store.isSyncing)
            .help("Fetch the latest King County inspection data (\u{2318}R)")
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

    private struct ServingSearch: Equatable {
        let query: String?
        let bounds: GeoBounds?
        let keyRevision: String
    }

    private struct GoogleLookup: Equatable {
        let ids: Set<Restaurant.ID>
        let keyRevision: String
        let enabled: Bool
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
        .environment(RestaurantStore(lookbackYears: 2))
        .environment(PinnedStore())
}
