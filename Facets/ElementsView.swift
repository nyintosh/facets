import SwiftUI

/// Where a device's Elements tab is, kept while other tabs show, as in Chrome DevTools: the element selected, the
/// rows open, the states forced on elements (such as `hover`), and the deepest element the breadcrumb path has
/// reached, so choosing one of its ancestors keeps the path below it. A new page starts it afresh.
struct ElementsPlace {
    var selection: Int?
    var expanded: Set<Int> = []
    var forced: [Int: Set<String>] = [:]
    var trailEnd: Int?
}

/// The Elements tab: one device's document as an outline, and the styles of the element selected in it. Pointing at
/// a row highlights its element on the page, drawn by the engine over the page, never added to it.
struct ElementsView: View {
    @Environment(Facets.self) private var facets
    /// Whether the side panel goes under the rest, the tools being taller than wide.
    @Environment(\.toolsStacked) private var stacked
    let pane: Pane
    let filter: String

    /// The row to scroll to: an element just picked on the page.
    @State private var revealed: Int?
    @FocusState private var outlineFocused: Bool

    // Where the tab is for this device lives in the window's state, so it outlives switching tabs.
    private var place: ElementsPlace {
        get { facets.elementsPlaces[pane.id] ?? ElementsPlace() }
        nonmutating set { facets.elementsPlaces[pane.id] = newValue }
    }
    private var expanded: Set<Int> {
        get { place.expanded }
        nonmutating set { place.expanded = newValue }
    }
    private var selection: Int? {
        get { place.selection }
        nonmutating set { place.selection = newValue }
    }
    private var forced: [Int: Set<String>] {
        get { place.forced }
        nonmutating set { place.forced = newValue }
    }
    private var trailEnd: Int? {
        get { place.trailEnd }
        nonmutating set { place.trailEnd = newValue }
    }

    /// The states an element can be forced into, in Chrome DevTools' order.
    private static let states = ["active", "hover", "focus", "focus-visible", "focus-within", "visited"]

    private static let indent: CGFloat = 14
    private static let rowHeight: CGFloat = 18
    @AppStorage("elementsStylesWidth") private var stylesWidth = Self.usualStylesWidth
    private static let usualStylesWidth = 380.0
    private static let stylesWidths = 240.0...800.0
    /// Attribute values and text longer than this are cut in the outline.
    private static let textLimit = 120

