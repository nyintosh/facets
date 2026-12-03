import SwiftUI

/// The developer tools, docked under the panes or beside them, or in a window of their own: a row with the tabs at
/// the left and, at the right, a filter, the device the tools show (every device, or one), Clear and where the tools
/// go; under it, the open tab. Too narrow for one row, the tabs get a row of their own. Docked, the edge toward the
/// panes drags to resize the tools; a double-click there gives them all the room the panes aren't using.
struct ToolsDock: View {
    @Environment(Facets.self) private var facets
    @AppStorage(heightKey) private var height = 240.0
    @AppStorage(widthKey) private var width = 480.0
    @AppStorage(placementKey) private var placement = Placement.bottom
    /// The height or width when the current resize began; the drag moves the edge from there.
    @State private var sizeAtDragStart: Double?
    /// Whether the tools are taller than wide, so the tabs put their side panels under what they belong to.
    @State private var stacked = false
    /// What's typed in the filter, for each tab: text meant for one tab's list shouldn't thin out another's.
    @State private var filters: [ToolTab: String] = [:]
    /// The kind of request the Network tab shows; every kind when nil.
    @State private var kind: NetworkRequest.Kind?
    /// The console levels shown: Chrome DevTools' default levels at first.
    @State private var levels = Set(ConsoleEntry.Level.filters.filter(\.shownAtFirst).flatMap(\.levels))

    static let heightKey = "toolsHeight"
    static let heights = 120.0...720.0
    static let widthKey = "toolsWidth"
    static let widths = 320.0...1200.0
    static let placementKey = "toolsPlacement"
    /// The window the tools detach into, one for each tab.
    static let windowID = "tools"

    /// Where the tools go, in Safari's words; the left as well, as Chrome DevTools offers.
    enum Placement: String, CaseIterable, Identifiable {
        case bottom, left, right, detached

        var id: Self { self }

        var title: String {
            switch self {
            case .bottom: "Dock to Bottom"
            case .left: "Dock to Left"
            case .right: "Dock to Right"
            case .detached: "Detach into Separate Window"
            }
        }

        var symbol: String {
            switch self {
            case .bottom: "rectangle.bottomthird.inset.filled"
            case .left: "rectangle.leadingthird.inset.filled"
            case .right: "rectangle.trailingthird.inset.filled"
            case .detached: "macwindow.on.rectangle"
            }
        }
    }

    private static let filterWidth: CGFloat = 180
    /// The left and right inset every row of the tools shares, so their icons and text line up.
    static let inset: CGFloat = 10

    var body: some View {
        let shown = facets.toolsDevice.flatMap { id in facets.panes.first { $0.id == id } }
        HStack(spacing: 0) {
            if placement == .right {
                Divider()
            }
            dock(shown)
            if placement == .left {
                Divider()
            }
        }
    }

