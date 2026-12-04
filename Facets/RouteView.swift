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
    @State private var camera: MapCameraPosition
    /// How far the side panel reaches over the map, so the map frames the way in the part it doesn't cover.
    @State private var sidebarWidth = 0.0
    @State private var visible: MKCoordinateRegion?
    /// Which way the map faces, so the devices' heading points the right way on it.
    @State private var cameraHeading = 0.0
    @State private var pointer = Pointer()

    private final class Pointer {
        var point: CGPoint?
    }

    init() {
        // A map set to follow your location keeps doing so over a camera set as the window appears, so a window opened
        // on a route starts framing it, and one without starts at your location, as Maps does.
        _camera = State(initialValue: Tabs.shared.front?.simulatedRoute == nil ? .userLocation(fallback: .automatic) : .automatic)
    }

    private var ends: Ends {
        Ends(start: start, end: end, travel: travel)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
                .onGeometryChange(for: Double.self) { $0.frame(in: .global).maxX } action: { sidebarWidth = $0 }
                .toolbar(removing: .sidebarToggle)
        } detail: {
            map
        }
        // As Maps: the map fills the window, with no title over it.
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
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
        }
        .task(id: ends) {
            await find()
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Simulate Route")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                Picker("Travel", selection: $travel) {
                    ForEach(Route.Travel.allCases) { Label($0.rawValue, systemImage: $0.symbol).labelStyle(.iconOnly).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .help("How the devices travel")
                places
                if let searching, !suggestions.results.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(suggestions.results, id: \.self) { suggestion in
                            SuggestionRow(suggestion: suggestion) { choose(suggestion, for: searching) }
                        }
                    }
                } else if finding {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Finding the way…")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                } else if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.secondary)
                } else if let found {
                    card(for: found)
                } else {
                    Text("Search for where the devices start and end, or click the map for each. Right-click the map to set either one there.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                devices
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
    }

    /// Start and end in one rounded box, as Maps' directions have them, with the swap beside them.
    private var places: some View {
        HStack(spacing: 4) {
            VStack(spacing: 0) {
                field(.start)
                Divider()
                    .padding(.leading, 38)
                field(.end)
            }
            Button("Swap Start and End", systemImage: "arrow.up.arrow.down") {
                swap(&start, &end)
                swap(&startText, &endText)
            }
            .labelStyle(.iconTarget(24))
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Swap Start and End")
            .disabled(start == nil && end == nil)
            .padding(.trailing, 6)
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
    }

    private func field(_ which: End) -> some View {
        HStack(spacing: 10) {
            Image(systemName: which == .start ? "circle.circle.fill" : "mappin.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(.white, which == .start ? .green : .red)
                .accessibilityHidden(true)
            TextField(which == .start ? "Start" : "End", text: text(for: which), prompt: Text(which == .start ? "Start" : "End"))
                .textFieldStyle(.plain)
                .focused($editing, equals: which)
                .onSubmit { submit(which) }
        }
        .padding(.horizontal, 10)
        .frame(height: 38)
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

    /// The way found, as Maps shows a route: its time large, its distance under it, and here what moves the devices.
    private func card(for route: Route) -> some View {
        let simulating = facets.simulatedRoute?.id == route.id
        let arrived = simulating && facets.routeElapsed >= route.duration
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Route.time(route.duration))
                    .font(.title2.bold())
                Text("\(Route.distance(route.length)) · \(route.travel.rawValue)")
                    .foregroundStyle(.secondary)
            }
            if simulating {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: min(facets.routeElapsed, route.duration), total: route.duration)
                        .tint(.blue)
                    Text(arrived ? "Arrived at \(route.to)" : "\(Route.time((route.duration - facets.routeElapsed) / facets.routeRate)) left · \(Route.distance(max(route.length - facets.routeElapsed * route.speed, 0)))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            HStack(spacing: 8) {
                if !simulating {
                    Button("Start", systemImage: "location.fill") { facets.simulate(route) }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                } else if facets.routePlaying {
                    Button("Pause", systemImage: "pause.fill", action: facets.pauseRoute)
                } else {
                    Button(arrived ? "Start Again" : "Resume", systemImage: "play.fill", action: facets.playRoute)
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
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
            .buttonBorderShape(.capsule)
            .controlSize(.large)
        }
        .padding(12)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.blue, lineWidth: 2)
        }
    }

    /// The tab's devices, each told where it is, listed as Find My lists devices.
    @ViewBuilder private var devices: some View {
        if !facets.panes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Devices")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
                ForEach(facets.panes) { pane in
                    HStack(spacing: 10) {
                        Image(systemName: Device.named(pane.device)?.symbol ?? "rectangle")
                            .font(.system(size: 14))
                            .frame(width: 32, height: 32)
                            .background(.fill.tertiary, in: .circle)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pane.device)
                                .fontWeight(.semibold)
                                .lineLimit(1)
                            Text(pane.browser)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if facets.simulatedRoute != nil {
                            Image(systemName: "location.fill")
                                .foregroundStyle(.blue)
                                .help("Moving along the route")
                        }
                    }
                    .padding(.vertical, 5)
                }
            }
        }
    }

    private var map: some View {
        ZStack(alignment: .top) {
            MapReader { proxy in
                Map(position: $camera) {
                    if let found {
                        // Maps' route: a blue line with a darker edge, the way already travelled in grey.
                        MapPolyline(coordinates: found.points)
                            .stroke(Self.routeEdge, style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                        MapPolyline(coordinates: found.points)
                            .stroke(.blue, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                        if facets.simulatedRoute?.id == found.id, facets.routeElapsed > 0 {
                            let travelled = found.travelled(after: facets.routeElapsed)
                            MapPolyline(coordinates: travelled)
                                .stroke(Self.travelledEdge, style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
                            MapPolyline(coordinates: travelled)
                                .stroke(.gray, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                        }
                        let middle = found.position(after: found.duration / 2)
                        Annotation("", coordinate: CLLocationCoordinate2D(latitude: middle.latitude, longitude: middle.longitude), anchor: .bottom) {
                            Text(Route.time(found.duration))
                                .font(.callout.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.blue, in: .rect(cornerRadius: 8))
                                .padding(.bottom, 8)
                        }
                        .annotationTitles(.hidden)
                    }
                    if let start {
                        Marker(start.name ?? "Start", systemImage: "circle.circle.fill", coordinate: start.location.coordinate)
                            .tint(.green)
                    }
                    if let end {
                        Marker(end.name ?? "End", coordinate: end.location.coordinate)
                            .tint(.red)
                    }
                    if facets.simulatedRoute != nil, let position = facets.emulatedLocation {
                        Annotation("Devices", coordinate: CLLocationCoordinate2D(latitude: position.latitude, longitude: position.longitude), anchor: .center) {
                            LocationDot(heading: (position.speed ?? 0) > 0 ? position.heading.map { $0 - cameraHeading } : nil)
                        }
                        .annotationTitles(.hidden)
                    }
                }
                .mapControls {
                    MapCompass()
                    MapPitchToggle()
                    MapZoomStepper()
                }
                .onMapCameraChange { context in
                    visible = context.region
                    cameraHeading = context.camera.heading
                }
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
                .safeAreaPadding(.leading, sidebarWidth)
            }
            .ignoresSafeArea()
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

    /// The darker edges of the route's line, ahead and travelled.
    private static let routeEdge = Color.blue.mix(with: .black, by: 0.3)
    private static let travelledEdge = Color.gray.mix(with: .black, by: 0.3)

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

/// A suggested place, as Maps lists them: a pin, its name and where it is, highlighted under the pointer.
private struct SuggestionRow: View {
    let suggestion: MKLocalSearchCompletion
    let choose: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white, .red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(suggestion.title)
                        .lineLimit(1)
                    if !suggestion.subtitle.isEmpty {
                        Text(suggestion.subtitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(hovered ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

/// Where the devices are, drawn as Maps draws your location: a blue dot in a white ring with a soft pulse, and a beam
/// the way it's heading while it moves.
private struct LocationDot: View {
    /// Degrees clockwise from the top of the map; nil while standing still.
    let heading: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(.blue.opacity(0.25))
                .frame(width: 64, height: 64)
                .scaleEffect(pulsing ? 1 : 0.3)
                .opacity(pulsing ? 0 : 1)
            if let heading {
                Beam()
                    .fill(RadialGradient(colors: [.blue.opacity(0.55), .blue.opacity(0)], center: .center, startRadius: 6, endRadius: 32))
                    .frame(width: 64, height: 64)
                    .rotationEffect(.degrees(heading))
            }
            Circle()
                .fill(.white)
                .frame(width: 22, height: 22)
                .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            Circle()
                .fill(.blue)
                .frame(width: 15, height: 15)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 2).repeatForever(autoreverses: false)) { pulsing = true }
        }
    }

    /// A wedge from the middle toward the top, 60° wide.
    private nonisolated struct Beam: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let center = CGPoint(x: rect.midX, y: rect.midY)
            path.move(to: center)
            path.addArc(center: center, radius: rect.width / 2, startAngle: .degrees(-120), endAngle: .degrees(-60), clockwise: false)
            path.closeSubpath()
            return path
        }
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
        Button("Simulate Route…", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { openWindow(id: RouteView.windowID) }
    }
}

extension Route.Travel {
    var symbol: String {
        switch self {
        case .driving: "car.fill"
        case .walking: "figure.walk"
        case .cycling: "bicycle"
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
        // In whole minutes, rounded up, as Maps gives a route's time.
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated, fractionalPart: .hide(rounded: .up)))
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