    var body: some View {
        let tree = facets.domTrees[pane.id]
        (stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
          VStack(spacing: 0) {
            ScrollViewReader { scroller in
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(tree?.rows(expanded: expanded) ?? [], id: \.node.id) { row in
                            self.row(row.node, depth: row.depth)
                                .id(row.node.id)
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: revealed) {
                    if let revealed {
                        scroller.scrollTo(revealed, anchor: .center)
                        self.revealed = nil
                    }
                }
            }
            // The arrow keys move through the outline as in Chrome DevTools: up and down between rows, right to open
            // and then into an element, left to close and then out to its parent.
            .focusable()
            .focusEffectDisabled()
            .focused($outlineFocused)
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                guard let tree else { return .ignored }
                move(press.key, in: tree)
                return .handled
            }
            .onHover { inside in
                if !inside {
                    facets.highlight(nil, in: pane.id)
                }
            }
            // Pick an element by clicking it on the page.
            .overlay(alignment: .topTrailing) {
                let picking = facets.picking.contains(pane.id)
                Button(picking ? "Stop Picking" : "Pick an Element on the Page", systemImage: "scope") {
                    facets.pick(!picking, in: pane.id)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(picking ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 26, height: 26)
                .glassEffect(.regular, in: .circle)
                .padding(8)
                .help(picking ? "Stop Picking" : "Pick an Element on the Page")
                .disabled(tree == nil)
            }
            .overlay {
                if tree == nil {
                    ContentUnavailableView("No Document", systemImage: "chevron.left.forwardslash.chevron.right", description: Text(facets.url == nil ? "Open a page to see its elements." : "Waiting for the page on \(pane.device)."))
                }
            }
            if let tree, let selection {
                Divider()
                breadcrumbs(to: trailEnd.flatMap { Self.isAncestor(selection, of: $0, in: tree) ? $0 : nil } ?? selection, selected: selection, in: tree)
            }
          }
            if stacked {
                Divider()
            } else {
                SideDivider(width: $stylesWidth, range: Self.stylesWidths, sideLeads: false) { Self.usualStylesWidth }
            }
            StylesView(pane: pane, node: selection.flatMap { tree?.nodes[$0] }, path: selection.flatMap { tree?.selector(for: $0) }, forced: selection.flatMap { forced[$0] } ?? [], filter: filter)
                .frame(width: stacked ? nil : stylesWidth)
        }
        // The document is asked for when the tab shows it, and again after the page loads another, once that page
        // has loaded: asked for sooner, the document comes back still empty.
        .task(id: "\(pane.id) \(tree == nil) \(facets.loadProgress[pane.id] == nil)") {
            if tree == nil, facets.loadProgress[pane.id] == nil {
                expanded = []
                selection = nil
                facets.loadDocument(pane.id)
            }
        }
        .onChange(of: selection) {
            if let selection, let tree = facets.domTrees[pane.id], trailEnd.map({ !Self.isAncestor(selection, of: $0, in: tree) }) ?? true {
                trailEnd = selection
            }
        }
        .onChange(of: tree?.root) {
            forced = [:]
            trailEnd = nil
            openBody()
        }
        // An element picked on the page is selected, with the elements above it opened to show it.
        .onChange(of: facets.picked[pane.id]) {
            guard let node = facets.picked[pane.id], let tree = facets.domTrees[pane.id] else { return }
            var above = tree.nodes[node]?.parent
            while let id = above {
                expanded.insert(id)
                above = tree.nodes[id]?.parent
            }
            selection = node
            revealed = node
            facets.picked[pane.id] = nil
        }
        .onAppear { openBody() }
        .onDisappear {
            facets.highlight(nil, in: pane.id)
            if facets.picking.contains(pane.id) {
                facets.pick(false, in: pane.id)
            }
        }
    }

    /// A new document opens down to the body's children, like browsers' own tools.
    private func openBody() {
        guard expanded.isEmpty, let tree = facets.domTrees[pane.id] else { return }
        for node in tree.nodes.values where node.type == DOMNode.element && (node.name == "html" || node.name == "body") {
            expand(node)
        }
    }

    private func expand(_ node: DOMNode) {
        expanded.insert(node.id)
        if node.children == nil {
            facets.requestChildren(of: node.id, in: pane.id)
        }
    }

