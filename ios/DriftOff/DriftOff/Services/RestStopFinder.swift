import MapKit

struct RestStop: Identifiable {
    let id = UUID()
    let name: String
    let category: String
    let etaMinutes: Int
    let mapItem: MKMapItem

    func openDirections() {
        mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }
}

enum RestStopFinder {
    static func nearest(to location: CLLocation, radius: CLLocationDistance = 10_000) async -> RestStop? {
        async let poi = searchPOI(around: location, radius: radius)
        async let restAreas = searchText("rest area", around: location, radius: radius)
        let candidates = (await poi + (await restAreas))
            .filter { $0.location.distance(from: location) > 50 }
            .sorted { $0.location.distance(from: location) < $1.location.distance(from: location) }
            .prefix(5)

        var best: RestStop?
        for item in candidates {
            let request = MKDirections.Request()
            request.source = MKMapItem.forCurrentLocation()
            request.destination = item
            request.transportType = .automobile
            guard let eta = try? await MKDirections(request: request).calculateETA() else { continue }
            let minutes = max(1, Int((eta.expectedTravelTime / 60).rounded()))
            if best == nil || minutes < best!.etaMinutes {
                best = RestStop(name: item.name ?? "A stop", category: label(for: item), etaMinutes: minutes, mapItem: item)
            }
        }
        return best
    }

    private static func searchPOI(around location: CLLocation, radius: CLLocationDistance) async -> [MKMapItem] {
        let request = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: radius)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.cafe, .gasStation])
        return (try? await MKLocalSearch(request: request).start().mapItems) ?? []
    }

    private static func searchText(_ query: String, around location: CLLocation, radius: CLLocationDistance) async -> [MKMapItem] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
        return (try? await MKLocalSearch(request: request).start().mapItems) ?? []
    }

    private static func label(for item: MKMapItem) -> String {
        switch item.pointOfInterestCategory {
        case .cafe: "cafe"
        case .gasStation: "gas station"
        default: "rest stop"
        }
    }
}

private extension MKMapItem {
    var location: CLLocation {
        CLLocation(latitude: placemark.coordinate.latitude, longitude: placemark.coordinate.longitude)
    }
}
