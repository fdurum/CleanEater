import MapKit
import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = SearchViewModel()

    @AppStorage(SettingsKey.lookbackYears) private var lookbackYears = SettingsDefault.lookbackYears
    @AppStorage(SettingsKey.showAllResults) private var showAllResults = SettingsDefault.showAllResults

    @State private var showInspector = false
    @State private var viewMode: ResultsViewMode = .map
    @State private var cameraPosition: MapCameraPosition = .region(RestaurantMapView.initialRegion)
    @State private var visibleRegion: MKCoordinateRegion? = RestaurantMapView.initialRegion

    private var visibleResults: [CleanRestaurantResult] {
        showAllResults ? viewModel.results : viewModel.results.filter(\.summary.isClean)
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
            Table(visibleResults, selection: $viewModel.selection) {
                TableColumn("Name") { result in
                    Text(result.place.name)
                }
                TableColumn("Address") { result in
                    Text(result.place.streetAddress ?? "—")
                        .foregroundStyle(.secondary)
                }
                TableColumn("Status") { result in
                    StatusBadge(summary: result.summary)
                }
                TableColumn("Inspections") { result in
                    Text("\(result.summary.inspectionCount)")
                }
                TableColumn("Report") { result in
                    if let businessID = result.summary.businessID,
                       let reportURL = KingCountyLink.inspectionReportURL(businessID: businessID) {
                        Link("View", destination: reportURL)
                    }
                }
                .width(60)
            }
        }
    }

    private var emptyStateDescription: String {
        let yearsPhrase = "\(lookbackYears) year\(lookbackYears == 1 ? "" : "s")"
        return "None of the places in this area had zero King County health-code violations and an \u{201c}Excellent\u{201d} grade in the last \(yearsPhrase). Turn on \u{201c}Show All Results\u{201d} to see them anyway."
    }
}

#Preview {
    ContentView()
}
