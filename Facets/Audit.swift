import Foundation

/// One accessibility rule a page breaks, as axe-core reports it, with the elements that break it.
struct AuditIssue: Identifiable, Equatable {
    struct Element: Equatable {
        /// A CSS selector for the element.
        var target: String
        /// The start of the element's own HTML.
        var html: String
        /// What to fix, in axe-core's words.
        var summary: String
    }

    /// How much the issue matters, the worst first.
    enum Impact: String, CaseIterable, Comparable {
        case critical, serious, moderate, minor

        static func < (first: Impact, second: Impact) -> Bool {
            allCases.firstIndex(of: first)! < allCases.firstIndex(of: second)!
        }
    }

    /// axe-core's name for the rule, such as "color-contrast".
    let id: String
    var impact: Impact
    /// The rule in a sentence.
    var help: String
    /// Where the rule is explained.
    var helpURL: String
    var elements: [Element]

    /// JavaScript, for a page that has axe-core loaded: an expression for a promise of JSON text listing the rules
    /// the page breaks.
    static let script = """
    axe.run(document, { resultTypes: ['violations'] }).then(results => JSON.stringify(results.violations.map(rule => ({
      id: rule.id, impact: rule.impact, help: rule.help, helpUrl: rule.helpUrl,
      nodes: rule.nodes.map(node => ({ target: node.target.join(' '), html: node.html.slice(0, 300), summary: node.failureSummary || '' })),
    }))))
    """

    /// From that JSON text; nil when it isn't one, which is not the same as a page with nothing to fix.
    static func issues(json: Any?) -> [AuditIssue]? {
        guard let text = json as? String, let rules = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]] else { return nil }
        return rules.compactMap { rule in
            guard let id = rule["id"] as? String else { return nil }
            let elements = (rule["nodes"] as? [[String: Any]] ?? []).map {
                Element(target: $0["target"] as? String ?? "", html: $0["html"] as? String ?? "", summary: $0["summary"] as? String ?? "")
            }
            return AuditIssue(id: id, impact: (rule["impact"] as? String).flatMap(Impact.init) ?? .minor, help: rule["help"] as? String ?? id, helpURL: rule["helpUrl"] as? String ?? "", elements: elements)
        }
    }

    /// Several devices' issues as one list, the worst first: each rule once, with how many elements break it on each
    /// device that has it. A rule only some devices break is a responsive problem.
    static func merged<Device: Hashable>(_ results: [Device: [AuditIssue]]) -> [(issue: AuditIssue, counts: [Device: Int])] {
        var merged: [String: (issue: AuditIssue, counts: [Device: Int])] = [:]
        for (device, issues) in results {
            for issue in issues {
                // The device with the most elements for a rule is the one whose elements are listed.
                var entry = merged[issue.id] ?? (issue, [:])
                if issue.elements.count > entry.issue.elements.count {
                    entry.issue = issue
                }
                entry.counts[device] = issue.elements.count
                merged[issue.id] = entry
            }
        }
        return merged.values.sorted { ($0.issue.impact, $0.issue.id) < ($1.issue.impact, $1.issue.id) }
    }
}
