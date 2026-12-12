import MapKit
import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = SearchViewModel()

    @AppStorage(SettingsKey.lookbackYears) private var lookbackYears = SettingsDefault.lookbackYears
    @AppStorage(SettingsKey.showAllResults) private var showAllResults = SettingsDefault.showAllResults
    @AppStorage(SettingsKey.riskCategories) private var riskCategories = SettingsDefault.riskCategories
    @AppStorage(SettingsKey.requireFullHistory) private var requireFullHistory = SettingsDefault.requireFullHistory
    @AppStorage(SettingsKey.googlePlacesKeyRevision) private var googlePlacesKeyRevision = ""
    @State private var hasGooglePlacesKey = !GooglePlacesKey.load().isEmpty

    @State private var sortOrder: [KeyPathComparator<CleanRestaurantResult>] = []
    @State private var showInspector = false
    @State private var viewMode: ResultsViewMode = .map
    @State private var cameraPosition: MapCameraPosition = .region(SavedMapRegion.load() ?? RestaurantMapView.initialRegion)
    @State private var visibleRegion: MKCoordinateRegion? = SavedMapRegion.load() ?? RestaurantMapView.initialRegion

    private var visibleResults: [CleanRestaurantResult] {
        viewModel.results.filter { result in
            (showAllResults || result.summary.isClean)
                && passesRiskFilter(result)
                && (!requireFullHistory || result.summary.historyCoversWindow)
        }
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
            return "Add a Google Places API key in Settings (⌘,) to see cuisines."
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
                case .list:
                    resultsList
                case .map:
                    RestaurantMapView(
                        viewModel: viewModel,
                        results: visibleResults,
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
                    Menu(riskMenuTitle) {
                        ForEach(1...3, id: \.self) { category in
                            Toggle(RiskCategoryLabel.description(category), isOn: riskCategoryBinding(category))
                        }
                    }
                    .help("King County's risk category: I is lowest (e.g. pre-packaged food), III is highest (complex cooking).")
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
            if let selected = viewModel.selectedResult {
                RestaurantDetailView(result: selected)
            } else {
                ContentUnavailableView("No Selection", systemImage: "fork.knife.circle")
            }
        }
        .onChange(of: viewModel.selection) { _, newValue in
            showInspector = newValue != nil
        }
    }

    private enum ResultsViewMode: String, CaseIterable, Identifiable {
        case list, map

        var id: Self { self }

        var title: String {
            switch self {
            case .list: return "List"
            case .map: return "Map"
            }
        }
    }

    @ViewBuilder
    private var resultsList: some View {
        if let errorMessage = viewModel.errorMessage {
            ContentUnavailableView {
                Label("Search Problem", systemImage: "exclamationmark.triangle")
            } description: {
                Text(errorMessage)
            }
        } else if viewModel.results.isEmpty {
            ContentUnavailableView(
                "Nothing Searched Yet",
                systemImage: "map",
                description: Text("Switch to Map, move to the area you want, and click \u{201c}Search This Area.\u{201d} The results show up here too.")
            )
        } else if visibleResults.isEmpty {
            ContentUnavailableView(
                "No Clean Restaurants Here",
                systemImage: "fork.knife",
                description: Text(emptyStateDescription)
            )
        } else {
            Table(visibleResults.sorted(using: sortOrder), selection: $viewModel.selection, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.sortName) { result in
                    Text(result.place.name)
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
                TableColumn("Links") { result in
                    HStack(spacing: 10) {
                        if let businessID = result.summary.businessID,
                           let reportURL = KingCountyLink.inspectionReportURL(businessID: businessID) {
                            Link("Report", destination: reportURL)
                        }
                        if let yelpURL = YelpLink.searchURL(name: result.place.name, address: result.place.streetAddress, city: result.place.city) {
                            Link("Yelp", destination: yelpURL)
                        }
                    }
                }
                .width(90)
            }
        }
    }

    private var emptyStateDescription: String {
        let yearsPhrase = "\(lookbackYears) year\(lookbackYears == 1 ? "" : "s")"
        return "None of the places in this area had zero King County health-code violations and an \u{201c}Excellent\u{201d} grade in the last \(yearsPhrase). Turn on \u{201c}Show All Results\u{201d}, turn off \u{201c}Full History Only\u{201d}, or widen the Risk filter to see more."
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
