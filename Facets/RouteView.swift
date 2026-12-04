import MapKit
import SwiftUI

/// The Simulate Route window, laid out as Maps' directions: where the devices start and end, searched with
/// suggestions or clicked on the map, how they travel, and the way Apple Maps finds. Start moves every device of the
/// tab in front along it, reporting a position a second with its heading and speed, as a phone's GPS does.
struct RouteView: View {
    static let windowID = "route"

    enum End {
        case start
        case end
    }

    /// The two places and the travel a found way was found for.
    private struct Ends: Equatable {
        let start: MKMapItem?
        let end: MKMapItem?
        let travel: Route.Travel
    }

    @Environment(Facets.self) private var facets
    @State private var startText = ""
    @State private var endText = ""
    @State private var start: MKMapItem?
    @State private var end: MKMapItem?
    @State private var travel = Route.Travel.walking
    @State private var found: Route?
    @State private var foundFor: Ends?
    @State private var finding = false
    @State private var problem: String?
    /// The field the suggestions are for, while its text is being typed.
    @State private var searching: End?
    @State private var suggestions = PlaceSuggestions()
    @FocusState private var editing: End?
    @State private var camera = MapCameraPosition.userLocation(fallback: .automatic)
    @State private var visible: MKCoordinateRegion?
    @State private var pointer = Pointer()

    private final class Pointer {
        var point: CGPoint?
    }

