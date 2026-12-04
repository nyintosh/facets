import SwiftUI

/// What every pane's page is told about its surroundings, to see how the site responds: light or dark, less motion,
/// a slow or missing network. They hold for the session.
struct Conditions: Equatable {
    enum Appearance: String, CaseIterable, Identifiable {
        case system = "Match System"
        case light = "Light"
        case dark = "Dark"

        var id: Self { self }

        var symbol: String {
            switch self {
            case .system: "circle.lefthalf.filled"
            case .light: "sun.max"
            case .dark: "moon"
            }
        }
    }

    enum Network: String, CaseIterable, Identifiable {
        case full = "No Throttling"
        case fast4G = "Fast 4G"
        case slow4G = "Slow 4G"
        case threeG = "3G"
        case offline = "Offline"

        var id: Self { self }

        /// A gauge that drops with the speed.
        var symbol: String {
            switch self {
            case .full: "gauge.with.dots.needle.100percent"
            case .fast4G: "gauge.with.dots.needle.67percent"
            case .slow4G: "gauge.with.dots.needle.33percent"
            case .threeG: "gauge.with.dots.needle.0percent"
            case .offline: "wifi.slash"
            }
        }

        /// Bytes a second down and up, and the delay added to each request in milliseconds, as Chrome's presets
        /// have them; nil for a network left alone.
        var limits: (down: Double, up: Double, latency: Double)? {
            switch self {
            case .full: nil
            case .fast4G: (1_125_000, 187_500, 60)
            case .slow4G: (200_000, 93_750, 150)
            case .threeG: (50_000, 50_000, 400)
            case .offline: (0, 0, 0)
            }
        }
    }

    /// A place a page can be told it's in: its language, its clock and where it is, as a visitor there would have
    /// them. Chromium devices only; WebKit has no way to set any of the three.
    enum Region: String, CaseIterable, Identifiable {
        case system = "This Mac"
        case newYork = "New York"
        case london = "London"
        case berlin = "Berlin"
        case dubai = "Dubai"
        case bangkok = "Bangkok"
        case tokyo = "Tokyo"
        case sydney = "Sydney"

        var id: Self { self }

        /// The language tag, the time zone, and the latitude and longitude; nil leaves the Mac's own.
        var place: (locale: String, timeZone: String, latitude: Double, longitude: Double)? {
            switch self {
            case .system: nil
            case .newYork: ("en-US", "America/New_York", 40.7128, -74.0060)
            case .london: ("en-GB", "Europe/London", 51.5074, -0.1278)
            case .berlin: ("de-DE", "Europe/Berlin", 52.5200, 13.4050)
            case .dubai: ("ar-AE", "Asia/Dubai", 25.2048, 55.2708)
            case .bangkok: ("th-TH", "Asia/Bangkok", 13.7563, 100.5018)
            case .tokyo: ("ja-JP", "Asia/Tokyo", 35.6762, 139.6503)
            case .sydney: ("en-AU", "Australia/Sydney", -33.8688, 151.2093)
            }
        }

        /// How near, in metres, a place says the device is.
        static let accuracy = 50.0
    }

    /// How much slower the page's processor runs, as Chrome DevTools' CPU throttling; Chromium only.
    enum CPU: String, CaseIterable, Identifiable {
        case full = "No Throttling"
        case four = "4× Slowdown"
        case six = "6× Slowdown"
        case twenty = "20× Slowdown"

        var id: Self { self }

        /// A gauge that drops with the speed, as the network's.
        var symbol: String {
            switch self {
            case .full: "gauge.with.dots.needle.100percent"
            case .four: "gauge.with.dots.needle.67percent"
            case .six: "gauge.with.dots.needle.33percent"
            case .twenty: "gauge.with.dots.needle.0percent"
            }
        }

        var rate: Int {
            switch self {
            case .full: 1
            case .four: 4
            case .six: 6
            case .twenty: 20
            }
        }
    }

    var appearance = Appearance.system
    var reducedMotion = false
    var network = Network.full
    var region = Region.system
    var cpu = CPU.full

    var isDefault: Bool {
        self == Conditions()
    }
}

/// The conditions as menu items, for the toolbar's menu and the View menu.
struct ConditionsMenuItems: View {
    @Bindable var facets: Facets

