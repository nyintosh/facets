import SwiftUI

/// The Sources tab: the scripts one device's page loaded, a script's source with a breakpoint on any line (set on
/// every device at once), and, while the page is stopped, where it stopped, how it got there and its variables.
struct SourcesView: View {
    @Environment(Facets.self) private var facets
    let pane: Pane
    let filter: String

    @State private var scriptID: String?
    /// The shown script's lines, once read.
    @State private var lines: [String] = []
    /// The call the variables are shown for; the innermost when nil.
    @State private var frameID: String?
    @State private var variables: [ScopeVariable] = []

    private static let listWidth: CGFloat = 220
    private static let pauseWidth: CGFloat = 300
    private static let lineHeight: CGFloat = 16
    /// A line longer than this is cut; a minified file is one very long line.
    private static let lineLimit = 2_000
    /// How many of a call's scopes the variables come from.
    private static let scopeLimit = 4

    var body: some View {
        let scripts = (facets.scripts[pane.id] ?? []).filter { filter.isEmpty || $0.url.localizedCaseInsensitiveContains(filter) }
        let script = facets.scripts[pane.id]?.first { $0.id == scriptID }
        let pause = facets.pauses[pane.id]
        let frame = pause?.frames.first { $0.id == frameID } ?? pause?.frames.first
        HStack(spacing: 0) {
            List(scripts, selection: $scriptID) { script in
                VStack(alignment: .leading, spacing: 0) {
                    Text(script.name)
                        .lineLimit(1)
                    Text(script.host)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .help(script.url)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .controlSize(.small)
            .frame(width: Self.listWidth)
            .overlay {
                if scripts.isEmpty {
                    Text(facets.url == nil ? "Open a page to see its scripts." : "No scripts yet. Reload if the page has some.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
            Divider()
            VStack(spacing: 0) {
                controls(paused: pause != nil)
                Divider()
                source(script, stoppedAt: frame?.scriptID == scriptID ? frame?.line : nil)
            }
            if let pause {
                Divider()
                stopped(pause, frame: frame)
                    .frame(width: Self.pauseWidth)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(Motion.quick, value: pause == nil)
        .onAppear { facets.debug(pane.id) }
        // The source is read when a script is chosen; a stop shows the script it stopped in.
        .task(id: scriptID) {
            lines = []
            guard let scriptID else { return }
            facets.inspector(pane.id, send: "Debugger.getScriptSource", params: ["scriptId": scriptID]) { result in
                guard self.scriptID == scriptID else { return }
                lines = (result?["scriptSource"] as? String ?? "").components(separatedBy: "\n")
            }
        }
        .onChange(of: pause, initial: true) {
            frameID = nil
            if let stop = pause?.frames.first {
                scriptID = stop.scriptID
            }
        }
        .task(id: frame) {
            variables = []
            // The call's own variables: every scope inside the page's global ones, innermost first. WebKit keeps a
            // function's arguments and its `let` and `const` names in separate scopes.
            for scope in (frame?.scopes ?? []).filter({ !$0.kind.lowercased().hasPrefix("global") }).prefix(Self.scopeLimit) {
                facets.inspector(pane.id, send: "Runtime.getProperties", params: ["objectId": scope.objectID, "ownProperties": true]) { result in
                    variables += ScopeVariable.variables(result).filter { new in !variables.contains { $0.name == new.name } }
                }
            }
        }
    }

    private func controls(paused: Bool) -> some View {
        HStack(spacing: 12) {
            Button(paused ? "Resume" : "Pause", systemImage: paused ? "play.fill" : "pause.fill") {
                facets.inspector(pane.id, send: paused ? "Debugger.resume" : "Debugger.pause") { _ in }
            }
            .help(paused ? "Resume" : "Pause at the Next Script")
            Group {
                Button("Step Over", systemImage: "arrow.turn.up.right") { step("stepOver") }
                    .help("Step Over")
                Button("Step Into", systemImage: "arrow.down.to.line") { step("stepInto") }
                    .help("Step Into")
                Button("Step Out", systemImage: "arrow.up.to.line") { step("stepOut") }
                    .help("Step Out")
            }
            .disabled(!paused)
            Spacer()
            if !facets.breakpoints.isEmpty {
                Button("Remove All Breakpoints") { facets.breakpoints.forEach(facets.toggle) }
                    .controlSize(.small)
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, ToolsDock.inset)
        .frame(height: 28)
    }

    private func step(_ command: String) {
        facets.inspector(pane.id, send: "Debugger.\(command)") { _ in }
    }

    /// A script's lines, each with its number; clicking a number sets or removes a breakpoint there.
    private func source(_ script: SourceScript?, stoppedAt stop: Int?) -> some View {
        ScrollViewReader { scroller in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { number, line in
                        let breakpoint = script.map { Breakpoint(url: $0.url, line: number) }
                        let set = breakpoint.map(facets.breakpoints.contains) ?? false
                        HStack(spacing: 8) {
                            Button {
                                if let breakpoint {
                                    facets.toggle(breakpoint)
                                }
                            } label: {
                                Text("\(number + 1)")
                                    .monospacedDigit()
                                    .foregroundStyle(set ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                                    .frame(minWidth: 36, alignment: .trailing)
                                    .padding(.horizontal, 4)
                                    .background { if set { Capsule().fill(.tint) } }
                            }
                            .buttonStyle(.plain)
                            .help(set ? "Remove Breakpoint" : "Add Breakpoint on Every Device")
                            Text(line.count > Self.lineLimit ? line.prefix(Self.lineLimit) + "…" : line)
                                .textSelection(.enabled)
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(height: Self.lineHeight)
                        .padding(.trailing, ToolsDock.inset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(stop == number ? Color.yellow.opacity(0.25) : .clear)
                        .id(number)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                if script == nil {
                    Text("Choose a script to see its source.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .onChange(of: "\(stop ?? -1) \(lines.count)") {
                if let stop, stop < lines.count {
                    scroller.scrollTo(stop, anchor: .center)
                }
            }
        }
    }

    /// The protocols' word for why a page stopped, for the heading; Chromium says "other" for a breakpoint.
    private static func reason(_ reason: String) -> String {
        let word = reason.lowercased()
        return word.isEmpty || word == "other" ? " at a breakpoint" : word == "breakpoint" ? " at a breakpoint" : ": \(word)"
    }

    /// Why the page stopped, the calls that led there (choosing one shows its variables), and the variables.
    private func stopped(_ pause: Pause, frame: Pause.Frame?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(pane.device) stopped\(Self.reason(pause.reason))")
                    .font(.system(size: 11, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Call Stack")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(pause.frames) { call in
                        let name = facets.scripts[pane.id]?.first { $0.id == call.scriptID }?.name ?? ""
                        Button {
                            frameID = call.id
                            scriptID = call.scriptID
                        } label: {
                            HStack {
                                Text(call.function)
                                    .fontWeight(call.id == frame?.id ? .semibold : .regular)
                                Spacer(minLength: 8)
                                Text("\(name):\(call.line + 1)")
                                    .foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Variables")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(variables) { variable in
                        (Text(variable.name).foregroundStyle(Color(nsColor: .systemPurple)) + Text(": ").foregroundStyle(.secondary) + Text(variable.value))
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                    if variables.isEmpty {
                        Text("None in this call.")
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ToolsDock.inset)
        }
        .background(.background)
    }
}