    private func row(_ node: DOMNode, depth: Int) -> some View {
        let open = expanded.contains(node.id)
        let selected = selection == node.id
        return HStack(spacing: 2) {
            Group {
                if node.childCount > 0 {
                    Button(open ? "Collapse" : "Expand", systemImage: "chevron.right") {
                        if open {
                            expanded.remove(node.id)
                        } else {
                            expand(node)
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .animation(Motion.quick, value: open)
                } else {
                    Color.clear
                }
            }
            .frame(width: 12, height: Self.rowHeight)
            .contentShape(.rect)
            label(node, open: open, selected: selected)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, ToolsDock.inset + CGFloat(depth) * Self.indent)
        .padding(.trailing, ToolsDock.inset)
        .frame(height: Self.rowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear))
        .contentShape(.rect)
        .onTapGesture {
            selection = node.id
            outlineFocused = true
        }
        .contextMenu {
            if node.type == DOMNode.element {
                menu(for: node)
            }
        }
        .onHover { inside in
            if inside, node.type == DOMNode.element {
                facets.highlight(node.id, in: pane.id)
            }
        }
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// What Chrome DevTools offers on an element's right-click that suits every device's engine.
    @ViewBuilder private func menu(for node: DOMNode) -> some View {
        Button("Copy Element") {
            facets.inspector(pane.id, send: "DOM.getOuterHTML", params: ["nodeId": node.id]) { result in
                if let html = result?["outerHTML"] as? String {
                    NetworkView.copy(html)
                }
            }
        }
        Button("Copy Selector") {
            if let selector = facets.domTrees[pane.id]?.selector(for: node.id) {
                NetworkView.copy(selector)
            }
        }
        Divider()
        Menu("Force State") {
            ForEach(Self.states, id: \.self) { state in
                Toggle(":\(state)", isOn: Binding { forced[node.id]?.contains(state) == true } set: { on in
                    if on {
                        forced[node.id, default: []].insert(state)
                    } else {
                        forced[node.id]?.remove(state)
                    }
                    facets.inspector(pane.id, send: "CSS.forcePseudoState", params: ["nodeId": node.id, "forcedPseudoClasses": Array(forced[node.id] ?? [])]) { _ in }
                })
            }
        }
        Button("Scroll into View") {
            call("function() { this.scrollIntoView({ block: 'center', behavior: 'instant' }); }", on: node.id)
        }
        Button("Hide Element") {
            call("function() { this.style.visibility = this.style.visibility === 'hidden' ? '' : 'hidden'; }", on: node.id)
        }
        Divider()
        Button("Delete Element") {
            facets.highlight(nil, in: pane.id)
            if selection == node.id {
                selection = node.parent
            }
            facets.inspector(pane.id, send: "DOM.removeNode", params: ["nodeId": node.id]) { _ in }
        }
    }

    /// Runs a function with the element as `this`, in its page: the protocols' way to reach a node from script.
    private func call(_ function: String, on node: Int) {
        facets.inspector(pane.id, send: "DOM.resolveNode", params: ["nodeId": node]) { result in
            guard let object = (result?["object"] as? [String: Any])?["objectId"] as? String else { return }
            facets.inspector(pane.id, send: "Runtime.callFunctionOn", params: ["objectId": object, "functionDeclaration": function]) { _ in }
        }
    }

    private func move(_ key: KeyEquivalent, in tree: DOMTree) {
        let rows = tree.rows(expanded: expanded).map(\.node)
        guard let current = rows.firstIndex(where: { $0.id == selection }) else {
            selection = rows.first?.id
            return
        }
        let node = rows[current]
        var next: Int?
        switch key {
        case .upArrow: next = current > 0 ? rows[current - 1].id : nil
        case .downArrow: next = current + 1 < rows.count ? rows[current + 1].id : nil
        case .rightArrow:
            if node.childCount > 0, !expanded.contains(node.id) {
                expand(node)
            } else {
                next = node.children?.first
            }
        default:
            if expanded.contains(node.id) {
                expanded.remove(node.id)
            } else if let parent = node.parent, tree.nodes[parent]?.type == DOMNode.element {
                next = parent
            }
        }
        if let next {
            selection = next
            revealed = next
            facets.highlight(tree.nodes[next]?.type == DOMNode.element ? next : nil, in: pane.id)
        }
    }

    /// The selected element's ancestors as a path under the outline, as Chrome DevTools shows it; each selects its
    /// element.
    private func breadcrumbs(to end: Int, selected node: Int, in tree: DOMTree) -> some View {
        var path: [DOMNode] = []
        var current: Int? = end
        while let id = current, let found = tree.nodes[id], found.type == DOMNode.element {
            path.insert(found, at: 0)
            current = found.parent
        }
        return ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(path) { element in
                    Button {
                        selection = element.id
                        revealed = element.id
                    } label: {
                        Text(Self.crumb(element))
                            .foregroundStyle(element.id == node ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        facets.highlight(inside ? element.id : nil, in: pane.id)
                    }
                    if element.id != end {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 7, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .lineLimit(1)
            .padding(.horizontal, ToolsDock.inset)
        }
        .scrollIndicators(.hidden)
        .frame(height: 22)
    }

    /// Whether `node` is `descendant` itself or one of the elements above it.
    private static func isAncestor(_ node: Int, of descendant: Int, in tree: DOMTree) -> Bool {
        var current: Int? = descendant
        while let id = current {
            if id == node { return true }
            current = tree.nodes[id]?.parent
        }
        return false
    }

    /// An element as a breadcrumb names it: its tag, then its id, then its first class.
    private static func crumb(_ element: DOMNode) -> String {
        let id = element.attributes.first { $0.name == "id" }?.value ?? ""
        let firstClass = element.attributes.first { $0.name == "class" }?.value.split(separator: " ").first.map(String.init) ?? ""
        return element.name + (id.isEmpty ? "" : "#\(id)") + (firstClass.isEmpty ? "" : ".\(firstClass)")
    }

    /// A node as its source reads: an element's tag with its attributes, text in quotes, a comment between its marks.
    private func label(_ node: DOMNode, open: Bool, selected: Bool) -> Text {
        func part(_ text: String, _ color: Color) -> Text {
            Text(text).foregroundStyle(selected ? .white : color)
        }
        switch node.type {
        case DOMNode.element:
            var text = Text("\(part("<", .secondary))\(part(node.name, Color(nsColor: .systemPurple)))")
            for attribute in node.attributes {
                text = Text("\(text)\(part(" \(attribute.name)", Color(nsColor: .systemOrange)))")
                if !attribute.value.isEmpty {
                    text = Text("\(text)\(part("=\"", .secondary))\(part(Self.cut(attribute.value), Color(nsColor: .systemBlue)))\(part("\"", .secondary))")
                }
            }
            text = Text("\(text)\(part(">", .secondary))")
            // Closed, an element with children shows that it has them.
            if node.childCount > 0, !open {
                text = Text("\(text)\(part("…", .secondary))\(part("</", .secondary))\(part(node.name, Color(nsColor: .systemPurple)))\(part(">", .secondary))")
            }
            return text
        case DOMNode.text:
            return part("\"\(Self.cut(node.value.trimmingCharacters(in: .whitespacesAndNewlines)))\"", .primary)
        case DOMNode.comment:
            return part("<!--\(Self.cut(node.value))-->", Color(nsColor: .systemGreen))
        case DOMNode.doctype:
            return part("<!DOCTYPE \(node.name)>", .secondary)
        default:
            return part(node.name, .secondary)
        }
    }

    private static func cut(_ text: String) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        return line.count > textLimit ? line.prefix(textLimit) + "…" : line
    }
}

/// The selected element's styles: the rules that apply to it, or every property as the engine computed it. A value
/// can be changed, and a property added to a rule; each change applies on every device at once.
private struct StylesView: View {
    @Environment(Facets.self) private var facets
    let pane: Pane
    let node: DOMNode?
    /// A selector for the element itself, for changes to its own style.
    let path: String?
    /// The states forced on the element: forcing one brings its rules in, so the rules are read again.
    let forced: Set<String>
    let filter: String

    @State private var showsComputed = false
    @State private var rules: [StyleRule] = []
    @State private var computed: [StyleRule.Property] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Shows", selection: $showsComputed) {
                    Text("Styles").tag(false)
                    Text("Computed").tag(true)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .labelsHidden()
                .fixedSize()
                Spacer()
            }
            .padding(.horizontal, ToolsDock.inset)
            .padding(.vertical, 5)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if showsComputed {
                        if let box = BoxModel(computed: computed) {
                            BoxModelView(box: box)
                                .frame(maxWidth: .infinity)
                        }
                        properties(computed)
                    } else {
                        if !facets.styleChanges.isEmpty {
                            changes
                        }
                        ForEach(rules) { rule in
                            // A heading where the rules that only pass their values down begin.
                            if rule.inherited, rule.id == rules.first(where: \.inherited)?.id {
                                Text("Inherited")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 4)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(rule.selector)
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .textSelection(.enabled)
                                    Spacer(minLength: 8)
                                    Text(rule.source)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Group {
                                    if rule.inherited {
                                        properties(rule.properties)
                                    } else {
                                        editable(rule)
                                    }
                                }
                                .padding(.leading, 12)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(ToolsDock.inset)
            }
            .overlay {
                if node?.type != DOMNode.element {
                    Text("Select an element to see its styles.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .background(.background)
        .task(id: "\(node?.id ?? 0) \(facets.styleChanges.map(\.id)) \(forced.sorted())") {
            guard let node, node.type == DOMNode.element else {
                rules = []
                computed = []
                return
            }
            // A change reaches the page a moment after it's made; the computed values are read after that.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            facets.styles(of: node.id, in: pane.id) { rules, computed in
                guard self.node?.id == node.id else { return }
                self.rules = rules
                self.computed = computed
            }
        }
    }

    /// The changes made here, with a way to take them along and to undo them all.
    private var changes: some View {
        HStack(spacing: 8) {
            Text(facets.styleChanges.count == 1 ? "1 change, on every device" : "\(facets.styleChanges.count) changes, on every device")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Copy CSS") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(StyleChange.css(facets.styleChanges, important: false), forType: .string)
            }
            Button("Reset") { facets.styleChanges = [] }
        }
        .controlSize(.small)
    }

    /// The selector a change to this rule is made for: the rule's own, or the element's path for its style attribute.
    private func selector(of rule: StyleRule) -> String? {
        rule.selector == StyleRule.elementSelector ? path : rule.selector
    }

    /// A rule's properties with values that can be changed, the changed ones in the accent colour, then the
    /// properties added here and a field to add another.
    private func editable(_ rule: StyleRule) -> some View {
        let selector = selector(of: rule)
        let changed = facets.styleChanges.filter { $0.selector == selector }
        let added = changed.filter { change in !rule.properties.contains { $0.name == change.name } }
        let shown = rule.properties.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) || $0.value.localizedCaseInsensitiveContains(filter) }
        return VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, property in
                let change = changed.first { $0.name == property.name }
                let written = property.value + (property.important ? " !important" : "")
                StyleValue(name: property.name, value: change?.turnedOff ?? change?.value ?? written, changed: change != nil && change?.turnedOff == nil, on: change?.turnedOff == nil, commit: { value in
                    commit(selector, property.name, value)
                }, reset: {
                    facets.styleChanges.removeAll { $0.id == change?.id }
                }, toggle: toggle(property.name, in: rule, change: change, written: written))
            }
            ForEach(added) { change in
                StyleValue(name: change.name, value: change.value, changed: true) { value in
                    commit(selector, change.name, value)
                } reset: {
                    facets.styleChanges.removeAll { $0.id == change.id }
                }
            }
            if selector != nil {
                StyleAddition { name, value in commit(selector, name, value) }
            }
        }
    }

    /// Turns a property of a rule off, or back on; nil for the browser's own rules, which can't be changed.
    private func toggle(_ name: String, in rule: StyleRule, change: StyleChange?, written: String) -> (() -> Void)? {
        guard let selector = selector(of: rule), rule.source != "user agent" else { return nil }
        return {
            if change?.turnedOff != nil {
                facets.styleChanges.removeAll { $0.id == change?.id }
            } else {
                facets.changeStyle(StyleChange(selector: selector, turningOff: name, from: change?.value ?? written, fallback: StyleRule.fallback(for: name, turningOff: rule.id, in: rules)))
            }
        }
    }

    private func commit(_ selector: String?, _ name: String, _ value: String) {
        if let selector, let change = StyleChange(selector: selector, name: name, value: value) {
            facets.changeStyle(change)
        }
    }

    private func properties(_ properties: [StyleRule.Property]) -> some View {
        let shown = properties.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) || $0.value.localizedCaseInsensitiveContains(filter) }
        return VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, property in
                Text("\(Text(property.name).foregroundStyle(Color(nsColor: .systemOrange)))\(Text(": ").foregroundStyle(.secondary))\(property.value + (property.important ? " !important" : ""))\(Text(";").foregroundStyle(.secondary))")
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
    }
}