    var body: some View {
        Picker("Appearance", selection: $facets.conditions.appearance) {
            ForEach(Conditions.Appearance.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
        }
        .pickerStyle(.inline)
        Toggle(isOn: $facets.conditions.reducedMotion) {
            Label("Reduce Motion", systemImage: "figure.walk.motion")
        }
        Picker("Network", selection: $facets.conditions.network) {
            ForEach(Conditions.Network.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
        }
        .pickerStyle(.inline)
        Picker(selection: $facets.conditions.region) {
            ForEach(Conditions.Region.allCases) { Text($0.rawValue).tag($0) }
        } label: {
            Label("Language, Time Zone and Location", systemImage: "globe")
        }
        RouteCommand()
        Picker(selection: $facets.conditions.cpu) {
            ForEach(Conditions.CPU.allCases) { Label($0.rawValue, systemImage: $0.symbol).tag($0) }
        } label: {
            Label("CPU", systemImage: "cpu")
        }
        Divider()
        Button("Reset Conditions", systemImage: "arrow.counterclockwise") { facets.conditions = Conditions() }
            .disabled(facets.conditions.isDefault)
    }
}

extension Facets {
    /// Puts the conditions on a pane's page, in its engine's way.
    func applyConditions(to pane: Pane.ID) {
        if let view = chromiumViews[pane] {
            // An empty value leaves the feature to the system.
            view.sendDevToolsMethod("Emulation.setEmulatedMedia", params: ["features": [
                ["name": "prefers-color-scheme", "value": conditions.appearance == .system ? "" : conditions.appearance.rawValue.lowercased()],
                ["name": "prefers-reduced-motion", "value": conditions.reducedMotion ? "reduce" : ""],
            ]])
            let limits = conditions.network.limits
            view.sendDevToolsMethod("Network.emulateNetworkConditions", params: [
                "offline": conditions.network == .offline,
                "latency": limits?.latency ?? 0,
                "downloadThroughput": limits.map { $0.down } ?? -1,
                "uploadThroughput": limits.map { $0.up } ?? -1,
            ])
            // With no values, each override is lifted.
            view.sendDevToolsMethod("Emulation.setCPUThrottlingRate", params: ["rate": conditions.cpu.rate])
            let place = conditions.region.place
            view.sendDevToolsMethod("Emulation.setLocaleOverride", params: place.map { ["locale": $0.locale] } ?? [:])
            view.sendDevToolsMethod("Emulation.setTimezoneOverride", params: ["timezoneId": place?.timeZone ?? ""])
        } else if let page = firefoxPages[pane] {
            page.emulate(conditions)
        } else if let webView = webViews[pane] {
            // A web view's own appearance is what its page sees as the colour scheme.
            switch conditions.appearance {
            case .system: webView.appearance = nil
            case .light: webView.appearance = NSAppearance(named: .aqua)
            case .dark: webView.appearance = NSAppearance(named: .darkAqua)
            }
            // The rest goes through WebKit's inspector, connected for it if it isn't yet.
            guard let inspector = webKitInspectors[pane], !conditions.isDefault || inspector.isConnected else { return }
            inspector.connect()
            inspector.send("Page.overrideUserPreference", params: conditions.reducedMotion ? ["name": "PrefersReducedMotion", "value": "Reduce"] : ["name": "PrefersReducedMotion"])
            inspector.send("Network.setEmulatedConditions", params: ["bytesPerSecondLimit": conditions.network.limits?.down ?? 0])
        }
        applyLocation(to: pane)
    }

    /// Where every page is told the device is: on the route while one is set, else at the place from Conditions;
    /// nil leaves this Mac's own location.
    var emulatedLocation: Position? {
        if let route = simulatedRoute {
            return route.position(after: routeElapsed)
        }
        return conditions.region.place.map { Position(latitude: $0.latitude, longitude: $0.longitude, accuracy: Conditions.Region.accuracy) }
    }

    /// Tells a pane's page where the device is, in its engine's way.
    func applyLocation(to pane: Pane.ID) {
        let position = emulatedLocation
        if let view = chromiumViews[pane] {
            if let position {
                var params: [String: Any] = ["latitude": position.latitude, "longitude": position.longitude, "accuracy": position.accuracy]
                params["heading"] = position.heading
                params["speed"] = position.speed
                view.sendDevToolsMethod("Emulation.setGeolocationOverride", params: params)
                // A page asking for the location gets it without a prompt nobody could answer here.
                view.sendDevToolsMethod("Browser.grantPermissions", params: ["permissions": ["geolocation"]])
            } else {
                view.sendDevToolsMethod("Emulation.clearGeolocationOverride", params: [:])
            }
        } else if let page = firefoxPages[pane] {
            page.emulateLocation(position)
        } else if let position, let webView = webViews[pane] {
            // The page's watches hear of it; a request asks the app (`locationWanted`).
            webView.evaluateJavaScript(PaneScript.moved(to: position))
        }
    }
}
