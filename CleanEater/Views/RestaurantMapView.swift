import MapKit
import SwiftUI

/// Restaurants on a map, with "Search This Area" for the visible region.
struct RestaurantMapView: View {
    let restaurants: [Restaurant]
    let pinnedIDs: Set<Restaurant.ID>
    let search: SearchModel
    @Binding var selection: Restaurant.ID?
    @Binding var pinnedOnly: Bool
    /// Owned by the parent so the map keeps its place when switching views.
    @Binding var cameraPosition: MapCameraPosition
    @Binding var visibleRegion: MKCoordinateRegion?
    let togglePin: (Restaurant.ID) -> Void
    let searchArea: (GeoBounds) -> Void

    var body: some View {
        ZStack(alignment: .top) {
            Map(position: $cameraPosition, selection: $selection) {
                ForEach(restaurants) { restaurant in
                    let isPinned = pinnedIDs.contains(restaurant.id)
                    let isClean = restaurant.inspections.isClean
                    Annotation(restaurant.name, coordinate: restaurant.coordinate.clLocationCoordinate) {
                        VStack(spacing: 4) {
                            Image(systemName: isPinned ? "pin.circle.fill" : "mappin.circle.fill")
                                .font(.title2)
                                .foregroundStyle(isClean ? Color.green : Color.orange)
                                .overlay {
                                    if isPinned {
                                        Circle().strokeBorder(Color.yellow, lineWidth: 2)
                                    }
                                }
                            Image(systemName: isClean ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(isClean ? Color.green : Color.orange)
                                .padding(4)
                                .background(.thinMaterial, in: Circle())
                        }
                        .contextMenu {
                            Button(isPinned ? "Unpin" : "Pin") { togglePin(restaurant.id) }
                        }
                    }
                    .tag(restaurant.id)
                }
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                visibleRegion = context.region
                SavedMapRegion.save(context.region)
            }
            .onAppear {
                // After the user pans or zooms, the camera binding no longer holds a
                // region, so a rebuilt map would jump back to its default. Restore the
                // last region it reported.
                if let visibleRegion {
                    cameraPosition = .region(visibleRegion)
                }
            }

            banner
        }
    }

    private var banner: some View {
        Group {
            if let errorMessage = search.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            } else {
                HStack(spacing: 8) {
                    Button {
                        guard let visibleRegion else { return }
                        pinnedOnly = false
                        searchArea(visibleRegion.bounds)
                    } label: {
                        if search.isSearching {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Search This Area", systemImage: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(search.isSearching || visibleRegion == nil)

                    Divider().frame(height: 14)
                    Toggle("Pinned Only", isOn: $pinnedOnly)
                        .toggleStyle(.checkbox)
                        .help("Show only your pinned restaurants. Your search results come back when you uncheck this.")

                    if search.wasTruncated, !pinnedOnly {
                        Divider().frame(height: 14)
                        Text("Too many to show all — zoom in")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.thinMaterial, in: Capsule())
        .padding(.top, 12)
    }
}
