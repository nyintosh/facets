import MapKit
import SwiftUI

/// The Simulate Route window: every device of the tab in front moves from one place to another along the way Apple
/// Maps finds, reporting a position a second with its heading and speed, as a phone's GPS does on the move.
struct RouteView: View {
    static let windowID = "route"

    @Environment(Facets.self) private var facets
    @State private var from = ""
    @State private var to = ""
    @State private var travel = Route.Travel.walking
    @State private var camera = MapCameraPosition.automatic
    @State private var finding = false
    @State private var problem: String?

    var body: some View {
        @Bindable var facets = facets
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("From", text: $from, prompt: Text("Start"))
                    .onSubmit(find)
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("To", text: $to, prompt: Text("End"))
                    .onSubmit(find)
                Picker("Travel", selection: $travel) {
                    ForEach(Route.Travel.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("How the device travels")
            }
            .textFieldStyle(.roundedBorder)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            Map(position: $camera) {
                if let route = facets.simulatedRoute, let start = route.points.first, let end = route.points.last {
                    MapPolyline(coordinates: route.points)
                        .stroke(.tint, lineWidth: 5)
                    Marker(route.from, coordinate: start)
                        .tint(.green)
                    Marker(route.to, systemImage: "flag.checkered", coordinate: end)
                        .tint(.red)
                    if let position = facets.emulatedLocation {
                        Annotation(route.travel.rawValue, coordinate: CLLocationCoordinate2D(latitude: position.latitude, longitude: position.longitude), anchor: .center) {
                            Circle()
                                .fill(.blue)
                                .stroke(.white, lineWidth: 3)
                                .frame(width: 18, height: 18)
                                .shadow(radius: 2)
                        }
                        .annotationTitles(.hidden)
                    }
                }
            }
            .overlay {
                if facets.simulatedRoute == nil, !finding {
                    ContentUnavailableView("No Route", systemImage: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath", description: Text("Enter where the devices start and end, then press Return."))
                        .background(.background)
                }
            }
            Divider()
            HStack(spacing: 10) {
                Button(facets.routePlaying ? "Pause" : "Play", systemImage: facets.routePlaying ? "pause.fill" : "play.fill") {
                    facets.routePlaying ? facets.pauseRoute() : facets.playRoute()
                }
                .labelStyle(.iconTarget(22))
                .contentTransition(.symbolEffect(.replace))
                .help(facets.routePlaying ? "Pause" : "Play")
                .disabled(facets.simulatedRoute == nil)
                Button("Stop", systemImage: "stop.fill", action: facets.stopRoute)
                    .labelStyle(.iconTarget(22))
                    .help("Stop, and give the devices back their location")
                    .disabled(facets.simulatedRoute == nil)
                if finding {
                    ProgressView()
                        .controlSize(.small)
                    Text("Finding the way…")
                        .foregroundStyle(.secondary)
                } else if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.secondary)
                } else if let route = facets.simulatedRoute {
                    Text(progress(of: route))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                Picker("Speed", selection: $facets.routeRate) {
                    ForEach(Facets.routeRates, id: \.self) { Text("\($0.formatted())×").tag($0) }
                }
                .fixedSize()
                .help("How many times faster than real time")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .onAppear {
            if let route = facets.simulatedRoute {
                from = route.from
                to = route.to
                travel = route.travel
            }
        }
        .onChange(of: travel) {
            if travel != facets.simulatedRoute?.travel { find() }
        }
        .onChange(of: facets.simulatedRoute?.id, initial: true) {
            guard let route = facets.simulatedRoute else { return }
            let bounds = MKPolyline(coordinates: route.points, count: route.points.count).boundingMapRect
            camera = .rect(bounds.insetBy(dx: -bounds.width * 0.15 - 500, dy: -bounds.height * 0.15 - 500))
        }
    }

    /// Finds the way once both places are given, and starts the devices along it.
    private func find() {
        guard !from.isEmpty, !to.isEmpty else { return }
        finding = true
        problem = nil
        Task {
            do {
                facets.simulate(try await Route.find(from: from, to: to, travel: travel))
            } catch {
                problem = error.localizedDescription
            }
            finding = false
        }
    }

    private func progress(of route: Route) -> String {
        let travelled = min(facets.routeElapsed * route.speed, route.length)
        let distance = { (metres: Double) in Measurement(value: metres, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road)) }
        let left = Duration.seconds((route.duration - facets.routeElapsed) / facets.routeRate)
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        if facets.routeElapsed >= route.duration {
            return "Arrived, \(distance(route.length))"
        }
        return "\(distance(travelled)) of \(distance(route.length)), \(left) left"
    }
}

/// View › Simulate Route…, and the item under Conditions.
struct RouteCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Simulate Route…") { openWindow(id: RouteView.windowID) }
    }
}

