import MapKit
import SwiftUI

/// Restaurants on a map, updating as it's panned and zoomed. Markers are green for clean,
/// blue for Excellent but not clean, orange otherwise; pinned ones show a pin.
struct RestaurantMapView: View {
    let restaurants: [Restaurant]
    let pinnedIDs: Set<Restaurant.ID>
    @Binding var selection: Restaurant.ID?
    /// Owned by the parent so the map keeps its place when switching views.
    @Binding var cameraPosition: MapCameraPosition
    @Binding var visibleRegion: MKCoordinateRegion?
    /// Shown over the map, e.g. when there are too many restaurants to show them all.
    let note: String?

    var body: some View {
        ZStack(alignment: .top) {
            Map(position: $cameraPosition, selection: $selection) {
                ForEach(restaurants) { restaurant in
                    let standing = restaurant.inspections.standing
                    let symbol = pinnedIDs.contains(restaurant.id) ? "pin.fill" : StatusBadge.symbol(standing)
                    Marker(restaurant.displayName, systemImage: symbol, coordinate: restaurant.coordinate.clLocationCoordinate)
                        .tint(StatusBadge.color(standing))
                        .tag(restaurant.id)
                }
            }
            // Apple's own restaurant icons would sit on top of ours and confuse things.
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .mapControls {
                MapZoomStepper()
                MapCompass()
                MapScaleView()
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

            if let note {
                Text(note)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 12)
            }
        }
    }
}
