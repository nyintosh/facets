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
        .padding(.horizontal, ToolsDock.inset)
        .padding(.vertical, 6)
    }
}