extension Route.Travel {
    var symbol: String {
        switch self {
        case .walking: "figure.walk"
        case .cycling: "bicycle"
        case .driving: "car.fill"
        }
    }

    var transportType: MKDirectionsTransportType {
        switch self {
        case .walking: .walking
        case .cycling: .cycling
        case .driving: .automobile
        }
    }
}

extension Route {
    /// Finds the way between two places by Apple Maps' directions, at the pace Apple Maps expects. A place is a name
    /// or an address, searched for as in Maps, or "latitude, longitude".
    static func find(from: String, to: String, travel: Travel) async throws -> Route {
        let start = try await place(from)
        let end = try await place(to)
        let request = MKDirections.Request()
        request.source = start
        request.destination = end
        request.transportType = travel.transportType
        let response: MKDirections.Response
        do {
            response = try await MKDirections(request: request).calculate()
        } catch {
            throw Problem(errorDescription: "Apple Maps found no \(travel.rawValue.lowercased()) way between these places.")
        }
        guard let way = response.routes.first, way.expectedTravelTime > 0 else {
            throw Problem(errorDescription: "Apple Maps found no \(travel.rawValue.lowercased()) way between these places.")
        }
        var points = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: way.polyline.pointCount)
        way.polyline.getCoordinates(&points, range: NSRange(location: 0, length: way.polyline.pointCount))
        return Route(from: start.name ?? from, to: end.name ?? to, travel: travel, points: points, speed: way.distance / way.expectedTravelTime)
    }

    private static func place(_ text: String) async throws -> MKMapItem {
        let numbers = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        if numbers.count == 2, CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: numbers[0], longitude: numbers[1])) {
            let item = MKMapItem(location: CLLocation(latitude: numbers[0], longitude: numbers[1]), address: nil)
            item.name = text
            return item
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            throw Problem(errorDescription: "Apple Maps found no place named “\(text)”.")
        }
        return item
    }

    struct Problem: LocalizedError {
        let errorDescription: String?
    }
}

extension Facets {
    /// The speeds a route can be travelled at, in times real time.
    static let routeRates: [Double] = [1, 2, 5, 10, 20]

    /// Starts every device along a route from its start.
    func simulate(_ route: Route) {
        simulatedRoute = route
        routeElapsed = 0
        playRoute()
    }

    /// Moves the devices on along the route, a position a second; from the start again once they've arrived.
    func playRoute() {
        guard let route = simulatedRoute else { return }
        if routeElapsed >= route.duration {
            routeElapsed = 0
        }
        routePlaying = true
        moveDevices()
        routeMoves?.cancel()
        routeMoves = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                advanceRoute()
            }
        }
    }

    /// Holds the devices where they are on the route.
    func pauseRoute() {
        routeMoves?.cancel()
        routeMoves = nil
        routePlaying = false
    }

    /// Ends the route: the devices go back to the place from Conditions, or this Mac's location.
    func stopRoute() {
        pauseRoute()
        simulatedRoute = nil
        routeElapsed = 0
        moveDevices()
    }

    private func advanceRoute() {
        guard let route = simulatedRoute else { return pauseRoute() }
        routeElapsed = min(routeElapsed + routeRate, route.duration)
        moveDevices()
        if routeElapsed >= route.duration {
            pauseRoute()
        }
    }

    private func moveDevices() {
        for pane in panes {
            applyLocation(to: pane.id)
        }
    }
}
