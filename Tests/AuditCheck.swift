import Foundation

// Checks the audit results in Facets/Audit.swift. Run tools/check-audit.sh.
@main
struct AuditCheck {
    static func main() {
        let phone = AuditIssue.issues(json: #"[{"id":"color-contrast","impact":"serious","help":"Elements must meet minimum color contrast","helpUrl":"https://example.test/contrast","nodes":[{"target":".lead","html":"<p class=\"lead\">","summary":"Fix any of the following"},{"target":"footer a","html":"<a>","summary":""}]},{"id":"target-size","impact":"moderate","help":"Touch targets must be large enough","helpUrl":"","nodes":[{"target":"nav a","html":"<a>","summary":""}]}]"#)
        let laptop = AuditIssue.issues(json: #"[{"id":"color-contrast","impact":"serious","help":"Elements must meet minimum color contrast","helpUrl":"https://example.test/contrast","nodes":[{"target":".lead","html":"<p class=\"lead\">","summary":""}]},{"id":"image-alt","impact":"critical","help":"Images must have alternative text","helpUrl":"","nodes":[{"target":"img","html":"<img>","summary":""}]}]"#)
        check(phone?.count == 2 && phone?[0].elements.count == 2 && phone?[0].elements[0].target == ".lead", "rules and their elements are read")
        check(AuditIssue.issues(json: "[]") == [] && AuditIssue.issues(json: nil) == nil && AuditIssue.issues(json: "oops") == nil, "nothing to fix is not the same as no result")

        let merged = AuditIssue.merged(["phone": phone ?? [], "laptop": laptop ?? []])
        check(merged.map(\.issue.id) == ["image-alt", "color-contrast", "target-size"], "the worst first, each rule once")
        check(merged[1].counts == ["phone": 2, "laptop": 1] && merged[1].issue.elements.count == 2, "each device's count; the elements of the device with most")
        check(merged[2].counts == ["phone": 1], "a rule only one device breaks names that device")
        check(AuditIssue.Impact.critical < .minor, "impacts order from the worst")
        print("Audit checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
