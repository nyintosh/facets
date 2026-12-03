import SwiftUI

/// Where a device's Sources tab is, kept while other tabs show, as in Chrome DevTools: the script shown, and the
/// sites and folders of the outline that are open (they start shut).
struct SourcesPlace {
    var scriptID: String?
    var opened: Set<String> = []
}

/// The Sources tab: the scripts one device's page loaded, a script's source with a breakpoint on any line (set on
/// every device at once), and, while the page is stopped, where it stopped, how it got there and its variables.
struct SourcesView: View {
    @Environment(Facets.self) private var facets
    /// Whether the side panel goes under the rest, the tools being taller than wide.
    @Environment(\.toolsStacked) private var stacked
    let pane: Pane
    let filter: String

    /// The shown script's text as read, and as shown: coloured, and tidied or not.
    @State private var source: String?
    @State private var text: SourceText?
    /// Whether the script is shown tidied: one statement to a line. A minified script starts that way.
    @State private var tidied = false
    // Where the tab is for this device lives in the window's state, so it outlives switching tabs.
    private var scriptID: String? {
        get { facets.sourcesPlaces[pane.id]?.scriptID }
        nonmutating set { facets.sourcesPlaces[pane.id, default: SourcesPlace()].scriptID = newValue }
    }
    private var opened: Set<String> {
        get { facets.sourcesPlaces[pane.id]?.opened ?? [] }
        nonmutating set { facets.sourcesPlaces[pane.id, default: SourcesPlace()].opened = newValue }
    }
    /// A script and line asked for from the console, the line in the real file; marked while that script shows.
    @State private var revealed: (script: String, line: Int)?
    /// The call the variables are shown for; the innermost when nil.
    @State private var frameID: String?
    @State private var variables: [ScopeVariable] = []
    /// The word under the pointer while the page is stopped, with its value in the shown call once worked out.
    @State private var hovered: Hover?
    /// The shown line whose breakpoint condition is being typed, and the text so far.
    @State private var conditionLine: Int?
    @State private var condition = ""
    /// Searching inside every script, as Chrome DevTools' Search does: the text, and the lines found, by script.
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var found: [Found] = []
    @State private var searchedFor: String?

    private struct Found: Identifiable {
        let script: SourceScript
        /// From 0, as the protocols count.
        let line: Int
        /// The line around the first match, cut to show it near the start: what comes before, the match, and after.
        let before: String
        let match: String
        let after: String

        var id: String { "\(script.id) \(line)" }
    }

    /// How many characters before a match a found line keeps, so the match shows in a narrow list.
    private static let foundLead = 12

    private struct Hover: Equatable {
        var line: Int
        var piece: Int
        var value: String?
    }

