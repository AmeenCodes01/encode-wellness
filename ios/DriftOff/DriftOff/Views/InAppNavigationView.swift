import CoreLocation
import MapKit
import SwiftUI

struct InAppNavigationView: View {
    let stop: RestStop
    var onStepChanged: (String) -> Void
    var onOpenAppleMaps: () -> Void
    var onArrived: () -> Void

    @State private var route: MKRoute?
    @State private var position: MapCameraPosition = .userLocation(followsHeading: true, fallback: .automatic)
    @State private var stepIndex = 0
    @State private var distanceToTurn: CLLocationDistance?
    @State private var remaining: TimeInterval?
    @State private var routeFailed = false
    @State private var closestToTurn: CLLocationDistance = .infinity
    @State private var arrived = false

    var body: some View {
        ZStack {
            Map(position: $position) {
                UserAnnotation()
                Marker(stop.name, systemImage: "cup.and.saucer.fill", coordinate: stop.mapItem.placemark.coordinate)
                    .tint(DG.breakBg)
                if let route {
                    MapPolyline(route.polyline)
                        .stroke(DG.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                }
            }
            .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .ignoresSafeArea()

            VStack(spacing: 12) {
                HStack {
                    Spacer()
                    Button(action: onArrived) {
                        Image(systemName: "xmark")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(DG.text)
                            .frame(width: 48, height: 48)
                            .background(DG.bg.opacity(0.94))
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Close navigation")
                }
                instructionBanner
                Spacer()
                bottomCard
            }
            .padding(16)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .task { await run() }
    }

    private var instructionBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: maneuverIcon)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(DG.onColor)
                .frame(width: 56, height: 56)
                .background(DG.accent)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if let distanceToTurn {
                    Text(Self.distanceLabel(distanceToTurn))
                        .font(AppFont.fixedTitle(30))
                        .foregroundStyle(DG.text)
                }
                Text(nextInstruction)
                    .font(AppFont.fixed(19))
                    .foregroundStyle(DG.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(DG.bg.opacity(0.94))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }

    private var bottomCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(stop.name).font(AppFont.fixed(20)).foregroundStyle(DG.text).lineLimit(1)
                    Text(remainingText).font(AppFont.fixed(15)).foregroundStyle(DG.muted)
                }
                Spacer()
            }
            HStack(spacing: 10) {
                Button(action: onOpenAppleMaps) {
                    Text("Apple Maps")
                        .font(AppFont.fixed(17))
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .foregroundStyle(DG.accent)
                        .overlay(RoundedRectangle(cornerRadius: DG.buttonRadius).stroke(DG.accent, lineWidth: 2))
                        .contentShape(Rectangle())
                }
                Button(action: onArrived) {
                    Text("I've arrived")
                        .font(AppFont.fixed(17))
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .background(DG.accent)
                        .foregroundStyle(DG.onColor)
                        .clipShape(RoundedRectangle(cornerRadius: DG.buttonRadius))
                }
            }
        }
        .padding(16)
        .background(DG.bg.opacity(0.94))
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private var steps: [MKRoute.Step] {
        route?.steps.filter { !$0.instructions.isEmpty || $0.distance > 0 } ?? []
    }

    private var nextInstruction: String {
        if routeFailed { return "No route found. Tap Apple Maps for directions." }
        guard route != nil else { return "Finding the route…" }
        let next = stepIndex + 1
        if next < steps.count, !steps[next].instructions.isEmpty { return steps[next].instructions }
        return "Arrive at \(stop.name)"
    }

    private var maneuverIcon: String {
        let text = nextInstruction.lowercased()
        if text.hasPrefix("arrive") || text.contains("destination") { return "mappin.and.ellipse" }
        if text.contains("u-turn") { return "arrow.uturn.left" }
        if text.contains("roundabout") { return "arrow.triangle.turn.up.right.circle" }
        if text.contains("left") { return text.contains("slight") || text.contains("keep") ? "arrow.up.left" : "arrow.turn.up.left" }
        if text.contains("right") { return text.contains("slight") || text.contains("keep") ? "arrow.up.right" : "arrow.turn.up.right" }
        return "arrow.up"
    }

    private var remainingText: String {
        guard let remaining else { return "\(stop.etaMinutes) min away" }
        let minutes = max(1, Int((remaining / 60).rounded()))
        return "\(minutes) min away"
    }

    private func run() async {
        let request = MKDirections.Request()
        request.source = MKMapItem.forCurrentLocation()
        request.destination = stop.mapItem
        request.transportType = .automobile
        route = try? await MKDirections(request: request).calculate().routes.first
        remaining = route?.expectedTravelTime
        stepIndex = 0
        if route == nil {
            routeFailed = true
            onStepChanged("I couldn't find a route there. Use Apple Maps, or stop at the next safe place")
            return
        }
        onStepChanged(nextInstruction)

        do {
            for try await update in CLLocationUpdate.liveUpdates(.automotiveNavigation) {
                guard let location = update.location else { continue }
                advance(with: location)
            }
        } catch {}
    }

    private func advance(with location: CLLocation) {
        guard route != nil, !steps.isEmpty, !arrived else { return }
        let destination = CLLocation(latitude: stop.mapItem.placemark.coordinate.latitude, longitude: stop.mapItem.placemark.coordinate.longitude)
        if location.distance(from: destination) < 40 {
            arrived = true
            onArrived()
            return
        }
        var index = min(stepIndex, steps.count - 1)
        var distance = Self.distance(from: location, toEndOf: steps[index])
        let passedTurn = closestToTurn < 150 && distance > closestToTurn + 40
        let speedSlack = max(40, location.speed > 0 ? location.speed * 1.5 : 40)
        if distance < speedSlack || passedTurn {
            while index < steps.count - 1 {
                index += 1
                distance = Self.distance(from: location, toEndOf: steps[index])
                if distance >= speedSlack { break }
            }
            closestToTurn = .infinity
        }
        closestToTurn = min(closestToTurn, distance)
        distanceToTurn = distance
        let left = steps[index...].dropFirst().reduce(distance) { $0 + $1.distance }
        if let route, route.distance > 0 {
            remaining = route.expectedTravelTime * (left / route.distance)
        }
        if index != stepIndex {
            stepIndex = index
            onStepChanged("In \(Self.distanceLabel(distance)), \(nextInstruction)")
        }
    }

    private static func distance(from location: CLLocation, toEndOf step: MKRoute.Step) -> CLLocationDistance {
        let count = step.polyline.pointCount
        guard count > 0 else { return 0 }
        let end = step.polyline.points()[count - 1].coordinate
        return location.distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
    }

    static func distanceLabel(_ meters: CLLocationDistance) -> String {
        if meters >= 1000 { return String(format: "%.1f km", meters / 1000) }
        return "\(Int((meters / 10).rounded()) * 10) m"
    }
}
