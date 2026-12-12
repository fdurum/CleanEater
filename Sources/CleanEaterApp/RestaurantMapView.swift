import MapKit
import SwiftUI

/// Browse mode: shows every result as a pin with a clean/not-clean badge underneath,
/// and lets the user re-run the search over whatever area they've panned/zoomed to.
/// "Search This Area" queries King County's own business map layer for the visible
/// bounding box (`ComplianceSearchService.browseCleanRestaurants`) — independent of
/// the cuisine/name search the Table view uses.
struct RestaurantMapView: View {
    @ObservedObject var viewModel: SearchViewModel
    let results: [CleanRestaurantResult]
    let lookbackYears: Int

    /// Seattle, so the map opens somewhere sensible (and with `visibleRegion` already
    /// populated) instead of `.automatic`'s blank/whole-world view when there are no
    /// pins yet to fit bounds around.
    private static let initialRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 47.6062, longitude: -122.3321),
        span: MKCoordinateSpan(latitudeDelta: 0.06, longitudeDelta: 0.09)
    )

    @State private var cameraPosition: MapCameraPosition
    @State private var visibleRegion: MKCoordinateRegion?

    init(viewModel: SearchViewModel, results: [CleanRestaurantResult], lookbackYears: Int) {
        self.viewModel = viewModel
        self.results = results
        self.lookbackYears = lookbackYears
        _cameraPosition = State(initialValue: .region(Self.initialRegion))
        _visibleRegion = State(initialValue: Self.initialRegion)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Map(position: $cameraPosition, selection: $viewModel.selection) {
                ForEach(results) { result in
                    Annotation(result.place.name, coordinate: result.place.coordinate.clLocationCoordinate) {
                        VStack(spacing: 4) {
                            Image(systemName: "mappin.circle.fill")
                                .font(.title2)
                                .foregroundStyle(result.summary.isClean ? Color.green : Color.orange)
                            CleanBadge(isClean: result.summary.isClean)
                        }
                    }
                    .tag(result.id)
                }
            }
            .onMapCameraChange { context in
                visibleRegion = context.region
            }

            if let errorMessage = viewModel.errorMessage {
                banner {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            } else {
                banner {
                    HStack(spacing: 8) {
                        searchThisAreaButton
                        if viewModel.browseWasTruncated {
                            Divider().frame(height: 14)
                            Text("Too many to show all — zoom in")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func banner(@ViewBuilder content: () -> some View) -> some View {
        content()
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.thinMaterial, in: Capsule())
            .padding(.top, 12)
    }

    private var searchThisAreaButton: some View {
        Button {
            guard let visibleRegion else { return }
            let bounds = visibleRegion.bounds
            Task {
                await viewModel.browse(bounds: bounds, lookbackYears: lookbackYears)
            }
        } label: {
            if viewModel.isSearching {
                ProgressView()
                    .controlSize(.small)
            } else {
                Label("Search This Area", systemImage: "arrow.clockwise")
            }
        }
        .buttonStyle(.borderless)
        .disabled(viewModel.isSearching || visibleRegion == nil)
    }
}

/// A compact clean/not-clean indicator sized for a map pin, distinct from
/// `StatusBadge` (which is sized for a table row and hardcodes its own font/label
/// style, so it can't be shrunk to fit here).
private struct CleanBadge: View {
    let isClean: Bool

    var body: some View {
        Image(systemName: isClean ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
            .font(.caption2)
            .foregroundStyle(isClean ? Color.green : Color.orange)
            .padding(4)
            .background(.thinMaterial, in: Circle())
    }
}

private extension Coordinate {
    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

private extension MKCoordinateRegion {
    var bounds: GeoBounds {
        GeoBounds(
            minLatitude: center.latitude - span.latitudeDelta / 2,
            minLongitude: center.longitude - span.longitudeDelta / 2,
            maxLatitude: center.latitude + span.latitudeDelta / 2,
            maxLongitude: center.longitude + span.longitudeDelta / 2
        )
    }
}
