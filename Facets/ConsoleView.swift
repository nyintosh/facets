import SwiftUI

/// Console lines, oldest first and kept scrolled to the newest. A line with a
/// device is tagged with it, in a column as wide as the longest of `devices`, so every message starts at the same place.
struct ConsoleList: View {
    /// A line, with the device it came from when every device's lines show together.
    typealias Row = (entry: ConsoleEntry, device: String?, pane: Pane.ID)

    let entries: [Row]
    var devices: [String] = []
    /// Shows a line's script at its line in the Sources tab.
    let reveal: (String, Int, Pane.ID) -> Void

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries, id: \.entry.id) { item in
                        ConsoleRow(entry: item.entry, device: item.device, devices: devices) {
                            if let url = item.entry.url {
                                reveal(url, item.entry.line ?? 0, item.pane)
                            }
                        }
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
    /// Opens the line's script in the Sources tab, from its source.
    let reveal: () -> Void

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
            // The same message again and again shows once, with how many times, as in Chrome DevTools.
            if entry.repeats > 1 {
                Text("\(entry.repeats)")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(entry.level == .warning ? Color.black : .white)
                    .padding(.horizontal, 5)
                    .background(Capsule().fill(entry.level == .warning ? Color.yellow : entry.level == .error ? .red : .gray))
                    .contentTransition(.numericText(value: Double(entry.repeats)))
            }
            if let source = entry.source {
                Button(source, action: reveal)
                    .buttonStyle(.link)
                    .font(.system(size: 10))
                    .lineLimit(1)
                    .help("Show in Sources")
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, ToolsDock.inset)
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

/// Where the person types JavaScript to run in a device; Return runs it, and the up and down arrows bring back what
/// was run before, as in Chrome DevTools.
struct ConsolePrompt: View {
    @Environment(Facets.self) private var facets
    let placeholder: String
    let run: (String) -> Void
    @State private var code = ""
    /// Where in the history the arrows have got to, and what was being typed before they were pressed.
    @State private var place: Int?
    @State private var draft = ""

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
                    if facets.consoleHistory.last != code {
                        facets.consoleHistory.append(code)
                    }
                    run(code)
                    code = ""
                    place = nil
                }
                .onKeyPress(.upArrow) {
                    let history = facets.consoleHistory
                    guard !history.isEmpty, place != 0 else { return .ignored }
                    if place == nil {
                        draft = code
                    }
                    let earlier = (place ?? history.count) - 1
                    place = earlier
                    code = history[earlier]
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    guard let current = place else { return .ignored }
                    let later = current + 1
                    if later < facets.consoleHistory.count {
                        place = later
                        code = facets.consoleHistory[later]
                    } else {
                        place = nil
                        code = draft
                    }
                    return .handled
                }
        }
        .padding(.horizontal, ToolsDock.inset)
        .padding(.vertical, 6)
    }
}