    private func dock(_ shown: Pane?) -> some View {
        VStack(spacing: 0) {
            if placement == .bottom {
                Divider()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    tabs
                    Spacer()
                    controls(shown)
                    placementMenu
                }
                // The tabs and where the tools go on a row of their own (the tabs scroll if they must), then the
                // controls, wrapping onto as many lines as they need.
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        ScrollView(.horizontal) { tabs }
                            .scrollIndicators(.never)
                        placementMenu
                    }
                    WrappingRow(spacing: 10, lineSpacing: 4) { controls(shown) }
                }
            }
            .padding(.horizontal, Self.inset)
            .padding(.vertical, 5)
            // A double-click on the row's empty space, as on the edge above it, fits the tools to the room there is.
            .background {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture(count: 2) { facets.fitToolsRequests += 1 }
            }
            Divider()
            switch facets.toolsTab {
            case .elements:
                // One device's document at a time: the one chosen, or the first.
                if let pane = shown ?? facets.panes.first, Self.isFirefox(pane) {
                    firefoxUnavailable(pane)
                } else if let pane = shown ?? facets.panes.first {
                    ElementsView(pane: pane, filter: filter)
                        .id(pane.id)
                } else {
                    ContentUnavailableView("No Devices", systemImage: "rectangle.on.rectangle")
                }
            case .application:
                if let pane = shown ?? facets.panes.first, Self.isFirefox(pane) {
                    firefoxUnavailable(pane)
                } else if let pane = shown ?? facets.panes.first {
                    ApplicationView(pane: pane, filter: filter)
                        .id(pane.id)
                } else {
                    ContentUnavailableView("No Devices", systemImage: "rectangle.on.rectangle")
                }
            case .sources:
                if let pane = shown ?? facets.panes.first, Self.isFirefox(pane) {
                    firefoxUnavailable(pane)
                } else if let pane = shown ?? facets.panes.first {
                    SourcesView(pane: pane, filter: filter)
                        .id(pane.id)
                } else {
                    ContentUnavailableView("No Devices", systemImage: "rectangle.on.rectangle")
                }
            case .performance:
                PerformanceView(shown: shown)
            case .audits:
                AuditView(shown: shown, filter: filter)
            case .console:
                ConsoleList(entries: rows(for: shown), devices: facets.panes.map(\.device)) { url, line, pane in
                    facets.revealSource(url, line: line, in: pane)
                }
                Divider()
                ConsolePrompt(placeholder: shown.map { "Run JavaScript in \($0.device)" } ?? "Run JavaScript in every device") { code in
                    for pane in facets.panes where shown == nil || pane.id == shown?.id {
                        facets.run(code, in: pane.id)
                    }
                }
            case .network:
                NetworkView(shown: shown, filter: filter, kind: kind)
            }
        }
        .frame(width: placement == .left || placement == .right ? width : nil, height: placement == .bottom ? height : nil)
        .background(.background)
        .environment(\.toolsStacked, stacked)
        .onGeometryChange(for: Bool.self) { $0.size.height > $0.size.width } action: { stacked = $0 }
        // Docked, the edge toward the panes drags to resize, over a band a little wider than the line.
        .overlay(alignment: placement == .left ? .trailing : placement == .right ? .leading : .top) {
            if placement != .detached {
                let vertical = placement == .bottom
                Color.clear
                    .frame(width: vertical ? nil : 6, height: vertical ? 6 : nil)
                    .contentShape(.rect)
                    .pointerStyle(vertical ? .rowResize : .columnResize)
                    .onTapGesture(count: 2) { facets.fitToolsRequests += 1 }
                    .gesture(
                        // Measured in the window: the edge moves with the drag, so its own coordinates would shift under it.
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                switch placement {
                                case .bottom:
                                    let start = sizeAtDragStart ?? height
                                    sizeAtDragStart = start
                                    height = min(max(start - drag.translation.height, Self.heights.lowerBound), Self.heights.upperBound)
                                case .left, .right:
                                    let start = sizeAtDragStart ?? width
                                    sizeAtDragStart = start
                                    let grown = placement == .left ? drag.translation.width : -drag.translation.width
                                    width = min(max(start + grown, Self.widths.lowerBound), Self.widths.upperBound)
                                case .detached:
                                    break
                                }
                            }
                            .onEnded { _ in sizeAtDragStart = nil }
                    )
            }
        }
    }

    /// The row's controls for the open tab, after the tabs.
    @ViewBuilder
    private func controls(_ shown: Pane?) -> some View {
        @Bindable var facets = facets
        TextField("Filter", text: Binding { filter } set: { filters[facets.toolsTab] = $0 })
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .frame(width: Self.filterWidth)
        if facets.toolsTab == .console {
            levelMenu
        }
        if facets.toolsTab == .console || facets.toolsTab == .network {
            Toggle("Preserve Log", isOn: $facets.preservesLog)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("Keep the log when a new page opens")
        }
        if facets.toolsTab == .network {
            Toggle("Disable Cache", isOn: $facets.disablesCache)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("Load everything from the network, on every device")
            Picker("Type", selection: $kind) {
                Text("All Types").tag(NetworkRequest.Kind?.none)
                Divider()
                ForEach(NetworkRequest.Kind.allCases) { Text($0.rawValue).tag(Optional($0)) }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .labelsHidden()
            .fixedSize()
        }
        Picker("Device", selection: $facets.toolsDevice) {
            Text("All Devices").tag(Pane.ID?.none)
            Divider()
            ForEach(facets.panes) { pane in
                Text(pane.device).tag(Optional(pane.id))
            }
        }
        .pickerStyle(.menu)
        .controlSize(.small)
        .labelsHidden()
        .fixedSize()
        if let clearTitle {
            Button(clearTitle, systemImage: "trash") { clear(shown) }
                .labelStyle(.iconTarget(22))
                .buttonStyle(.borderless)
                .help(clearTitle)
        }
        // The engine's own tools, for what these don't do yet.
        Button(inspectorTitle(shown), systemImage: "arrow.up.forward.square") {
            if let shown {
                facets.openInspector(shown.id)
            }
        }
        .labelStyle(.iconTarget(22))
        .buttonStyle(.borderless)
        .disabled(shown == nil)
        .help(inspectorTitle(shown))
    }

    /// Where the tools go: docked to a side of the panes, or in a window of their own.
    private var placementMenu: some View {
        Menu {
            Picker("Dock Side", selection: $placement.animation(Motion.layout)) {
                ForEach(Placement.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Dock Side", systemImage: placement.symbol)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .labelStyle(.iconTarget(22))
        .fixedSize()
        .help("Dock Side")
    }

    private static func isFirefox(_ pane: Pane) -> Bool {
        Device.named(pane.device).map { Identity.of($0, pane.browser).engine == .firefox } ?? false
    }

    /// Firefox's BiDi reaches a page's console, requests and scripts, not its document's styles, its storage or its
    /// debugger; those are in Firefox's own tools, in its window.
    private func firefoxUnavailable(_ pane: Pane) -> some View {
        ContentUnavailableView {
            Label("Not Available for Firefox", systemImage: "macwindow")
        } description: {
            Text("\(facets.toolsTab.rawValue) for \(pane.device) is in Firefox’s own tools, in its window. Console, Network, Performance and Audits work here.")
        } actions: {
            Button("Show Firefox Window") { facets.openInspector(pane.id) }
        }
    }

    private func inspectorTitle(_ shown: Pane?) -> String {
        guard let shown, let device = Device.named(shown.device) else { return "Choose a device to open its browser’s own tools" }
        return switch Identity.of(device, shown.browser).engine {
        case .chromium: "Open Chrome DevTools"
        case .firefox: "Show Firefox Window"
        case .webKit: "Open Web Inspector"
        }
    }

    /// The open tab's filter.
    private var filter: String {
        filters[facets.toolsTab] ?? ""
    }

    private var clearTitle: String? {
        switch facets.toolsTab {
        case .elements, .application, .sources, .performance, .audits: nil
        case .console: "Clear Console"
        case .network: "Clear Requests"
        }
    }

    /// Clears the open tab, for the device shown or every device.
    private func clear(_ shown: Pane?) {
        switch facets.toolsTab {
        case .elements, .application, .sources, .performance, .audits:
            break
        case .console:
            if let shown {
                facets.consoles[shown.id] = nil
            } else {
                facets.consoles = [:]
            }
        case .network:
            if let shown {
                facets.networkLogs[shown.id] = nil
            } else {
                facets.networkLogs = [:]
            }
        }
    }

    /// The tabs as quiet text, the open one in a pill.
    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(ToolTab.allCases) { tab in
                let open = facets.toolsTab == tab
                Button(tab.rawValue) { facets.toolsTab = tab }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: open ? .semibold : .regular))
                    .foregroundStyle(open ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background {
                        if open {
                            Capsule().fill(.quaternary)
                        }
                    }
                    .contentShape(.capsule)
                    .accessibilityAddTraits(open ? .isSelected : [])
            }
        }
    }

    private func rows(for shown: Pane?) -> [ConsoleList.Row] {
        let rows: [ConsoleList.Row]
        if let shown {
            rows = (facets.consoles[shown.id] ?? []).map { ($0, nil, shown.id) }
        } else {
            rows = facets.panes
                .flatMap { pane in (facets.consoles[pane.id] ?? []).map { ($0, Optional(pane.device), pane.id) } }
                .sorted { $0.entry.time < $1.entry.time }
        }
        // What the person ran, and what it returned, show whatever the levels.
        return rows.filter { row in
            (levels.contains(row.entry.level) || row.entry.level == .input || row.entry.level == .result)
                && (filter.isEmpty || row.entry.text.localizedCaseInsensitiveContains(filter))
        }
    }

    /// Chrome DevTools' level menu: each level shown or hidden, named for what's chosen.
    private var levelMenu: some View {
        let defaults = Set(ConsoleEntry.Level.filters.filter(\.shownAtFirst).flatMap(\.levels))
        let all = Set(ConsoleEntry.Level.filters.flatMap(\.levels))
        return Menu(levels == defaults ? "Default Levels" : levels == all ? "All Levels" : levels.isEmpty ? "No Levels" : "Custom Levels") {
            ForEach(ConsoleEntry.Level.filters, id: \.name) { filter in
                Toggle(filter.name, isOn: Binding { filter.levels.isSubset(of: levels) } set: { on in
                    if on {
                        levels.formUnion(filter.levels)
                    } else {
                        levels.subtract(filter.levels)
                    }
                })
            }
        }
        .menuStyle(.button)
        .controlSize(.small)
        .fixedSize()
    }
}