/// One property of a rule. Clicking the value edits it; Return applies it, Esc leaves it.
private struct StyleValue: View {
    let name: String
    let value: String
    /// Changed here: shown in the accent colour, with a way back.
    let changed: Bool
    /// Off: turned off with its checkbox, shown struck through.
    var on = true
    let commit: (String) -> Void
    let reset: () -> Void
    /// Turns the property off or back on; nil where it can't be, as in the browser's own rules.
    var toggle: (() -> Void)? = nil

    @State private var draft: String?
    @FocusState private var focused: Bool
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            // The checkbox shows on the row under the pointer, and stays while the property is off, as in Chrome
            // DevTools.
            if let toggle {
                Toggle("On", isOn: Binding { on } set: { _ in toggle() })
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .controlSize(.mini)
                    .opacity(hovering || !on ? 1 : 0)
                    .padding(.trailing, 4)
                    .help(on ? "Turn Off" : "Turn On")
            }
            Text(name)
                .foregroundStyle(on ? AnyShapeStyle(Color(nsColor: .systemOrange)) : AnyShapeStyle(.secondary))
                .strikethrough(!on)
            Text(": ").foregroundStyle(.secondary)
            if let draft {
                TextField("value", text: Binding { draft } set: { self.draft = $0 })
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit {
                        commit(draft)
                        self.draft = nil
                    }
                    .onExitCommand { self.draft = nil }
                    .onChange(of: focused) {
                        if !focused {
                            self.draft = nil
                        }
                    }
            } else {
                Button {
                    draft = value
                    focused = true
                } label: {
                    Text(value)
                        .foregroundStyle(!on ? AnyShapeStyle(.secondary) : changed ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .strikethrough(!on)
                }
                .buttonStyle(.plain)
                .pointerStyle(.horizontalText)
                .help("Click to change")
                Text(";").foregroundStyle(.secondary)
                if changed {
                    Button("Undo Change", systemImage: "arrow.uturn.backward", action: reset)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .imageScale(.small)
                        .padding(.leading, 6)
                        .help("Undo Change")
                }
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .onHover { hovering = $0 }
    }
}

/// A field at the end of a rule for a new property, typed as "name: value".
private struct StyleAddition: View {
    let add: (String, String) -> Void

