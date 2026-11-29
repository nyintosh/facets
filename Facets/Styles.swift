import Foundation

/// A style changed in the Elements tab: one property for one selector, applied over the site's own on every device.
struct StyleChange: Identifiable, Equatable {
    let id = UUID()
    var selector: String
    var name: String
    /// What the page gets; for a property turned off, what it falls back to, or nothing when it wasn't the one in
    /// effect.
    var value: String
    /// For a property turned off, as Chrome DevTools' checkbox does: the value it had, shown struck through and copied
    /// as a comment.
    var turnedOff: String?

    /// Whether the change puts anything on the page.
    var applies: Bool { !value.isEmpty }

    /// A property turned off in a rule: on the page it takes `fallback`, the value the element would have without
    /// it, or nothing changes when it wasn't the one in effect (nil).
    init(selector: String, turningOff name: String, from original: String, fallback: String?) {
        self.selector = selector
        self.name = name
        self.value = fallback ?? ""
        self.turnedOff = original
    }

    /// A change from what was typed, or nil when it isn't a property and a value: the name is a CSS property's, and
    /// the value can't close the rule it goes in.
    init?(selector: String, name: String, value: String) {
        let name = name.trimmingCharacters(in: .whitespaces).lowercased()
        var value = value.trimmingCharacters(in: .whitespaces)
        if value.hasSuffix(";") {
            value = String(value.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        if value.lowercased().hasSuffix("!important") {
            value = String(value.dropLast("!important".count)).trimmingCharacters(in: .whitespaces)
        }
        guard !selector.isEmpty, !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }), !value.isEmpty, !value.contains(where: { "{};".contains($0) }) else { return nil }
        self.selector = selector
        self.name = name
        self.value = value
    }

    /// The changes as a style sheet, one rule for each selector in the order first changed. Applied to a page they
    /// are marked important, so they win over the site's rules; copied out, they read as written.
    static func css(_ changes: [StyleChange], important: Bool) -> String {
        // Applied, only what puts something on the page; copied, a property turned off reads as a comment.
        let shown = important ? changes.filter(\.applies) : changes
        var selectors: [String] = []
        for change in shown where !selectors.contains(change.selector) {
            selectors.append(change.selector)
        }
        return selectors.map { selector in
            let lines = shown.filter { $0.selector == selector }.map { change in
                if !important, let original = change.turnedOff {
                    return "  /* \(change.name): \(original); */"
                }
                return "  \(change.name): \(change.value)\(important ? " !important" : "");"
            }
            return "\(selector) {\n\(lines.joined(separator: "\n"))\n}"
        }.joined(separator: "\n\n")
    }

    /// JavaScript that puts a style sheet's text over a page's own, in a sheet the page adopts, so the page's
    /// document stays as the site serves it.
    static func script(applying css: String) -> String {
        let text = (try? JSONSerialization.data(withJSONObject: css, options: .fragmentsAllowed)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
        return """
        (css => {
          const sheet = window.__facetsStyles || (window.__facetsStyles = new CSSStyleSheet());
          sheet.replaceSync(css);
          if (!document.adoptedStyleSheets.includes(sheet)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
        })(\(text))
        """
    }
}

/// One CSS rule that applies to an element, as the Elements tab lists it.
struct StyleRule: Identifiable, Equatable {
    struct Property: Equatable {
        var name: String
        var value: String
        var important = false
    }

    /// What the element's own style attribute is listed as.
    static let elementSelector = "element.style"

    let id: Int
    /// The rule's selector; `elementSelector` for the element's own style attribute.
    var selector: String
    /// Where the rule is written: a style sheet's file name, or "user agent" for the browser's own.
    var source: String
    var properties: [Property]
    /// The rule matches an ancestor, and reaches the element only through the properties that inherit.
    var inherited = false

    /// The properties an element takes from its ancestors when it sets none of its own; custom properties do too.
    private static let inheriting: Set<String> = [
        "border-collapse", "border-spacing", "caption-side", "color", "cursor", "direction", "empty-cells", "font", "font-family",
        "font-feature-settings", "font-kerning", "font-size", "font-stretch", "font-style", "font-variant", "font-variant-numeric",
        "font-weight", "hyphens", "letter-spacing", "line-height", "list-style", "list-style-image", "list-style-position",
        "list-style-type", "orphans", "overflow-wrap", "pointer-events", "quotes", "tab-size", "text-align", "text-align-last",
        "text-indent", "text-rendering", "text-shadow", "text-transform", "visibility", "white-space", "widows", "word-break",
        "word-spacing", "writing-mode", "-webkit-font-smoothing", "-webkit-text-size-adjust",
    ]