/// Views in a row, each at its own size, starting a new line where the next one doesn't fit: the tools' controls in a
/// narrow dock.
private struct WrappingRow: Layout {
    let spacing: CGFloat
    let lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = places(of: subviews, in: proposal.width ?? .infinity)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, place) in zip(subviews, places(of: subviews, in: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    /// Each view's place, line by line, each line as tall as its tallest view and its views centred on it.
    private func places(of subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var lines: [[CGSize]] = [[]]
        var lineWidth: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if !lines[lines.count - 1].isEmpty, lineWidth + spacing + size.width > width {
                lines.append([])
                lineWidth = 0
            }
            lineWidth += (lines[lines.count - 1].isEmpty ? 0 : spacing) + size.width
            lines[lines.count - 1].append(size)
        }
        var places: [CGRect] = []
        var y: CGFloat = 0
        for line in lines {
            let height = line.map(\.height).max() ?? 0
            var x: CGFloat = 0
            for size in line {
                places.append(CGRect(x: x, y: y + (height - size.height) / 2, width: size.width, height: size.height))
                x += size.width + spacing
            }
            y += height + lineSpacing
        }
        return places
    }
}

extension EnvironmentValues {
    /// Whether the developer tools are taller than wide (docked beside the panes, say): a tab's side panel then goes
    /// under what it belongs to, as in Chrome DevTools, rather than beside it.
    @Entry var toolsStacked = false
}