    @AppStorage("sourcesListWidth") private var listWidth = Self.usualListWidth
    @AppStorage("sourcesStopWidth") private var stopWidth = Self.usualStopWidth
    private static let usualListWidth = 220.0
    private static let usualStopWidth = 300.0
    private static let sideWidths = 120.0...600.0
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
            VStack(spacing: 0) {
                if searching {
                    search
                } else {
                    List(selection: Binding { scriptID } set: { scriptID = $0 }) {
                        ForEach(SourceNode.outline(scripts)) { site in
                            row(site)
                        }
                    }
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                    .controlSize(.small)
                }
                Divider()
                HStack {
                    Toggle(isOn: $searching) {
                        Label("Search in All Scripts", systemImage: "magnifyingglass")
                    }
                    .toggleStyle(.button)
                    .help("Search in All Scripts")
                    Button("Expand All", systemImage: "rectangle.expand.vertical") {
                        opened = Self.folders(SourceNode.outline(scripts))
                    }
                    .help("Expand All")
                    Button("Collapse All", systemImage: "rectangle.compress.vertical") { opened = [] }
                        .help("Collapse All")
                        .disabled(opened.isEmpty || searching)
                    Spacer()
                }
                .labelStyle(.iconTarget(22))
                .buttonStyle(.borderless)
                .disabled(scripts.isEmpty)
                .padding(.horizontal, ToolsDock.inset)
                .padding(.vertical, 6)
            }
            .frame(width: listWidth)
            .overlay {
                if scripts.isEmpty, !searching {
                    Text(facets.url == nil ? "Open a page to see its scripts." : filter.isEmpty ? "No scripts yet. Reload if the page has some." : "No scripts match “\(filter)”.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }
            SideDivider(width: $listWidth, range: Self.sideWidths, sideLeads: true) {
                // The longest name at its depth in the outline.
                Self.fittedWidth(SourceNode.outline(scripts), depth: 0, opened: opened)
            }
            (stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
                VStack(spacing: 0) {
                    controls(paused: pause != nil)
                    Divider()
                    source(script, stoppedAt: frame?.scriptID == scriptID ? frame.flatMap { text?.shownLine(forLine: $0.line, column: $0.column) } : nil, in: frame?.scriptID == scriptID ? frame : nil, revealed: revealed.flatMap { $0.script == scriptID ? text?.shownLine(forLine: $0.line, column: 0) : nil })
                }
                if let pause {
                    if stacked {
                        Divider()
                    } else {
                        SideDivider(width: $stopWidth, range: Self.sideWidths, sideLeads: false) { Self.usualStopWidth }
                    }
                    stopped(pause, frame: frame)
                        .frame(width: stacked ? nil : stopWidth)
                        .transition(.move(edge: stacked ? .bottom : .trailing).combined(with: .opacity))
                }
            }
        }
        .animation(Motion.quick, value: pause == nil)
        // The source is read when a script is chosen; a stop shows the script it stopped in.
        .task(id: scriptID) {
            source = nil
            text = nil
            guard let scriptID else { return }
            facets.inspector(pane.id, send: "Debugger.getScriptSource", params: ["scriptId": scriptID]) { result in
                guard self.scriptID == scriptID else { return }
                let read = result?["scriptSource"] as? String ?? ""
                tidied = SourceText.looksMinified(read)
                source = read
            }
        }
        // Colouring and tidying a large script takes a moment, so it's done off the main thread.
        .task(id: "\(source?.count ?? -1) \(tidied)") {
            guard let source else { return }
            let tidied = tidied
            let shown = await Task.detached { SourceText(source, tidied: tidied) }.value
            if !Task.isCancelled {
                text = shown
            }
        }
        .onChange(of: facets.revealedSource.map { "\($0.pane) \($0.url) \($0.line)" }, initial: true) { reveal() }
        .onChange(of: pause, initial: true) {
            frameID = nil
            if let stop = pause?.frames.first {
                scriptID = stop.scriptID
                // The outline opens down to the script the page stopped in.
                opened.formUnion(Self.path(to: stop.scriptID, in: SourceNode.outline(facets.scripts[pane.id] ?? [])) ?? [])
            }
        }
        .task(id: frame) {
            variables = []
            hovered = nil
            // The call's own variables: every scope inside the page's global ones, innermost first. WebKit keeps a
            // function's arguments and its `let` and `const` names in separate scopes.
            for scope in (frame?.scopes ?? []).filter({ !$0.kind.lowercased().hasPrefix("global") }).prefix(Self.scopeLimit) {
                facets.inspector(pane.id, send: "Runtime.getProperties", params: ["objectId": scope.objectID, "ownProperties": true]) { result in
                    variables += ScopeVariable.variables(result).filter { new in !variables.contains { $0.name == new.name } }
                }
            }
        }
    }

    /// A site or folder, which opens to show what it holds, or a script.
    private func row(_ node: SourceNode) -> AnyView {
        if let script = node.script {
            return AnyView(
                Label(node.name, systemImage: "doc.text")
                    .lineLimit(1)
                    .help(script.url)
                    .tag(script.id)
            )
        }
        return AnyView(
            DisclosureGroup(isExpanded: Binding { opened.contains(node.id) } set: { open in
                if open {
                    opened.insert(node.id)
                } else {
                    opened.remove(node.id)
                }
            }) {
                ForEach(node.children) { child in
                    row(child)
                }
            } label: {
                Label(node.name, systemImage: node.id.dropFirst().contains("/") ? "folder" : "globe")
                    .lineLimit(1)
            }
        )
    }

    /// Every site and folder of an outline, for Expand All.
    private static func folders(_ nodes: [SourceNode]) -> Set<String> {
        Set(nodes.filter { $0.script == nil }.flatMap { [$0.id] + folders($0.children) })
    }

    /// The sites and folders above a script, or nil if the outline doesn't hold it.
    private static func path(to script: String, in nodes: [SourceNode]) -> [String]? {
        for node in nodes {
            if node.script?.id == script {
                return []
            }
            if let below = path(to: script, in: node.children) {
                return [node.id] + below
            }
        }
        return nil
    }

    private static let depthIndent = 16.0

    /// The width that shows the longest name among the rows in view: those under open sites and folders.
    private static func fittedWidth(_ nodes: [SourceNode], depth: Int, opened: Set<String>) -> Double {
        nodes.map { node in
            let own = SideDivider.width(fitting: [node.name]) + Double(depth) * depthIndent + depthIndent
            return opened.contains(node.id) ? max(own, fittedWidth(node.children, depth: depth + 1, opened: opened)) : own
        }.max() ?? 0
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
            Toggle(isOn: Binding { facets.pausesOnExceptions } set: { facets.pausesOnExceptions = $0 }) {
                Label("Pause on Errors", systemImage: "exclamationmark.octagon")
            }
            .toggleStyle(.button)
            .help("Pause Where the Page Throws an Error Nothing Catches")
            Toggle(isOn: $tidied) {
                Label("Tidy", systemImage: "curlybraces")
            }
            .toggleStyle(.button)
            .help(tidied ? "Show the Script as Written" : "Show One Statement to a Line")
            .disabled(source == nil)
            Spacer()
            if !facets.breakpoints.isEmpty {
                Button("Remove All Breakpoints") { facets.breakpoints.forEach(facets.toggle) }
                    .controlSize(.small)
            }
        }
        .labelStyle(.iconTarget(22))
        .buttonStyle(.borderless)
        .padding(.horizontal, ToolsDock.inset)
        .frame(height: 28)
    }

