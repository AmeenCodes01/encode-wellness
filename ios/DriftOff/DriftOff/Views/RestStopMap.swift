import MapKit
import SwiftUI

struct RestStopMap: View {
    let stop: RestStop
    @State private var route: MKRoute?

    var body: some View {
        Map(initialPosition: .automatic, interactionModes: []) {
            UserAnnotation()
            Marker(stop.name, systemImage: icon, coordinate: stop.mapItem.placemark.coordinate)
                .tint(DG.breakBg)
            if let route {
                MapPolyline(route.polyline)
                    .stroke(DG.onColor, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: DG.radius))
        .overlay(RoundedRectangle(cornerRadius: DG.radius).stroke(DG.onColor.opacity(0.25), lineWidth: 2))
        .allowsHitTesting(false)
        .accessibilityLabel("Map to \(stop.name), \(stop.etaMinutes) minutes ahead")
        .task(id: stop.id) { await loadRoute() }
    }

    private var icon: String {
        switch stop.category {
        case "cafe": "cup.and.saucer.fill"
        case "gas station": "fuelpump.fill"
        default: "parkingsign"
        }
    }

    private func loadRoute() async {
        let request = MKDirections.Request()
        request.source = MKMapItem.forCurrentLocation()
        request.destination = stop.mapItem
        request.transportType = .automobile
        route = try? await MKDirections(request: request).calculate().routes.first
    }
}
