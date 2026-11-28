import SwiftUI

/// The Elements tab: one device's document as an outline, and the styles of the element selected in it. Pointing at
/// a row highlights its element on the page, drawn by the engine over the page, never added to it.
struct ElementsView: View {
    @Environment(Facets.self) private var facets
    let pane: Pane
    let filter: String

    @State private var expanded: Set<Int> = []
    @State private var selection: Int?

    private static let indent: CGFloat = 14
    private static let rowHeight: CGFloat = 18
    private static let stylesWidth: CGFloat = 380
    /// Attribute values and text longer than this are cut in the outline.
    private static let textLimit = 120

    var body: some View {
        let tree = facets.domTrees[pane.id]
        HStack(spacing: 0) {
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(tree?.rows(expanded: expanded) ?? [], id: \.node.id) { row in
                        self.row(row.node, depth: row.depth)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onHover { inside in
                if !inside {
                    facets.highlight(nil, in: pane.id)
                }
            }
            .overlay {
                if tree == nil {
                    ContentUnavailableView("No Document", systemImage: "chevron.left.forwardslash.chevron.right", description: Text(facets.url == nil ? "Open a page to see its elements." : "Waiting for \(pane.device)’s page."))
                }
            }
            Divider()
            StylesView(pane: pane, node: selection.flatMap { tree?.nodes[$0] }, filter: filter)
                .frame(width: Self.stylesWidth)
        }
        // The document is asked for when the tab shows it, and again after the page loads another.
        .task(id: "\(pane.id) \(tree == nil)") {
            if tree == nil {
                expanded = []
                selection = nil
                facets.loadDocument(pane.id)
            }
        }
        .onChange(of: tree?.root) { openBody() }
        .onAppear { openBody() }
        .onDisappear { facets.highlight(nil, in: pane.id) }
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
        .onTapGesture { selection = node.id }
        .onHover { inside in
            if inside, node.type == DOMNode.element {
                facets.highlight(node.id, in: pane.id)
            }
        }
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// A node as its source reads: an element's tag with its attributes, text in quotes, a comment between its marks.
    private func label(_ node: DOMNode, open: Bool, selected: Bool) -> Text {
        func part(_ text: String, _ color: Color) -> Text {
            Text(text).foregroundStyle(selected ? .white : color)
        }
        switch node.type {
        case DOMNode.element:
            var text = part("<", .secondary) + part(node.name, Color(nsColor: .systemPurple))
            for attribute in node.attributes {
                text = text + part(" \(attribute.name)", Color(nsColor: .systemOrange))
                if !attribute.value.isEmpty {
                    text = text + part("=\"", .secondary) + part(Self.cut(attribute.value), Color(nsColor: .systemBlue)) + part("\"", .secondary)
                }
            }
            text = text + part(">", .secondary)
            // Closed, an element with children shows that it has them.
            if node.childCount > 0, !open {
                text = text + part("…", .secondary) + part("</", .secondary) + part(node.name, Color(nsColor: .systemPurple)) + part(">", .secondary)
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

/// The selected element's styles: the rules that apply to it, or every property as the engine computed it.
private struct StylesView: View {
    @Environment(Facets.self) private var facets
    let pane: Pane
    let node: DOMNode?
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
                        properties(computed)
                    } else {
                        ForEach(rules) { rule in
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
                                properties(rule.properties)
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
        .task(id: node?.id) {
            rules = []
            computed = []
            guard let node, node.type == DOMNode.element else { return }
            facets.styles(of: node.id, in: pane.id) { rules, computed in
                guard self.node?.id == node.id else { return }
                self.rules = rules
                self.computed = computed
            }
        }
    }

    private func properties(_ properties: [StyleRule.Property]) -> some View {
        let shown = properties.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) || $0.value.localizedCaseInsensitiveContains(filter) }
        return VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, property in
                (Text(property.name).foregroundStyle(Color(nsColor: .systemOrange)) + Text(": ").foregroundStyle(.secondary) + Text(property.value + (property.important ? " !important" : "")) + Text(";").foregroundStyle(.secondary))
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
    }
}
