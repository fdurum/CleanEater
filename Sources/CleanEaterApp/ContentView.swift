import MapKit
import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = SearchViewModel()
    @StateObject private var pinnedStore = PinnedStore()

    @AppStorage(SettingsKey.lookbackYears) private var lookbackYears = SettingsDefault.lookbackYears
    @AppStorage(SettingsKey.showAllResults) private var showAllResults = SettingsDefault.showAllResults
    @AppStorage(SettingsKey.riskCategories) private var riskCategories = SettingsDefault.riskCategories
    @AppStorage(SettingsKey.requireFullHistory) private var requireFullHistory = SettingsDefault.requireFullHistory
    @AppStorage(SettingsKey.minimumRating) private var minimumRating = SettingsDefault.minimumRating
    @AppStorage(SettingsKey.priceLevels) private var priceLevels = SettingsDefault.priceLevels
    @AppStorage(SettingsKey.mapPinnedOnly) private var mapPinnedOnly = false
    @AppStorage(SettingsKey.googlePlacesKeyRevision) private var googlePlacesKeyRevision = ""
    @State private var hasGooglePlacesKey = !GooglePlacesKey.load().isEmpty

    @State private var sortOrder: [KeyPathComparator<CleanRestaurantResult>] = []
    @State private var showInspector = false
    @State private var viewMode: ResultsViewMode = .map
    @State private var cameraPosition: MapCameraPosition = .region(SavedMapRegion.load() ?? RestaurantMapView.initialRegion)
    @State private var visibleRegion: MKCoordinateRegion? = SavedMapRegion.load() ?? RestaurantMapView.initialRegion

    /// Results Google is asked about: everything passing the filters except rating and
    /// price, since those only arrive from the lookups.
    private var visibleResults: [CleanRestaurantResult] {
        viewModel.results.filter(passesNonRatingFilters)
    }

    private func passesNonRatingFilters(_ result: CleanRestaurantResult) -> Bool {
        (showAllResults || result.summary.isClean)
            && passesRiskFilter(result)
            && (!requireFullHistory || result.summary.historyCoversWindow)
    }

    private func passesFilters(_ result: CleanRestaurantResult) -> Bool {
        passesNonRatingFilters(result) && passesRatingFilter(result) && passesPriceFilter(result)
    }

    private var allPriceLevelsSelected: Bool {
        (1...4).allSatisfy { priceLevels.contains(String($0)) }
    }

    /// Free counts as $. A place with no known price is only hidden once the filter is narrowed.
    private func passesPriceFilter(_ result: CleanRestaurantResult) -> Bool {
        guard let level = result.priceLevel else { return allPriceLevelsSelected }
        return priceLevels.contains(String(max(level, 1)))
    }

    private func priceLevelBinding(_ level: Int) -> Binding<Bool> {
        Binding(
            get: { priceLevels.contains(String(level)) },
            set: { isOn in
                var selected = Set(priceLevels.map { String($0) })
                if isOn { selected.insert(String(level)) } else { selected.remove(String(level)) }
                priceLevels = selected.sorted().joined()
            }
        )
    }

    private var priceMenuTitle: String {
        if allPriceLevelsSelected { return "Price: Any" }
        let selected = (1...4).filter { priceLevels.contains(String($0)) }.map(GoogleLabels.priceSymbol)
        return selected.isEmpty ? "Price: None" : "Price: \(selected.joined(separator: ", "))"
    }

    /// With a minimum set, places without a Google rating (yet) are hidden.
    private func passesRatingFilter(_ result: CleanRestaurantResult) -> Bool {
        guard minimumRating > 0 else { return true }
        guard let rating = result.rating else { return false }
        return rating >= minimumRating
    }

    private static let ratingOptions: [Double] = [3.5, 4.0, 4.5]

    private var ratingMenuTitle: String {
        minimumRating > 0 ? "Rating: \(minimumRating.formatted(.number.precision(.fractionLength(1))))+" : "Rating: Any"
    }

    /// The search results that pass the filters. Pinned restaurants within the search
    /// ignore the filters.
    private var searchedResults: [CleanRestaurantResult] {
        viewModel.results.filter { pinnedStore.isPinned($0.id) || passesFilters($0) }
    }

    /// What the Map shows: the search results plus every pinned restaurant, wherever it is.
    private var displayedResults: [CleanRestaurantResult] {
        let shownIDs = Set(searchedResults.map(\.id))
        return searchedResults + pinnedStore.pinned.filter { !shownIDs.contains($0.id) }
    }

    /// The List shows only the search; the Pinned view shows every pin.
    private var tableResults: [CleanRestaurantResult] {
        viewMode == .pinned ? pinnedStore.pinned : searchedResults
    }

    private var selectedResult: CleanRestaurantResult? {
        guard let selection = viewModel.selection else { return nil }
        return viewModel.results.first { $0.id == selection }
            ?? pinnedStore.pinned.first { $0.id == selection }
    }

    private func togglePin(_ id: CleanRestaurantResult.ID) {
        let result = viewModel.results.first { $0.id == id } ?? pinnedStore.pinned.first { $0.id == id }
        if let result { pinnedStore.toggle(result) }
    }

    private var allRiskCategoriesSelected: Bool {
        (1...3).allSatisfy { riskCategories.contains(String($0)) }
    }

    /// A business with no known category is only hidden once the filter is narrowed.
    private func passesRiskFilter(_ result: CleanRestaurantResult) -> Bool {
        guard let category = result.riskCategory else { return allRiskCategoriesSelected }
        return riskCategories.contains(String(category))
    }

    private func riskCategoryBinding(_ category: Int) -> Binding<Bool> {
        Binding(
            get: { riskCategories.contains(String(category)) },
            set: { isOn in
                var selected = Set(riskCategories.map { String($0) })
                if isOn { selected.insert(String(category)) } else { selected.remove(String(category)) }
                riskCategories = selected.sorted().joined()
            }
        )
    }

    private var cuisineNotice: String? {
        guard !viewModel.results.isEmpty else { return nil }
        if let message = viewModel.cuisineErrorMessage { return message }
        if !hasGooglePlacesKey {
            return "Add a Google Places API key in Settings (⌘,) to see cuisine, rating and price."
        }
        return nil
    }

    private struct CuisineLoadKey: Equatable {
        let ids: [String]
        let keyRevision: String
    }

    private var riskMenuTitle: String {
        if allRiskCategoriesSelected { return "Risk: All" }
        let selected = (1...3).filter { riskCategories.contains(String($0)) }.map(RiskCategoryLabel.numeral)
        return selected.isEmpty ? "Risk: None" : "Risk: \(selected.joined(separator: ", "))"
    }

    var body: some View {
        NavigationStack {
            Group {
                switch viewMode {
                case .list, .pinned:
                    resultsList
                case .map:
                    RestaurantMapView(
                        viewModel: viewModel,
                        results: mapPinnedOnly ? pinnedStore.pinned : displayedResults,
                        pinnedOnly: $mapPinnedOnly,
                        pinnedIDs: pinnedStore.pinnedIDs,
                        onTogglePin: togglePin,
                        lookbackYears: lookbackYears,
                        cameraPosition: $cameraPosition,
                        visibleRegion: $visibleRegion
                    )
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let cuisineNotice {
                    Label(cuisineNotice, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.thinMaterial, in: Capsule())
                        .padding(.bottom, 10)
                }
            }
            .onChange(of: viewModel.results) { _, results in
                pinnedStore.update(from: results)
            }
            .task(id: lookbackYears) {
                await pinnedStore.refresh(lookbackYears: lookbackYears)
            }
            .task(id: CuisineLoadKey(ids: pinnedStore.pinned.map(\.id), keyRevision: googlePlacesKeyRevision)) {
                await pinnedStore.loadCuisines(apiKey: GooglePlacesKey.load())
            }
            .onChange(of: googlePlacesKeyRevision) {
                hasGooglePlacesKey = !GooglePlacesKey.load().isEmpty
            }
            .task(id: CuisineLoadKey(ids: visibleResults.map(\.id), keyRevision: googlePlacesKeyRevision)) {
                await viewModel.loadCuisines(for: visibleResults.map(\.id), apiKey: GooglePlacesKey.load())
            }
            .navigationTitle("CleanEater")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Picker("View", selection: $viewMode) {
                        ForEach(ResultsViewMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                ToolbarItem(placement: .automatic) {
                    let isPinned = viewModel.selection.map(pinnedStore.isPinned) ?? false
                    Button {
                        if let selection = viewModel.selection { togglePin(selection) }
                    } label: {
                        Label(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin")
                    }
                    .keyboardShortcut("d", modifiers: .command)
                    .disabled(viewModel.selection == nil)
                    .help(isPinned ? "Unpin this restaurant (⌘D)" : "Pin this restaurant so it stays on the map and list (⌘D)")
                }
                ToolbarItem(placement: .automatic) {
                    Menu(riskMenuTitle) {
                        ForEach(1...3, id: \.self) { category in
                            Toggle(RiskCategoryLabel.description(category), isOn: riskCategoryBinding(category))
                        }
                    }
                    .help("King County's risk category: I is lowest (e.g. pre-packaged food), III is highest (complex cooking).")
                }
                ToolbarItem(placement: .automatic) {
                    Menu(ratingMenuTitle) {
                        Picker("Minimum Google Rating", selection: $minimumRating) {
                            Text("Any Rating").tag(0.0)
                            ForEach(Self.ratingOptions, id: \.self) { option in
                                Text("\(option.formatted(.number.precision(.fractionLength(1)))) Stars and Up").tag(option)
                            }
                        }
                        .pickerStyle(.inline)
                    }
                    .help("Minimum Google user rating. Places without a rating are hidden while this is set.")
                }
                ToolbarItem(placement: .automatic) {
                    Menu(priceMenuTitle) {
                        ForEach(1...4, id: \.self) { level in
                            Toggle(GoogleLabels.priceDescription(level), isOn: priceLevelBinding(level))
                        }
                    }
                    .help("Google price level. Places without a known price are hidden once you narrow this.")
                }
                ToolbarItem(placement: .automatic) {
                    Toggle("Full History Only", isOn: $requireFullHistory)
                        .toggleStyle(.checkbox)
                        .help("Hide places first inspected after the lookback window began, such as newly opened restaurants, whose record doesn't cover the whole window yet.")
                }
                ToolbarItem(placement: .automatic) {
                    Toggle("Show All Results", isOn: $showAllResults)
                        .toggleStyle(.checkbox)
                        .help("When off, only restaurants meeting the clean bar are shown.")
                }
            }
        }
        .inspector(isPresented: $showInspector) {
            if let selected = selectedResult {
                RestaurantDetailView(
                    result: selected,
                    isPinned: pinnedStore.isPinned(selected.id),
                    onTogglePin: { pinnedStore.toggle(selected) }
                )
            } else {
                ContentUnavailableView("No Selection", systemImage: "fork.knife.circle")
            }
        }
        .onChange(of: viewModel.selection) { _, newValue in
            showInspector = newValue != nil
        }
    }

    private enum ResultsViewMode: String, CaseIterable, Identifiable {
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

    @ViewBuilder
    private var resultsList: some View {
        if viewMode == .pinned, pinnedStore.pinned.isEmpty {
            ContentUnavailableView(
                "No Pinned Restaurants",
                systemImage: "pin",
                description: Text("Select a restaurant and click Pin (⌘D), or right-click it. Pinned restaurants stay on the map and list across searches.")
            )
        } else if viewMode != .pinned, let errorMessage = viewModel.errorMessage {
            ContentUnavailableView {
                Label("Search Problem", systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            }
        } else if tableResults.isEmpty, viewModel.results.isEmpty {
            ContentUnavailableView(
                "Nothing Searched Yet",
                systemImage: "map",
                description: Text("Switch to Map, move to the area you want, and click \u{201c}Search This Area.\u{201d} The results show up here too.")
            )
        } else if tableResults.isEmpty {
            ContentUnavailableView(
                "No Clean Restaurants Here",
                systemImage: "fork.knife",
                description: Text(emptyStateDescription)
            )
        } else {
            Table(tableResults.sorted(using: sortOrder), selection: $viewModel.selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.sortName) { result in
                    HStack(spacing: 4) {
                        Text(result.place.name)
                        if pinnedStore.isPinned(result.id) {
                            Image(systemName: "pin.fill")
                                .font(.caption)
                                .foregroundStyle(.yellow)
                                .accessibilityLabel("Pinned")
                        }
                    }
                }
                TableColumn("Cuisine", value: \.sortCuisine) { result in
                    Text(result.cuisine ?? "—")
                        .foregroundStyle(result.cuisine == nil ? .tertiary : .primary)
                }
                TableColumn("Address", value: \.sortAddress) { result in
                    Text(result.place.streetAddress ?? "—")
                        .foregroundStyle(.secondary)
                }
                TableColumn("Status", value: \.sortStatus) { result in
                    StatusBadge(summary: result.summary)
                }
                TableColumn("Risk", value: \.sortRisk) { result in
                    Text(result.riskCategory.map(RiskCategoryLabel.numeral) ?? "—")
                }
                .width(40)
                TableColumn("Inspections", value: \.summary.inspectionCount) { result in
                    Text("\(result.summary.inspectionCount)")
                }
                TableColumn("Rating", value: \.sortRating) { result in
                    if let rating = result.rating {
                        Text(GoogleLabels.rating(rating, count: result.ratingCount))
                    } else {
                        Text("—").foregroundStyle(.tertiary)
                    }
                }
                .width(min: 70, ideal: 80)
                TableColumn("Price", value: \.sortPrice) { result in
                    if let level = result.priceLevel {
                        Text(GoogleLabels.priceSymbol(level))
                    } else {
                        Text("—").foregroundStyle(.tertiary)
                    }
                }
                .width(45)
                TableColumn("Links") { result in
                    HStack(spacing: 10) {
                        if let businessID = result.summary.businessID,
                           let reportURL = KingCountyLink.inspectionReportURL(businessID: businessID) {
                            Link("Report", destination: reportURL)
                        }
                        if let googleURL = GoogleMapsLink.url(for: result) {
                            Link("Google", destination: googleURL)
                                .help("Open on Google Maps")
                        }
                        if let yelpURL = YelpLink.searchURL(for: result) {
                            Link("Yelp", destination: yelpURL)
                                .help("Search for it on Yelp")
                        }
                    }
                }
                .width(150)
            }
            .contextMenu(forSelectionType: CleanRestaurantResult.ID.self) { ids in
                if let id = ids.first, ids.count == 1 {
                    Button(pinnedStore.isPinned(id) ? "Unpin" : "Pin") { togglePin(id) }
                }
            }
        }
    }

    private var emptyStateDescription: String {
        let yearsPhrase = "\(lookbackYears) year\(lookbackYears == 1 ? "" : "s")"
        return "None of the places in this area had zero King County health-code violations and an \u{201c}Excellent\u{201d} grade in the last \(yearsPhrase). Turn on \u{201c}Show All Results\u{201d}, turn off \u{201c}Full History Only\u{201d}, or widen the Risk, Rating or Price filter to see more."
    }
}

/// Non-optional, comparable values for the list's sortable columns.
private extension CleanRestaurantResult {
    var sortName: String { place.name }
    var sortAddress: String { place.streetAddress ?? "" }
    /// Unknown cuisine sorts after every known one.
    var sortCuisine: String { cuisine ?? "\u{FFFF}" }
    /// Clean first, then by number of violations.
    var sortStatus: Int { summary.isClean ? 0 : 1 + summary.violationCount }
    /// Unknown sorts below Category I.
    var sortRisk: Int { riskCategory ?? 0 }
    /// Unrated sorts below every rating.
    var sortRating: Double { rating ?? -1 }
    /// Unknown sorts below free.
    var sortPrice: Int { priceLevel ?? -1 }
}

enum GoogleLabels {
    /// "4.6 (812)"
    static func rating(_ rating: Double, count: Int?) -> String {
        let value = rating.formatted(.number.precision(.fractionLength(1)))
        guard let count else { return value }
        return "\(value) (\(count.formatted()))"
    }

    static func priceSymbol(_ level: Int) -> String {
        level == 0 ? "Free" : String(repeating: "$", count: level)
    }

    static func priceDescription(_ level: Int) -> String {
        switch level {
        case 0: return "Free"
        case 1: return "$ \u{2014} Inexpensive"
        case 2: return "$$ \u{2014} Moderate"
        case 3: return "$$$ \u{2014} Expensive"
        default: return "$$$$ \u{2014} Very expensive"
        }
    }
}

enum RiskCategoryLabel {
    static func numeral(_ category: Int) -> String {
        switch category {
        case 1: return "I"
        case 2: return "II"
        case 3: return "III"
        default: return "\(category)"
        }
    }

    static func description(_ category: Int) -> String {
        switch category {
        case 1: return "Category I \u{2014} lowest risk"
        case 2: return "Category II"
        case 3: return "Category III \u{2014} highest risk"
        default: return "Category \(category)"
        }
    }
}

#Preview {
    ContentView()
}