/// The line between a side list or panel of the tools and what's beside it. It drags to resize the side; a
/// double-click fits the side: a list to its longest name, a panel back to its usual width.
struct SideDivider: View {
    @Binding var width: Double
    let range: ClosedRange<Double>
    /// Whether the side is before the line, so dragging right widens it, or after it.
    let sideLeads: Bool
    /// The width a double-click gives.
    let fitted: () -> Double

    /// The width when the current drag began; the drag moves the line from there.
    @State private var widthAtDragStart: Double?

    var body: some View {
        Divider()
            // A band a little wider than the line takes the pointer.
            .overlay {
                Color.clear
                    .frame(width: 7)
                    .contentShape(.rect)
                    .pointerStyle(.columnResize)
                    .onTapGesture(count: 2) {
                        withAnimation(Motion.quick) { width = min(max(fitted(), range.lowerBound), range.upperBound) }
                    }
                    .gesture(
                        // Measured in the window: the line moves with the drag, so its own coordinates would shift under it.
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let start = widthAtDragStart ?? width
                                widthAtDragStart = start
                                width = min(max(start + (sideLeads ? drag.translation.width : -drag.translation.width), range.lowerBound), range.upperBound)
                            }
                            .onEnded { _ in widthAtDragStart = nil }
                    )
            }
    }

    /// The width a side list needs to show the longest of its names in full, with the list's own margins.
    static func width(fitting names: [String]) -> Double {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        let longest = names.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return longest + listMargins
    }

    /// What a sidebar list adds around a row's text, on both sides together.
    private static let listMargins = 52.0
}
