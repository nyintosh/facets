import Foundation

/// A style changed in the Elements tab: one property for one selector, applied over the site's own on every device.
struct StyleChange: Identifiable, Equatable {
    let id = UUID()
    var selector: String
    var name: String
    var value: String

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
        var selectors: [String] = []
        for change in changes where !selectors.contains(change.selector) {
            selectors.append(change.selector)
        }
        return selectors.map { selector in
            let lines = changes.filter { $0.selector == selector }.map { "  \($0.name): \($0.value)\(important ? " !important" : "");" }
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
        return rules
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
