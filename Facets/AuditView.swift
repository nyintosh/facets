import SwiftUI
import WebKit

/// The Audits tab: accessibility rules the page breaks, checked by axe-core on every device shown, listed once each
/// with the devices that break them, so a rule only phones break stands out.
struct AuditView: View {
    @Environment(Facets.self) private var facets
    /// The device shown; every device when nil.
    let shown: Pane?
    let filter: String

    @State private var open: Set<String> = []

    var body: some View {
        let panes = facets.panes.filter { shown == nil || $0.id == shown?.id }
        let merged = AuditIssue.merged(facets.auditResults.filter { result in panes.contains { $0.id == result.key } })
            .filter { filter.isEmpty || $0.issue.help.localizedCaseInsensitiveContains(filter) || $0.issue.id.localizedCaseInsensitiveContains(filter) }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button("Run Audit", systemImage: "play.fill") { run(panes) }
                    .controlSize(.small)
                    .disabled(facets.url == nil || !facets.auditsRunning.isEmpty)
                if !facets.auditsRunning.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking \(facets.auditsRunning.count == 1 ? "1 device" : "\(facets.auditsRunning.count) devices")…")
                        .foregroundStyle(.secondary)
                } else if facets.auditedURL != nil {
                    Text(summary(merged.count, panes))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Accessibility rules by axe-core")
                    .foregroundStyle(.tertiary)
            }
            .font(.system(size: 11))
            .padding(.horizontal, ToolsDock.inset)
            .frame(height: 30)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(merged, id: \.issue.id) { entry in
                        row(entry.issue, counts: entry.counts, panes: panes)
                        Divider()
                    }
                }
            }
            .overlay {
                if facets.auditedURL == nil, facets.auditsRunning.isEmpty {
                    ContentUnavailableView("No Audit Yet", systemImage: "checklist", description: Text(facets.url == nil ? "Open a page, then run an audit." : "Run Audit checks this page on \(panes.count == 1 ? panes[0].device : "every device")."))
                } else if merged.isEmpty, facets.auditsRunning.isEmpty, facets.auditFailures.isEmpty {
                    ContentUnavailableView("Nothing to Fix", systemImage: "checkmark.circle", description: Text("axe-core found no broken rules. It can’t check everything; a person still should."))
                }
            }
        }
    }

    private func summary(_ count: Int, _ panes: [Pane]) -> String {
        let devices = facets.auditFailures.isEmpty ? "" : " \(facets.auditFailures.count == 1 ? "1 device" : "\(facets.auditFailures.count) devices") couldn’t be checked."
        return (count == 1 ? "1 rule broken." : "\(count) rules broken.") + devices
    }

    private func run(_ panes: [Pane]) {
        facets.auditedURL = facets.url
        facets.auditFailures = []
        for pane in panes {
            facets.auditsRunning.insert(pane.id)
            facets.audit(pane.id) { issues in
                facets.auditsRunning.remove(pane.id)
                if let issues {
                    facets.auditResults[pane.id] = issues
                } else {
                    facets.auditResults[pane.id] = nil
                    facets.auditFailures.insert(pane.id)
                }
            }
        }
    }

    /// A broken rule: how much it matters, what it is, which devices break it, and, opened, the elements.
    private func row(_ issue: AuditIssue, counts: [Pane.ID: Int], panes: [Pane]) -> some View {
        let isOpen = open.contains(issue.id)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                if isOpen {
                    open.remove(issue.id)
                } else {
                    open.insert(issue.id)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text(issue.impact.rawValue.capitalized)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(color(issue.impact).opacity(0.2)))
                        .frame(width: 70, alignment: .leading)
                    Text(issue.help)
                        .font(.system(size: 12))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    // Every device shown, the ones that break the rule with their count, the others faint.
                    ForEach(panes) { pane in
                        Text(counts[pane.id].map { "\(facets.name(of: pane)) \($0)" } ?? facets.name(of: pane))
                            .font(.system(size: 10, weight: .medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(.quaternary))
                            .opacity(counts[pane.id] == nil ? 0.35 : 1)
                            .help(counts[pane.id].map { "\($0) on \(facets.name(of: pane))" } ?? "\(facets.name(of: pane)) doesn’t break this rule")
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(issue.elements.enumerated()), id: \.offset) { _, element in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(element.target)
                                .foregroundStyle(Color(nsColor: .systemPurple))
                            Text(element.html)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            if !element.summary.isEmpty {
                                Text(element.summary)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                    }
                    if let link = URL(string: issue.helpURL) {
                        Link("About this rule", destination: link)
                            .font(.system(size: 11))
                    }
                }
                .padding(.leading, 96)
            }
        }
        .padding(.horizontal, ToolsDock.inset)
        .padding(.vertical, 6)
        .animation(Motion.quick, value: isOpen)
    }

    private func color(_ impact: AuditIssue.Impact) -> Color {
        switch impact {
        case .critical: .red
        case .serious: .orange
        case .moderate: .yellow
        case .minor: .gray
        }
    }
}

extension Facets {
    /// axe-core's source, from the app's bundle.
    private static let axe = Bundle.main.url(forResource: "axe.min", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    /// The name of the script world axe-core runs in, apart from the page's own scripts, so the page never sees it.
    private static let auditWorld = "FacetsAudit"

    /// Checks a pane's page with axe-core; `reply` gets the rules it breaks, or nil if the check couldn't run.
    func audit(_ pane: Pane.ID, reply: @escaping ([AuditIssue]?) -> Void) {
        guard let axe = Self.axe else {
            reply(nil)
            return
        }
        if let page = firefoxPages[pane] {
            // Firefox: a sandbox of its own in the page, by BiDi.
            page.evaluate(axe + "; 1", sandbox: Self.auditWorld) { _ in
                page.evaluate(AuditIssue.script, sandbox: Self.auditWorld) { value in
                    reply(AuditIssue.issues(json: value))
                }
            }
        } else if let webView = webViews[pane] {
            let world = WKContentWorld.world(name: Self.auditWorld)
            webView.evaluateJavaScript(axe + "; 1", in: nil, in: world) { _ in
                MainActor.assumeIsolated {
                    webView.callAsyncJavaScript("return await \(AuditIssue.script)", arguments: [:], in: nil, in: world) { result in
                        MainActor.assumeIsolated { reply(AuditIssue.issues(json: try? result.get())) }
                    }
                }
            }
        } else {
            // Chromium: a world of its own in the page's main frame, by the DevTools protocol.
            inspector(pane, send: "Page.getFrameTree") { [weak self] tree in
                guard let frame = ((tree?["frameTree"] as? [String: Any])?["frame"] as? [String: Any])?["id"] as? String else {
                    reply(nil)
                    return
                }
                self?.inspector(pane, send: "Page.createIsolatedWorld", params: ["frameId": frame, "worldName": Self.auditWorld]) { world in
                    guard let context = world?["executionContextId"] else {
                        reply(nil)
                        return
                    }
                    self?.inspector(pane, send: "Runtime.evaluate", params: ["expression": axe + "; 1", "contextId": context]) { _ in
                        self?.inspector(pane, send: "Runtime.evaluate", params: ["expression": AuditIssue.script, "contextId": context, "awaitPromise": true, "returnByValue": true]) { result in
                            reply(AuditIssue.issues(json: (result?["result"] as? [String: Any])?["value"]))
                        }
                    }
                }
            }
        }
    }
}