    private func step(_ command: String) {
        facets.inspector(pane.id, send: "Debugger.\(command)") { _ in }
    }

    /// A script's lines, each with its number; clicking a number sets or removes a breakpoint where that line
    /// starts in the real file.
    /// Opens the script and line the console asked for, if it's this device's.
    private func reveal() {
        guard let asked = facets.revealedSource, asked.pane == pane.id else { return }
        facets.revealedSource = nil
        guard let script = facets.scripts[pane.id]?.last(where: { $0.url == asked.url }) else {
            facets.notice = "That script isn’t loaded in \(facets.name(of: pane)) any more."
            return
        }
        opened.formUnion(Self.path(to: script.id, in: SourceNode.outline(facets.scripts[pane.id] ?? [])) ?? [])
        scriptID = script.id
        revealed = (script.id, asked.line)
    }

    private func source(_ script: SourceScript?, stoppedAt stop: Int?, in frame: Pause.Frame?, revealed: Int?) -> some View {
        let lines = text?.lines ?? []
        // The shown lines that hold a breakpoint of this script, each with its breakpoint.
        let marked = Dictionary(facets.breakpoints.filter { $0.url == script?.url }.compactMap { breakpoint in text?.shownLine(forLine: breakpoint.line, column: breakpoint.column).map { ($0, breakpoint) } }) { first, _ in first }
        return ScrollViewReader { scroller in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { number, line in
                        let existing = marked[number]
                        HStack(spacing: 8) {
                            Button {
                                guard let script else { return }
                                // Removing takes the breakpoint the mark stands for; adding puts one at the line's start.
                                facets.toggle(existing ?? Breakpoint(url: script.url, line: line.line, column: line.column))
                            } label: {
                                Text("\(number + 1)")
                                    .monospacedDigit()
                                    .foregroundStyle(existing != nil ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                                    .frame(minWidth: 36, alignment: .trailing)
                                    .padding(.horizontal, 4)
                                    // Orange for one that stops only when its condition holds.
                                    .background { if let existing { Capsule().fill(existing.condition.isEmpty ? AnyShapeStyle(.tint) : AnyShapeStyle(.orange)) } }
                            }
                            .buttonStyle(.plain)
                            .help(existing.map { $0.condition.isEmpty ? "Remove Breakpoint" : "Stops when \($0.condition)" } ?? "Add Breakpoint on Every Device")
                            .contextMenu {
                                Button(existing == nil ? "Add Conditional Breakpoint…" : "Edit Condition…") {
                                    condition = existing?.condition ?? ""
                                    conditionLine = number
                                }
                            }
                            .popover(isPresented: Binding { conditionLine == number } set: { if !$0 { conditionLine = nil } }, arrowEdge: .trailing) {
                                TextField("Stop when, such as i > 5", text: $condition)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                    .frame(width: 280)
                                    .padding(10)
                                    .onSubmit {
                                        guard let script else { return }
                                        // The breakpoint is set again with the new condition; an empty one stops every time.
                                        if let existing {
                                            facets.toggle(existing)
                                        }
                                        facets.toggle(Breakpoint(url: script.url, line: line.line, column: line.column, condition: condition.trimmingCharacters(in: .whitespaces)))
                                        conditionLine = nil
                                    }
                            }
                            if let frame {
                                // Stopped, each word shows its value in the shown call when pointed at.
                                HStack(spacing: 0) {
                                    ForEach(Array(Self.pieces(line).enumerated()), id: \.offset) { index, piece in
                                        Text(piece.text)
                                            .foregroundStyle(piece.kind.color)
                                            .onHover { inside in hover(inside ? Hover(line: number, piece: index) : nil, piece, in: frame) }
                                            .popover(isPresented: Binding { hovered?.line == number && hovered?.piece == index && hovered?.value != nil } set: { if !$0 { hovered = nil } }, arrowEdge: .bottom) {
                                                Text("\(piece.text): \(hovered?.value ?? "")")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .lineLimit(6)
                                                    .textSelection(.enabled)
                                                    .padding(8)
                                                    .frame(maxWidth: 420)
                                            }
                                    }
                                }
                            } else {
                                Self.pieces(line).reduce(Text("")) { Text("\($0)\(Text($1.text).foregroundStyle($1.kind.color))") }
                                    .textSelection(.enabled)
                            }
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(height: Self.lineHeight)
                        .padding(.trailing, ToolsDock.inset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(stop == number ? Color.yellow.opacity(0.25) : revealed == number ? Color.accentColor.opacity(0.18) : .clear)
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
                } else if text == nil {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .onChange(of: "\(stop ?? -1) \(revealed ?? -1) \(lines.count)") {
                if let line = stop ?? revealed, line < lines.count {
                    scroller.scrollTo(line, anchor: .center)
                }
            }
        }
    }

    /// A line's pieces, cut where a line runs very long.
    private static func pieces(_ line: SourceText.Line) -> [SourceText.Piece] {
        var room = lineLimit
        var shown: [SourceText.Piece] = []
        for piece in line.pieces where room > 0 {
            shown.append(piece.text.count > room ? SourceText.Piece(text: piece.text.prefix(room) + "…", kind: piece.kind) : piece)
            room -= piece.text.count
        }
        return shown
    }

    /// Works out the value of the word the pointer rests on, in the shown call. Only names are looked up: working out
    /// anything more could change what the page is doing.
    private func hover(_ hover: Hover?, _ piece: SourceText.Piece, in frame: Pause.Frame) {
        guard let hover, piece.kind == .plain, piece.text.first.map({ $0.isLetter || $0 == "_" || $0 == "$" }) == true else {
            hovered = nil
            return
        }
        hovered = hover
        facets.evaluate(piece.text, inCall: frame.id, of: pane.id) { value, threw in
            if hovered == hover, !threw {
                hovered?.value = value
            }
        }
    }

    /// A field for the text, then each script's lines that hold it; a line opens its script there.
    private var search: some View {
        VStack(spacing: 0) {
            TextField("Search in All Scripts", text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .focused($searchFocused)
                .onSubmit(runSearch)
                .padding(ToolsDock.inset)
                // Opened, the search is ready to type into, once the click that opened it has finished.
                .onAppear { DispatchQueue.main.async { searchFocused = true } }
            List {
                ForEach(Dictionary(grouping: found, by: \.script.id).sorted { $0.key < $1.key }, id: \.key) { _, lines in
                    Section(lines[0].script.url.split(separator: "/").last.map(String.init) ?? lines[0].script.url) {
                        ForEach(lines) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("\(line.line + 1)")
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                                Text("\(line.before)\(Text(line.match).fontWeight(.bold).foregroundStyle(.tint))\(line.after)")
                                    .lineLimit(1)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .contentShape(.rect)
                            .onTapGesture {
                                scriptID = line.script.id
                                revealed = (line.script.id, line.line)
                            }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .overlay {
                if let searchedFor, found.isEmpty {
                    Text("No matches for “\(searchedFor)”.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding()
                }
            }
        }
    }

    /// Asks the engine for the lines holding the text in each of the device's scripts.
    private func runSearch() {
        let text = query
        found = []
        searchedFor = nil
        guard !text.isEmpty else { return }
        let scripts = facets.scripts[pane.id] ?? []
        var waiting = scripts.count
        for script in scripts {
            facets.inspector(pane.id, send: "Debugger.searchInContent", params: ["scriptId": script.id, "query": text, "caseSensitive": false, "isRegex": false]) { result in
                guard query == text else { return }
                for match in result?["result"] as? [[String: Any]] ?? [] {
                    if let line = (match["lineNumber"] as? NSNumber)?.intValue, let content = match["lineContent"] as? String,
                       let range = content.range(of: text, options: .caseInsensitive) {
                        // A long line, such as a minified script's, shows from a little before the text, marked cut.
                        let start = content.index(range.lowerBound, offsetBy: -Self.foundLead, limitedBy: content.startIndex) ?? content.startIndex
                        let lead = content[start..<range.lowerBound]
                        let before = start == content.startIndex ? String(lead.drop { $0.isWhitespace }) : "…" + lead
                        found.append(Found(script: script, line: line, before: before, match: String(content[range]), after: String(content[range.upperBound...].prefix(200))))
                    }
                }
                waiting -= 1
                if waiting == 0 {
                    searchedFor = text
                }
            }
        }
        if scripts.isEmpty {
            searchedFor = text
        }
    }

    /// Why a page stopped, as the heading ends; nothing for a stop it has no words for, such as one asked for.
    private static func reason(_ cause: Pause.Cause) -> String {
        switch cause {
        case .breakpoint: " at a breakpoint"
        case .step: " after a step"
        case .error: " on an error"
        case .debuggerStatement: " at a debugger statement"
        case .other: ""
        }
    }

    /// Why the page stopped, the calls that led there (choosing one shows its variables), and the variables.
    private func stopped(_ pause: Pause, frame: Pause.Frame?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(facets.name(of: pane)) stopped\(Self.reason(pause.cause(chromium: facets.chromiumViews[pane.id] != nil)))")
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
                        Text("\(Text(variable.name).foregroundStyle(Color(nsColor: .systemPurple)))\(Text(": ").foregroundStyle(.secondary))\(variable.value)")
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

extension SourceText.Kind {
    /// The colour code of this kind shows in, as Xcode's default theme gives it.
    var color: Color {
        switch self {
        case .plain: .primary
        case .keyword: Color(nsColor: .systemPurple)
        case .string: Color(nsColor: .systemRed)
        case .number: Color(nsColor: .systemBlue)
        case .comment: Color(nsColor: .systemGreen)
        case .regex: Color(nsColor: .systemOrange)
        }
    }
}
