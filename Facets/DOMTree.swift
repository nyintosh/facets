import Foundation

/// One node of a page's document, as its engine's inspector reports it.
struct DOMNode: Identifiable, Equatable {
    struct Attribute: Equatable {
        var name: String
        var value: String
    }

    /// The inspector's id for the node; it changes when the page loads again.
    let id: Int
    var parent: Int?
    /// The DOM's node type: 1 an element, 3 text, 8 a comment, 9 the document, 10 the doctype.
    var type: Int
    /// An element's tag in lower case; otherwise the DOM's name for the node, such as `#text`.
    var name: String
    /// A text node's or comment's text.
    var value: String
    var attributes: [Attribute]
    var childCount: Int
    /// The children's ids once the inspector has sent them; nil until then.
    var children: [Int]?

    static let element = 1
    static let text = 3
    static let comment = 8
    static let document = 9
    static let doctype = 10
}

/// A pane's document, kept current from the inspector protocol's DOM events, which Chromium and WebKit share.
struct DOMTree: Equatable {
    private(set) var root: Int?
    private(set) var nodes: [Int: DOMNode] = [:]

    /// From the result of `DOM.getDocument`.
    init(document: [String: Any]) {
        root = add(document, parent: nil)
    }

    mutating func apply(_ method: String, _ params: [String: Any]) {
        switch method {
        case "DOM.setChildNodes":
            guard let parent = Self.id(params["parentId"]), nodes[parent] != nil, let children = params["nodes"] as? [[String: Any]] else { return }
            (nodes[parent]?.children ?? []).forEach { remove($0) }
            let ids = children.compactMap { add($0, parent: parent) }
            nodes[parent]?.children = ids
            nodes[parent]?.childCount = children.count
        case "DOM.childNodeInserted":
            guard let parent = Self.id(params["parentNodeId"]), nodes[parent] != nil, let node = params["node"] as? [String: Any] else { return }
            nodes[parent]?.childCount += 1
            // Children not asked for yet stay unloaded; the count is all that changes.
            guard let siblings = nodes[parent]?.children, let id = add(node, parent: parent) else { return }
            let previous = Self.id(params["previousNodeId"]).flatMap { siblings.firstIndex(of: $0) }
            nodes[parent]?.children?.insert(id, at: previous.map { $0 + 1 } ?? 0)
        case "DOM.childNodeRemoved":
            guard let parent = Self.id(params["parentNodeId"]), nodes[parent] != nil, let id = Self.id(params["nodeId"]) else { return }
            nodes[parent]?.childCount -= 1
            nodes[parent]?.children?.removeAll { $0 == id }
            remove(id)
        case "DOM.childNodeCountUpdated":
            guard let id = Self.id(params["nodeId"]), let count = Self.id(params["childNodeCount"]) else { return }
            nodes[id]?.childCount = count
        case "DOM.attributeModified":
            guard let id = Self.id(params["nodeId"]), let name = params["name"] as? String, let value = params["value"] as? String else { return }
            if let index = nodes[id]?.attributes.firstIndex(where: { $0.name == name }) {
                nodes[id]?.attributes[index].value = value
            } else {
                nodes[id]?.attributes.append(.init(name: name, value: value))
            }
        case "DOM.attributeRemoved":
            guard let id = Self.id(params["nodeId"]), let name = params["name"] as? String else { return }
            nodes[id]?.attributes.removeAll { $0.name == name }
        case "DOM.characterDataModified":
            guard let id = Self.id(params["nodeId"]), let text = params["characterData"] as? String else { return }
            nodes[id]?.value = text
        default:
            break
        }
    }

    /// The rows an outline of the document shows: each node under an expanded parent, with how deep it sits.
    func rows(expanded: Set<Int>) -> [(node: DOMNode, depth: Int)] {
        var rows: [(DOMNode, Int)] = []
        func visit(_ id: Int, _ depth: Int) {
            guard let node = nodes[id] else { return }
            // The document itself isn't a row; its children start the outline.
            if node.type != DOMNode.document {
                rows.append((node, depth))
            }
            guard node.type == DOMNode.document || expanded.contains(id) else { return }
            node.children?.forEach { visit($0, node.type == DOMNode.document ? depth : depth + 1) }
        }
        if let root {
            visit(root, 0)
        }
        return rows
    }

    /// A CSS selector that finds this element in the same document on another device: its tags from the root, each
    /// with its place among its siblings, or shorter from the nearest element with an id.
    func selector(for id: Int) -> String? {
        guard let node = nodes[id], node.type == DOMNode.element else { return nil }
        if let name = node.attributes.first(where: { $0.name == "id" })?.value, !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }), name.first?.isNumber == false {
            return "#\(name)"
        }
        guard let parent = node.parent.flatMap({ nodes[$0] }), parent.type == DOMNode.element, let above = selector(for: parent.id) else {
            return node.name
        }
        let elements = (parent.children ?? []).compactMap { nodes[$0] }.filter { $0.type == DOMNode.element }
        let place = (elements.firstIndex { $0.id == id } ?? 0) + 1
        return "\(above) > \(node.name):nth-child(\(place))"
    }

    private mutating func add(_ node: [String: Any], parent: Int?) -> Int? {
        guard let id = Self.id(node["nodeId"]) else { return nil }
        let type = Self.id(node["nodeType"]) ?? 0
        let name = type == DOMNode.element ? (node["localName"] as? String ?? node["nodeName"] as? String ?? "").lowercased() : node["nodeName"] as? String ?? ""
        // Attributes come as one list: a name, then its value.
        let flat = node["attributes"] as? [String] ?? []
        let attributes = stride(from: 0, to: flat.count - 1, by: 2).map { DOMNode.Attribute(name: flat[$0], value: flat[$0 + 1]) }
        let children = node["children"] as? [[String: Any]]
        nodes[id] = DOMNode(id: id, parent: parent, type: type, name: name, value: node["nodeValue"] as? String ?? "", attributes: attributes, childCount: Self.id(node["childNodeCount"]) ?? children?.count ?? 0, children: nil)
        let ids = children?.compactMap { add($0, parent: id) }
        nodes[id]?.children = ids
        return id
    }

    private mutating func remove(_ id: Int) {
        let children = nodes.removeValue(forKey: id)?.children ?? []
        children.forEach { remove($0) }
    }

    /// Numbers arrive from JSON as doubles.
    private static func id(_ value: Any?) -> Int? {
        (value as? Int) ?? (value as? Double).map(Int.init)
    }
}