    @State private var text = ""

    var body: some View {
        TextField("property: value", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 11, design: .monospaced))
            .onSubmit {
                let parts = text.split(separator: ":", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    add(parts[0], parts[1])
                    text = ""
                }
            }
    }
}

/// An element's box as browsers draw it: the content's size in the middle, wrapped by its padding, border and
/// margin, each with its four widths, in the colours of the highlight on the page.
private struct BoxModelView: View {
    let box: BoxModel

    var body: some View {
        layer("margin", box.margin, Color(red: 246 / 255, green: 178 / 255, blue: 107 / 255)) {
            layer("border", box.border, Color(red: 255 / 255, green: 229 / 255, blue: 153 / 255)) {
                layer("padding", box.padding, Color(red: 147 / 255, green: 196 / 255, blue: 125 / 255)) {
                    Text("\(BoxModel.text(box.width)) × \(BoxModel.text(box.height))")
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color(red: 111 / 255, green: 168 / 255, blue: 220 / 255).opacity(0.55))
                }
            }
        }
        .font(.system(size: 10, design: .monospaced))
        .monospacedDigit()
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    private func layer(_ name: String, _ sides: BoxModel.Sides, _ color: Color, @ViewBuilder inside: () -> some View) -> some View {
        VStack(spacing: 2) {
            Text(BoxModel.text(sides.top))
            HStack(spacing: 6) {
                Text(BoxModel.text(sides.left))
                inside()
                Text(BoxModel.text(sides.right))
            }
            Text(BoxModel.text(sides.bottom))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(color.opacity(0.4))
        .overlay(alignment: .topLeading) {
            Text(name)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .padding(.top, 2)
        }
    }
}
