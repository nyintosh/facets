import SwiftUI

/// What every pane's page is told about its surroundings, to see how the site responds: light or dark, less motion,
/// a slow or missing network. They hold for the session.
struct Conditions: Equatable {
    enum Appearance: String, CaseIterable, Identifiable {
        case system = "Match System"
        case light = "Light"
        case dark = "Dark"

        var id: Self { self }
    }

    enum Network: String, CaseIterable, Identifiable {
        case full = "No Throttling"
        case fast4G = "Fast 4G"
        case slow4G = "Slow 4G"
        case threeG = "3G"
        case offline = "Offline"

        var id: Self { self }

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

    var appearance = Appearance.system
    var reducedMotion = false
    var network = Network.full

    var isDefault: Bool {
        self == Conditions()
    }
}

/// The conditions as menu items, for the toolbar's menu and the View menu.
struct ConditionsMenuItems: View {
    @Bindable var facets: Facets

    var body: some View {
        Picker("Appearance", selection: $facets.conditions.appearance) {
            ForEach(Conditions.Appearance.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.inline)
        Toggle("Reduce Motion", isOn: $facets.conditions.reducedMotion)
        Picker("Network", selection: $facets.conditions.network) {
            ForEach(Conditions.Network.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.inline)
        Divider()
        Button("Reset Conditions") { facets.conditions = Conditions() }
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
    }
}
