import SwiftUI

/// The developer tools docked under the panes: a row with the tabs at the left and, at the right, a filter, the
/// device the tools show (every device, or one) and Clear; under it, the open tab. Its top edge drags to resize it.
struct ToolsDock: View {
    @Environment(Facets.self) private var facets
    @AppStorage("toolsHeight") private var height = 240.0
    /// The height when the current resize began; the drag moves the edge from there.
    @State private var heightAtDragStart: Double?
    @State private var filter = ""

    private static let heights = 120.0...720.0
    private static let filterWidth: CGFloat = 180
    /// The left and right inset every row of the tools shares, so their icons and text line up.
    static let inset: CGFloat = 10

    var body: some View {
        @Bindable var facets = facets
        let shown = facets.toolsDevice.flatMap { id in facets.panes.first { $0.id == id } }
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                tabs
                Spacer()
                TextField("Filter", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: Self.filterWidth)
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
                Button("Clear Console", systemImage: "trash") {
                    if let shown {
                        facets.consoles[shown.id] = nil
                    } else {
                        facets.consoles = [:]
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Clear Console")
            }
            .padding(.horizontal, Self.inset)
            .padding(.vertical, 5)
            Divider()
            ConsoleList(entries: rows(for: shown), devices: facets.panes.map(\.device))
            Divider()
            ConsolePrompt(placeholder: shown.map { "Run JavaScript in \($0.device)" } ?? "Run JavaScript in every device") { code in
                for pane in facets.panes where shown == nil || pane.id == shown?.id {
                    facets.run(code, in: pane.id)
                }
            }
        }
        .frame(height: height)
        .background(.background)
        // The top edge drags to resize, over a band a little taller than the line.
        .overlay(alignment: .top) {
            Color.clear
                .frame(height: 6)
                .contentShape(.rect)
                .pointerStyle(.rowResize)
                .gesture(
                    // Measured in the window: the edge moves with the drag, so its own coordinates would shift under it.
                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = heightAtDragStart ?? height
                            heightAtDragStart = start
                            height = min(max(start - drag.translation.height, Self.heights.lowerBound), Self.heights.upperBound)
                        }
                        .onEnded { _ in heightAtDragStart = nil }
                )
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

    private func rows(for shown: Pane?) -> [(entry: ConsoleEntry, device: String?)] {
        let rows: [(entry: ConsoleEntry, device: String?)]
        if let shown {
            rows = (facets.consoles[shown.id] ?? []).map { ($0, nil) }
        } else {
            rows = facets.panes
                .flatMap { pane in (facets.consoles[pane.id] ?? []).map { ($0, Optional(pane.device)) } }
                .sorted { $0.entry.time < $1.entry.time }
        }
        return filter.isEmpty ? rows : rows.filter { $0.entry.text.localizedCaseInsensitiveContains(filter) }
    }
}