    private var ends: Ends {
        Ends(start: start, end: end, travel: travel)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 420)
        } detail: {
            map
        }
        .onAppear {
            // The route the devices are on, if any, shows as it was found.
            guard let route = facets.simulatedRoute, let first = route.points.first, let last = route.points.last else { return }
            start = Self.item(at: first, named: route.from)
            end = Self.item(at: last, named: route.to)
            startText = route.from
            endText = route.to
            travel = route.travel
            found = route
            foundFor = ends
            fit()
        }
        .task(id: ends) {
            await find()
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                VStack(spacing: 6) {
                    field(.start)
                    field(.end)
                }
                Button("Swap Start and End", systemImage: "arrow.up.arrow.down") {
                    swap(&start, &end)
                    swap(&startText, &endText)
                }
                .labelStyle(.iconTarget(22))
                .buttonStyle(.borderless)
                .help("Swap Start and End")
                .disabled(start == nil && end == nil)
            }
            Picker("Travel", selection: $travel) {
                ForEach(Route.Travel.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Divider()
            if let searching, !suggestions.results.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(suggestions.results, id: \.self) { suggestion in
                            Button {
                                choose(suggestion, for: searching)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(suggestion.title)
                                        .lineLimit(1)
                                    if !suggestion.subtitle.isEmpty {
                                        Text(suggestion.subtitle)
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            } else if finding {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Finding the way…")
                        .foregroundStyle(.secondary)
                }
            } else if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.secondary)
            } else if let found {
                summary(of: found)
            } else {
                Text("Search for where the devices start and end, or click the map for each. Right-click the map to set either one there.")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
    }

    private func field(_ which: End) -> some View {
        HStack(spacing: 8) {
            Image(systemName: which == .start ? "circle.circle.fill" : "mappin.circle.fill")
                .foregroundStyle(which == .start ? .green : .red)
                .accessibilityHidden(true)
            TextField(which == .start ? "Start" : "End", text: text(for: which), prompt: Text(which == .start ? "Start" : "End"))
                .textFieldStyle(.roundedBorder)
                .focused($editing, equals: which)
                .onSubmit { submit(which) }
        }
    }

    /// What's typed in a field; typing forgets the place it named and asks for suggestions. A field also sets its
    /// text when it loses focus, unchanged, which keeps the place.
    private func text(for which: End) -> Binding<String> {
        Binding {
            which == .start ? startText : endText
        } set: { value in
            guard value != (which == .start ? startText : endText) else { return }
            if which == .start {
                startText = value
                start = nil
            } else {
                endText = value
                end = nil
            }
            searching = which
            suggestions.search(value, near: visible)
        }
    }

    @ViewBuilder private func summary(of route: Route) -> some View {
        let simulating = facets.simulatedRoute?.id == route.id
        let arrived = simulating && facets.routeElapsed >= route.duration
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Route.time(route.duration)), \(Route.distance(route.length))")
                    .font(.title3.weight(.semibold))
                Text("\(route.travel.rawValue) from \(route.from) to \(route.to)")
                    .foregroundStyle(.secondary)
            }
            if simulating {
                ProgressView(value: min(facets.routeElapsed, route.duration), total: route.duration)
                Text(arrived ? "Arrived" : "\(Route.distance(facets.routeElapsed * route.speed)) of \(Route.distance(route.length)), \(Route.time((route.duration - facets.routeElapsed) / facets.routeRate)) left")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            HStack(spacing: 8) {
                if !simulating {
                    Button("Start", systemImage: "play.fill") { facets.simulate(route) }
                        .buttonStyle(.borderedProminent)
                } else if facets.routePlaying {
                    Button("Pause", systemImage: "pause.fill", action: facets.pauseRoute)
                } else {
                    Button(arrived ? "Start Again" : "Resume", systemImage: "play.fill", action: facets.playRoute)
                        .buttonStyle(.borderedProminent)
                }
                if simulating {
                    Button("Stop", systemImage: "stop.fill", action: facets.stopRoute)
                        .help("Stop, and give the devices back their location")
                }
                Spacer(minLength: 0)
                Picker("Speed", selection: Bindable(facets).routeRate) {
                    ForEach(Facets.routeRates, id: \.self) { Text("\($0.formatted())×").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("How many times faster than real time")
            }
            .controlSize(.large)
            Text("Each device's page is told where it is every second, with its heading and speed.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let found {
                    MapPolyline(coordinates: found.points)
                        .stroke(.tint, lineWidth: 6)
                }
                if let start {
                    Marker(start.name ?? "Start", systemImage: "circle.circle.fill", coordinate: start.location.coordinate)
                        .tint(.green)
                }
                if let end {
                    Marker(end.name ?? "End", systemImage: "flag.checkered", coordinate: end.location.coordinate)
                        .tint(.red)
                }
                if facets.simulatedRoute != nil, let position = facets.emulatedLocation {
                    Annotation("Devices", coordinate: CLLocationCoordinate2D(latitude: position.latitude, longitude: position.longitude), anchor: .center) {
                        Circle()
                            .fill(.blue)
                            .stroke(.white, lineWidth: 3)
                            .frame(width: 18, height: 18)
                            .shadow(radius: 2)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .onMapCameraChange { visible = $0.region }
            // A click fills the field being edited, else the start while it's empty, else the end.
            .onTapGesture { point in
                guard let coordinate = proxy.convert(point, from: .local) else { return }
                drop(at: coordinate, for: editing ?? (start == nil ? .start : .end))
            }
            // Where the pointer last was, for the context menu's place. Kept out of the view's state, so moving the
            // pointer doesn't redraw the map.
            .onContinuousHover { phase in
                if case .active(let point) = phase {
                    pointer.point = point
                }
            }
            .contextMenu {
                Button("Start Here") { dropAtPointer(for: .start, proxy) }
                Button("End Here") { dropAtPointer(for: .end, proxy) }
            }
            .overlay(alignment: .top) {
                if start == nil || end == nil {
                    Text(start == nil ? "Click the map to set the start" : "Click the map to set the end")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.top, 10)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func dropAtPointer(for which: End, _ proxy: MapProxy) {
        guard let point = pointer.point, let coordinate = proxy.convert(point, from: .local) else { return }
        drop(at: coordinate, for: which)
    }

    /// Sets a field to the place clicked: at once by its coordinates, then by its name once Apple Maps gives it.
    private func drop(at coordinate: CLLocationCoordinate2D, for which: End) {
        let named = Self.item(at: coordinate, named: Route.coordinates(coordinate))
        set(named, for: which, fitting: false)
        Task {
            let item = await Route.place(at: coordinate)
            // Only if the field still holds the place clicked.
            if (which == .start ? start : end) === named {
                set(item, for: which, fitting: false)
            }
        }
    }

    private func choose(_ suggestion: MKLocalSearchCompletion, for which: End) {
        searching = nil
        Task {
            do {
                set(try await Route.place(suggestion), for: which, fitting: true)
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    /// Return takes the first suggestion, or searches for the text as it is.
    private func submit(_ which: End) {
        if searching == which, let first = suggestions.results.first {
            return choose(first, for: which)
        }
        let text = which == .start ? startText : endText
        guard !text.isEmpty else { return }
        searching = nil
        Task {
            do {
                set(try await Route.place(text, near: visible), for: which, fitting: true)
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func set(_ item: MKMapItem, for which: End, fitting: Bool) {
        problem = nil
        searching = nil
        if which == .start {
            start = item
            startText = item.name ?? ""
            if end == nil { editing = .end }
        } else {
            end = item
            endText = item.name ?? ""
        }
        if fitting { fit() }
    }

    /// Finds the way once both ends are set, unless it's the way already found.
    private func find() async {
        guard ends != foundFor else { return }
        found = nil
        foundFor = nil
        finding = false
        guard let start, let end else { return }
        finding = true
        problem = nil
        do {
            let route = try await Route.find(from: start, to: end, travel: travel)
            guard !Task.isCancelled else { return }
            found = route
            foundFor = ends
            fit()
        } catch {
            guard !Task.isCancelled else { return }
            problem = error.localizedDescription
        }
        finding = false
    }

    /// Shows the way, or the places set, with room around them.
    private func fit() {
        let coordinates = found?.points ?? [start, end].compactMap { $0?.location.coordinate }
        guard !coordinates.isEmpty else { return }
        let bounds = MKPolyline(coordinates: coordinates, count: coordinates.count).boundingMapRect
        let margin = max(bounds.width, bounds.height) * 0.2 + 1_000
        withAnimation {
            camera = .rect(bounds.insetBy(dx: -margin, dy: -margin))
        }
    }

    private static func item(at coordinate: CLLocationCoordinate2D, named name: String) -> MKMapItem {
        let item = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        item.name = name
        return item
    }
}

/// Places suggested while a place is typed, as Maps suggests them, nearest the part of the map shown first.
@Observable
final class PlaceSuggestions: NSObject {
    var results: [MKLocalSearchCompletion] = []
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func search(_ text: String, near region: MKCoordinateRegion?) {
        if let region {
            completer.region = region
        }
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            completer.cancel()
            results = []
        } else {
            completer.queryFragment = text
        }
    }
}

extension PlaceSuggestions: @preconcurrency MKLocalSearchCompleterDelegate {
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.results
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []
    }
}

/// View › Conditions › Simulate Route…, and the same item in the toolbar's Conditions menu.
struct RouteCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Simulate Route…") { openWindow(id: RouteView.windowID) }
    }
}

extension Route.Travel {
    var transportType: MKDirectionsTransportType {
        switch self {
        case .walking: .walking
        case .cycling: .cycling
        case .driving: .automobile
        }
    }
}

extension Route {
    /// Finds the way between two places by Apple Maps' directions, at the pace Apple Maps expects.
    static func find(from start: MKMapItem, to end: MKMapItem, travel: Travel) async throws -> Route {
        let request = MKDirections.Request()
        request.source = start
        request.destination = end
        request.transportType = travel.transportType
        let noWay = Problem(errorDescription: "Apple Maps found no \(travel.rawValue.lowercased()) way between these places.")
        guard let way = try? await MKDirections(request: request).calculate().routes.first, way.expectedTravelTime > 0 else { throw noWay }
        var points = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: way.polyline.pointCount)
        way.polyline.getCoordinates(&points, range: NSRange(location: 0, length: way.polyline.pointCount))
        return Route(from: start.name ?? "Start", to: end.name ?? "End", travel: travel, points: points, speed: way.distance / way.expectedTravelTime)
    }

    /// A place by its name or address, searched for as in Maps (nearest `region` first), or "latitude, longitude".
    static func place(_ text: String, near region: MKCoordinateRegion? = nil) async throws -> MKMapItem {
        let numbers = text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        if numbers.count == 2, CLLocationCoordinate2DIsValid(CLLocationCoordinate2D(latitude: numbers[0], longitude: numbers[1])) {
            let item = MKMapItem(location: CLLocation(latitude: numbers[0], longitude: numbers[1]), address: nil)
            item.name = text
            return item
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let region {
            request.region = region
        }
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            throw Problem(errorDescription: "Apple Maps found no place named “\(text)”.")
        }
        return item
    }

    /// The place a suggestion names.
    static func place(_ suggestion: MKLocalSearchCompletion) async throws -> MKMapItem {
        guard let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: suggestion)).start().mapItems.first else {
            throw Problem(errorDescription: "Apple Maps found no place named “\(suggestion.title)”.")
        }
        return item
    }

    /// The point clicked on the map, named by what's there when Apple Maps knows, else by its coordinates.
    static func place(at coordinate: CLLocationCoordinate2D) async -> MKMapItem {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let known = try? await MKReverseGeocodingRequest(location: location)?.mapItems.first
        let item = MKMapItem(location: location, address: known?.address)
        item.name = known?.name ?? coordinates(coordinate)
        return item
    }

    static func coordinates(_ coordinate: CLLocationCoordinate2D) -> String {
        "\(coordinate.latitude.formatted(.number.precision(.fractionLength(5)))), \(coordinate.longitude.formatted(.number.precision(.fractionLength(5))))"
    }

    static func distance(_ metres: Double) -> String {
        Measurement(value: metres, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func time(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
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