    /// The rules for an element, the one that wins first: its style attribute, then the matched rules from the most
    /// specific to the least. Built from the results of the inspector protocol's `CSS.getInlineStylesForNode` and
    /// `CSS.getMatchedStylesForNode`, which Chromium and WebKit share; `sheet` names a style sheet from its id, for
    /// Chromium, whose rules don't carry their address.
    static func rules(inline: [String: Any]?, matched: [String: Any]?, sheet: (String) -> String?) -> [StyleRule] {
        var rules: [StyleRule] = []
        if let style = inline?["inlineStyle"] as? [String: Any] {
            let properties = properties(of: style)
            if !properties.isEmpty {
                rules.append(StyleRule(id: 0, selector: elementSelector, source: "", properties: properties))
            }
        }
        // The protocol lists matches from the least specific to the most.
        for match in (matched?["matchedCSSRules"] as? [[String: Any]] ?? []).reversed() {
            guard let rule = match["rule"] as? [String: Any], let style = rule["style"] as? [String: Any] else { continue }
            let selector = (rule["selectorList"] as? [String: Any])?["text"] as? String ?? ""
            let address = rule["sourceURL"] as? String ?? (rule["styleSheetId"] as? String).flatMap(sheet) ?? ""
            let source = rule["origin"] as? String == "user-agent" ? "user agent" : address.split(separator: "/").last.map(String.init) ?? ""
            rules.append(StyleRule(id: rules.count + 1, selector: selector, source: source, properties: properties(of: style)))
        }
        // Then what comes down from each ancestor, the nearest first: only its authors' rules, and of those only the
        // properties that inherit.
        for ancestor in matched?["inherited"] as? [[String: Any]] ?? [] {
            for match in (ancestor["matchedCSSRules"] as? [[String: Any]] ?? []).reversed() {
                guard let rule = match["rule"] as? [String: Any], rule["origin"] as? String != "user-agent", let style = rule["style"] as? [String: Any] else { continue }
                let passed = properties(of: style).filter { inheriting.contains($0.name) || $0.name.hasPrefix("--") }
                guard !passed.isEmpty else { continue }
                let selector = (rule["selectorList"] as? [String: Any])?["text"] as? String ?? ""
                let address = rule["sourceURL"] as? String ?? (rule["styleSheetId"] as? String).flatMap(sheet) ?? ""
                rules.append(StyleRule(id: rules.count + 1, selector: selector, source: address.split(separator: "/").last.map(String.init) ?? "", properties: passed, inherited: true))
            }
        }
        return rules
    }

    /// What an element's property becomes when the one in a rule is turned off: the value of the declaration that
    /// would win next among its own rules (an important one first, then the first in order), or `unset` when none
    /// sets it, so it inherits or takes its initial value. Nil when that rule's declaration isn't the one in effect.
    static func fallback(for name: String, turningOff ruleID: Int, in rules: [StyleRule]) -> String? {
        let own = rules.filter { !$0.inherited }
        func winner(_ candidates: [StyleRule]) -> (rule: StyleRule, property: Property)? {
            let setting = candidates.compactMap { rule in rule.properties.last { $0.name == name }.map { (rule, $0) } }
            return setting.first { $0.1.important } ?? setting.first
        }
        guard winner(own)?.rule.id == ruleID else { return nil }
        return winner(own.filter { $0.id != ruleID }).map { $0.property.value } ?? "unset"
    }

    /// From the result of `CSS.getComputedStyleForNode`, by name.
    static func computed(_ result: [String: Any]?) -> [Property] {
        (result?["computedStyle"] as? [[String: Any]] ?? [])
            .compactMap { property in (property["name"] as? String).map { Property(name: $0, value: property["value"] as? String ?? "") } }
            .sorted { $0.name < $1.name }
    }

    /// The properties as written. A shorthand's parts, which the engines add on their own, are left out: WebKit marks
    /// them implicit; Chromium gives them no text where the written ones have it.
    private static func properties(of style: [String: Any]) -> [Property] {
        let all = style["cssProperties"] as? [[String: Any]] ?? []
        let written = all.contains { $0["text"] != nil }
        return all.compactMap { property in
            guard let name = property["name"] as? String, property["implicit"] as? Bool != true, !written || property["text"] != nil else { return nil }
            let priority = property["priority"] as? String == "important" || property["important"] as? Bool == true
            return Property(name: name, value: property["value"] as? String ?? "", important: priority)
        }
    }
}

/// An element's box, from its computed styles: its content's size and the widths of its padding, border and margin.
struct BoxModel: Equatable {
    /// The four sides of one layer, in points.
    struct Sides: Equatable {
        var top = 0.0, right = 0.0, bottom = 0.0, left = 0.0
    }

    var width: Double?
    var height: Double?
    var padding = Sides()
    var border = Sides()
    var margin = Sides()

    /// Nil for an element with no box of its own, such as one that isn't displayed.
    init?(computed: [StyleRule.Property]) {
        let values = Dictionary(computed.map { ($0.name, $0.value) }) { first, _ in first }
        guard let display = values["display"], display != "none", display != "contents" else { return nil }
        func points(_ name: String) -> Double? {
            guard let value = values[name], value.hasSuffix("px") else { return nil }
            return Double(value.dropLast(2))
        }
        func sides(_ prefix: String, _ suffix: String = "") -> Sides {
            Sides(top: points("\(prefix)-top\(suffix)") ?? 0, right: points("\(prefix)-right\(suffix)") ?? 0, bottom: points("\(prefix)-bottom\(suffix)") ?? 0, left: points("\(prefix)-left\(suffix)") ?? 0)
        }
        // An inline element's width and height compute to "auto".
        width = points("width")
        height = points("height")
        padding = sides("padding")
        border = sides("border", "-width")
        margin = sides("margin")
        // The computed width includes padding and border when the box is sized by its border.
        if values["box-sizing"] == "border-box" {
            width = width.map { $0 - padding.left - padding.right - border.left - border.right }
            height = height.map { $0 - padding.top - padding.bottom - border.top - border.bottom }
        }
    }

    /// A length as the diagram shows it: whole where it is, otherwise to two places; a dash for none.
    static func text(_ value: Double?) -> String {
        guard let value else { return "auto" }
        return value == 0 ? "–" : value == value.rounded() ? "\(Int(value))" : value.formatted(.number.precision(.fractionLength(0...2)))
    }
}
