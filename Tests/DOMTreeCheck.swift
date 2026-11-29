import Foundation

// Checks the document tree in Facets/DOMTree.swift and the style rules in Facets/Styles.swift. Run tools/check-dom.sh.
@main
struct DOMTreeCheck {
    static func main() {
        func element(_ id: Int, _ tag: String, _ attributes: [String] = [], count: Int = 0, children: [[String: Any]]? = nil) -> [String: Any] {
            var node: [String: Any] = ["nodeId": Double(id), "nodeType": 1.0, "nodeName": tag.uppercased(), "localName": tag, "nodeValue": "", "attributes": attributes, "childNodeCount": Double(children?.count ?? count)]
            node["children"] = children
            return node
        }
        let document: [String: Any] = ["nodeId": 1.0, "nodeType": 9.0, "nodeName": "#document", "nodeValue": "", "childNodeCount": 1.0, "children": [
            element(2, "html", ["lang", "en"], children: [element(3, "head", count: 2), element(4, "body", count: 3)]),
        ]]
        var tree = DOMTree(document: document)
        check(tree.rows(expanded: []).map(\.node.name) == ["html"], "the document's children start the outline")
        check(tree.rows(expanded: [2]).map { "\($0.depth) \($0.node.name)" } == ["0 html", "1 head", "1 body"], "expanding shows children one level in")
        check(tree.nodes[2]?.attributes == [.init(name: "lang", value: "en")], "attributes pair names with values")
        check(tree.nodes[4]?.children == nil && tree.nodes[4]?.childCount == 3, "children not sent yet are unloaded, with their count")

        tree.apply("DOM.setChildNodes", ["parentId": 4.0, "nodes": [element(5, "header"), element(6, "main", ["id", "content"], count: 1), element(7, "footer")]])
        check(tree.nodes[4]?.children == [5, 6, 7], "children arrive")
        tree.apply("DOM.childNodeInserted", ["parentNodeId": 4.0, "previousNodeId": 5.0, "node": element(8, "nav")])
        check(tree.nodes[4]?.children == [5, 8, 6, 7] && tree.nodes[4]?.childCount == 4, "a node is inserted after its previous sibling")
        tree.apply("DOM.childNodeInserted", ["parentNodeId": 4.0, "previousNodeId": 0.0, "node": element(9, "div")])
        check(tree.nodes[4]?.children?.first == 9, "with no previous sibling it goes first")
        tree.apply("DOM.childNodeInserted", ["parentNodeId": 3.0, "previousNodeId": 0.0, "node": element(10, "title")])
        check(tree.nodes[3]?.children == nil && tree.nodes[3]?.childCount == 3 && tree.nodes[10] == nil, "an unloaded parent only counts the insert")
        tree.apply("DOM.childNodeRemoved", ["parentNodeId": 4.0, "nodeId": 9.0])
        check(tree.nodes[9] == nil && tree.nodes[4]?.children == [5, 8, 6, 7], "a removed node is forgotten")

        tree.apply("DOM.attributeModified", ["nodeId": 6.0, "name": "class", "value": "wide"])
        tree.apply("DOM.attributeModified", ["nodeId": 6.0, "name": "class", "value": "narrow"])
        tree.apply("DOM.attributeRemoved", ["nodeId": 2.0, "name": "lang"])
        check(tree.nodes[6]?.attributes.map(\.value) == ["content", "narrow"] && tree.nodes[2]?.attributes.isEmpty == true, "attributes change and go")

        check(tree.selector(for: 6) == "#content", "an element with an id is found by it")
        check(tree.selector(for: 7) == "html > body:nth-child(2) > footer:nth-child(4)", "otherwise by its place under each parent")
        tree.apply("DOM.setChildNodes", ["parentId": 6.0, "nodes": [element(11, "p")]])
        check(tree.selector(for: 11) == "#content > p:nth-child(1)", "a path starts from the nearest id")
        // Styles, in Chromium's shape (no address on the rule, shorthand parts without text) and WebKit's (implicit parts).
        let matched: [String: Any] = ["matchedCSSRules": [
            ["rule": ["origin": "user-agent", "selectorList": ["text": "p"], "style": ["cssProperties": [["name": "display", "value": "block"]]]]],
            ["rule": ["origin": "regular", "styleSheetId": "s1", "selectorList": ["text": ".lead"], "style": ["cssProperties": [
                ["name": "margin", "value": "0 auto", "text": "margin: 0 auto;"], ["name": "margin-top", "value": "0"], ["name": "color", "value": "red", "text": "color: red !important;", "important": true],
            ]]]],
            ["rule": ["origin": "author", "sourceURL": "https://shop.test/css/site.css", "selectorList": ["text": "#intro"], "style": ["cssProperties": [
                ["name": "padding", "value": "4px", "text": "padding: 4px;"], ["name": "padding-left", "value": "4px", "implicit": true, "text": ""],
            ]]]],
        ]]
        let inline: [String: Any] = ["inlineStyle": ["cssProperties": [["name": "width", "value": "10px", "text": "width: 10px;"]]]]
        let rules = StyleRule.rules(inline: inline, matched: matched) { $0 == "s1" ? "https://shop.test/app.css?v=3" : nil }
        check(rules.map(\.selector) == ["element.style", "#intro", ".lead", "p"], "the element's own style first, then the most specific rule")
        check(rules.map(\.source) == ["", "site.css", "app.css?v=3", "user agent"], "each rule names where it's written")
        check(rules[1].properties.map(\.name) == ["padding"] && rules[2].properties.map(\.name) == ["margin", "color"], "a shorthand's parts are left out")
        check(rules[2].properties[1].important && rules[3].properties.map(\.name) == ["display"], "important is kept; the browser's own rules show all they have")
        check(StyleRule.computed(["computedStyle": [["name": "width", "value": "10px"], ["name": "color", "value": "red"]]]).map(\.name) == ["color", "width"], "computed styles are listed by name")
        // Inherited rules: only authors' rules, only the properties that inherit, the nearest ancestor first.
        let withAncestors: [String: Any] = ["matchedCSSRules": [], "inherited": [
            ["matchedCSSRules": [
                ["rule": ["origin": "user-agent", "selectorList": ["text": "div"], "style": ["cssProperties": [["name": "color", "value": "black"]]]]],
                ["rule": ["origin": "regular", "selectorList": ["text": ".card"], "style": ["cssProperties": [["name": "color", "value": "navy", "text": "color: navy;"], ["name": "padding", "value": "8px", "text": "padding: 8px;"], ["name": "--gap", "value": "4px", "text": "--gap: 4px;"]]]]],
            ]],
            ["matchedCSSRules": [["rule": ["origin": "regular", "selectorList": ["text": "body"], "style": ["cssProperties": [["name": "margin", "value": "0", "text": "margin: 0;"]]]]]]],
            ["matchedCSSRules": [["rule": ["origin": "regular", "selectorList": ["text": "html"], "style": ["cssProperties": [["name": "font-family", "value": "system-ui", "text": "font-family: system-ui;"]]]]]]],
        ]]
        let inherited = StyleRule.rules(inline: nil, matched: withAncestors) { _ in nil }
        check(inherited.map(\.selector) == [".card", "html"] && inherited.allSatisfy(\.inherited), "ancestors' rules with something to pass on, nearest first")
        check(inherited[0].properties.map(\.name) == ["color", "--gap"], "only what inherits comes down: not padding")

        // The box model, from computed styles.
        let box = BoxModel(computed: [("display", "block"), ("box-sizing", "border-box"), ("width", "300px"), ("height", "120.5px"), ("padding-top", "10px"), ("padding-right", "20px"), ("padding-bottom", "10px"), ("padding-left", "20px"), ("border-top-width", "1px"), ("border-right-width", "1px"), ("border-bottom-width", "1px"), ("border-left-width", "1px"), ("margin-top", "0px"), ("margin-left", "auto")].map { StyleRule.Property(name: $0.0, value: $0.1) })
        check(box?.width == 258 && box?.height == 98.5, "the content's size, without padding and border when the box is sized by its border")
        check(box?.padding == .init(top: 10, right: 20, bottom: 10, left: 20) && box?.border.top == 1 && box?.margin.left == 0, "each layer's sides; auto counts as none")
        check(BoxModel(computed: [StyleRule.Property(name: "display", value: "none")]) == nil, "an element that isn't displayed has no box")
        check(BoxModel.text(258) == "258" && BoxModel.text(98.5) == "98.5" && BoxModel.text(0) == "–" && BoxModel.text(nil) == "auto", "lengths read plainly")

        // Changes made in the Elements tab.
        let changes = [
            StyleChange(selector: ".lead", name: " Color ", value: "blue !important;"),
            StyleChange(selector: "#intro", name: "padding", value: "8px"),
            StyleChange(selector: ".lead", name: "margin-top", value: "2px"),
        ].compactMap { $0 }
        check(changes.count == 3 && changes[0].name == "color" && changes[0].value == "blue", "what's typed is tidied")
        check(StyleChange(selector: "p", name: "color", value: "red } body { display: none") == nil, "a value can't close its rule")
        check(StyleChange(selector: "p", name: "co lor", value: "red") == nil && StyleChange(selector: "p", name: "color", value: " ") == nil, "a change needs a property and a value")
        check(StyleChange.css(changes, important: false) == ".lead {\n  color: blue;\n  margin-top: 2px;\n}\n\n#intro {\n  padding: 8px;\n}", "changes group by selector, as written")
        check(StyleChange.css(changes, important: true).contains("color: blue !important;"), "applied, they win over the site's rules")
        let off = [StyleChange(selector: "h1", turningOff: "color", from: "red", fallback: "black"), StyleChange(selector: "p", turningOff: "margin", from: "0", fallback: nil)]
        check(StyleChange.css(off, important: true) == "h1 {\n  color: black !important;\n}", "a property turned off gives the page its fallback, and nothing when it wasn't in effect")
        let cascade = [
            StyleRule(id: 0, selector: StyleRule.elementSelector, source: "", properties: [.init(name: "margin", value: "4px")]),
            StyleRule(id: 1, selector: "h1.lead", source: "site.css", properties: [.init(name: "color", value: "red")]),
            StyleRule(id: 2, selector: "h1", source: "site.css", properties: [.init(name: "color", value: "blue"), .init(name: "margin", value: "0")]),
            StyleRule(id: 3, selector: "h1", source: "user agent", properties: [.init(name: "font-weight", value: "bold"), .init(name: "margin", value: "0.67em", important: true)]),
        ]
        check(StyleRule.fallback(for: "color", turningOff: 1, in: cascade) == "blue", "turning off the winning declaration falls back to the next rule's")
        check(StyleRule.fallback(for: "color", turningOff: 2, in: cascade) == nil, "a declaration another rule overrides changes nothing")
        check(StyleRule.fallback(for: "font-weight", turningOff: 3, in: cascade) == "unset", "with no other declaration the property is unset")
        check(StyleRule.fallback(for: "margin", turningOff: 0, in: cascade) == nil && StyleRule.fallback(for: "margin", turningOff: 3, in: cascade) == "4px", "an important declaration wins over the order")
        check(StyleChange.css(off, important: false) == "h1 {\n  /* color: red; */\n}\n\np {\n  /* margin: 0; */\n}", "copied, properties turned off are comments")
        check(StyleChange.script(applying: "p { content: \"x\"; }").contains(#"("p { content: \"x\"; }")"#), "the sheet's text is quoted for the script")
        print("DOM tree checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
