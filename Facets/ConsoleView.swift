import SwiftUI

/// Console lines, oldest first and kept scrolled to the newest. A line with a
/// device is tagged with it, in a column as wide as the longest of `devices`, so every message starts at the same place.
struct ConsoleList: View {
    let entries: [(entry: ConsoleEntry, device: String?)]
    var devices: [String] = []

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries, id: \.entry.id) { item in
                        ConsoleRow(entry: item.entry, device: item.device, devices: devices)
                        Divider()
                    }
                }
            }
            .onChange(of: entries.last?.entry.id) {
                if let last = entries.last?.entry.id {
                    scroller.scrollTo(last, anchor: .bottom)
                }
            }
            .overlay {
                if entries.isEmpty {
                    Text("No Messages")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        // It fades in when the console empties, and is gone at once when a line arrives over it.
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .animation(Motion.quick, value: entries.isEmpty)
        }
    }
}

struct ConsoleRow: View {
    let entry: ConsoleEntry
    var device: String?
    var devices: [String] = []

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 14)
            if let device {
                // The hidden tags make the column as wide as the longest one.
                ZStack(alignment: .leading) {
                    ForEach(devices, id: \.self) { tag($0).hidden() }
                    tag(device)
                }
            }
            Text(entry.text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(entry.level == .input ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let source = entry.source {
                Text(source)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, ConsoleDock.inset)
        .background(tint)
    }

    private func tag(_ device: String) -> some View {
        Text(device)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(.quaternary))
    }

    private var symbol: String {
        switch entry.level {
        case .log: "circle.fill"
        case .info: "info.circle"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        case .debug: "ant"
        case .input: "chevron.right"
        case .result: "chevron.left"
        }
    }

    private var color: AnyShapeStyle {
        switch entry.level {
        case .warning: AnyShapeStyle(Color.yellow)
        case .error: AnyShapeStyle(Color.red)
        case .input: AnyShapeStyle(.tint)
        case .log: AnyShapeStyle(.quaternary)
        default: AnyShapeStyle(.secondary)
        }
    }

    private var tint: Color {
        switch entry.level {
        case .warning: .yellow.opacity(0.1)
        case .error: .red.opacity(0.1)
        default: .clear
        }
    }
}

/// Where the person types JavaScript to run in a device; Return runs it.
struct ConsolePrompt: View {
    let placeholder: String
    let run: (String) -> Void
    @State private var code = ""

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tint)
                .frame(width: 14)
            TextField(placeholder, text: $code)
                .textFieldStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .onSubmit {
                    guard !code.isEmpty else { return }
                    run(code)
                    code = ""
                }
        }
        .padding(.horizontal, ConsoleDock.inset)
        .padding(.vertical, 6)
    }
}

/// The console docked under the panes: every device's lines in
/// order, each tagged with its device, or one device's alone, with a prompt that runs JavaScript in what's shown.
/// Its top edge drags to resize it.
struct ConsoleDock: View {
    @Environment(Facets.self) private var facets
    @AppStorage("consoleHeight") private var height = 240.0
    /// The height when the current resize began; the drag moves the edge from there.
    @State private var heightAtDragStart: Double?

    private static let heights = 120.0...720.0
    /// The left and right inset every row of the console shares, so its icons and text line up.
    static let inset: CGFloat = 10

    var body: some View {
        @Bindable var facets = facets
        let shown = facets.consoleDevice.flatMap { id in facets.panes.first { $0.id == id } }
        VStack(spacing: 0) {
            Divider()
            HStack {
                Picker("Device", selection: $facets.consoleDevice) {
                    Text("All Devices").tag(Pane.ID?.none)
                    ForEach(facets.panes) { pane in
                        Text(pane.device).tag(Optional(pane.id))
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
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
            .padding(.vertical, 6)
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

    private func rows(for shown: Pane?) -> [(entry: ConsoleEntry, device: String?)] {
        if let shown {
            return (facets.consoles[shown.id] ?? []).map { ($0, nil) }
        }
        return facets.panes
            .flatMap { pane in (facets.consoles[pane.id] ?? []).map { ($0, Optional(pane.device)) } }
            .sorted { $0.entry.time < $1.entry.time }
    }
}
