import SwiftUI

/// The Network tab: every request the shown device made, or every device's together, with what each cost and when it
/// ran. Selecting one shows its headers and response beside the list.
struct NetworkView: View {
    @Environment(Facets.self) private var facets
    /// The device shown; every device when nil.
    let shown: Pane?
    let filter: String
    let kind: NetworkRequest.Kind?

    @State private var selection: Row.ID?

    struct Row: Identifiable {
        let request: NetworkRequest
        let pane: Pane
        /// How many of the devices asked for this address, when not all of them did.
        let askedBy: Int?

        var id: String { "\(pane.id) \(request.id)" }
    }

    @AppStorage("networkDetailWidth") private var detailWidth = Self.usualDetailWidth
    private static let usualDetailWidth = 420.0
    private static let detailWidths = 260.0...900.0

    var body: some View {
        let rows = rows
        // The waterfall runs from the first request's start to the last one's end.
        let span = max(rows.map { $0.request.end ?? $0.request.start }.max() ?? 0, 0.001)
        HStack(spacing: 0) {
            Table(rows, selection: $selection) {
                TableColumn("Name") { row in
                    HStack(spacing: 6) {
                        Text(row.request.name)
                            .foregroundStyle(row.request.failure == nil && (row.request.status ?? 0) < 400 ? AnyShapeStyle(.primary) : AnyShapeStyle(.red))
                        Text(row.request.host)
                            .foregroundStyle(.tertiary)
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(row.request.url)
                }
                .width(min: 160, ideal: 320)
                TableColumn("Status") { row in
                    Text(Self.status(row.request))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .width(72)
                TableColumn("Type") { row in
                    Text(row.request.kind.rawValue)
                        .foregroundStyle(.secondary)
                }
                .width(72)
                TableColumn("Size") { row in
                    Text(Self.size(row.request))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(72)
                TableColumn("Time") { row in
                    Text(Self.time(row.request))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .width(64)
                if shown == nil {
                    TableColumn("Device") { row in
                        HStack(spacing: 4) {
                            Text(row.pane.device)
                            if let askedBy = row.askedBy {
                                Text("\(askedBy) of \(facets.panes.count)")
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(.orange.opacity(0.2)))
                                    .help("Only \(askedBy) of \(facets.panes.count) devices asked for this.")
                            }
                        }
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    .width(min: 120, ideal: 170)
                }
                TableColumn("Waterfall") { row in
                    GeometryReader { geometry in
                        let start = row.request.start / span
                        let length = ((row.request.end ?? span) - row.request.start) / span
                        Capsule()
                            .fill(row.request.failure == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.red))
                            .frame(width: max(geometry.size.width * length, 3), height: 6)
                            .offset(x: geometry.size.width * start, y: (geometry.size.height - 6) / 2)
                    }
                }
                .width(min: 100, ideal: 220)
            }
            .controlSize(.small)
            .overlay {
                if rows.isEmpty {
                    ContentUnavailableView("No Requests", systemImage: "arrow.up.arrow.down", description: Text(facets.url == nil ? "Open a page to see what it loads." : "Reload to see what the page loads."))
                }
            }
            if let row = rows.first(where: { $0.id == selection }) {
                SideDivider(width: $detailWidth, range: Self.detailWidths, sideLeads: false) { Self.usualDetailWidth }
                NetworkDetail(row: row) { selection = nil }
                    .frame(width: detailWidth)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(Motion.quick, value: selection == nil)
    }

    private var rows: [Row] {
        let panes = facets.panes.filter { shown == nil || $0.id == shown?.id }
        let logs = Dictionary(uniqueKeysWithValues: panes.map { ($0.id, facets.networkLogs[$0.id] ?? NetworkLog()) })
        let uneven = panes.count > 1 ? NetworkLog.uneven(logs) : [:]
        return panes
            .flatMap { pane in (logs[pane.id]?.requests ?? []).map { Row(request: $0, pane: pane, askedBy: uneven[$0.url]?.count) } }
            .filter { kind == nil || $0.request.kind == kind }
            .filter { filter.isEmpty || $0.request.url.localizedCaseInsensitiveContains(filter) }
            .sorted { $0.request.start < $1.request.start }
    }

    static func status(_ request: NetworkRequest) -> String {
        if let failure = request.failure { return failure }
        return request.status.map(String.init) ?? "Pending"
    }

    static func size(_ request: NetworkRequest) -> String {
        if request.fromCache { return "Cache" }
        return request.size.map { Int64($0).formatted(.byteCount(style: .file)) } ?? "–"
    }

    static func time(_ request: NetworkRequest) -> String {
        guard let end = request.end else { return "–" }
        let seconds = end - request.start
        return seconds < 1 ? "\(Int((seconds * 1000).rounded())) ms" : seconds.formatted(.number.precision(.fractionLength(2))) + " s"
    }
}

/// One request's details: what was asked and answered, its headers, and the response's text.
private struct NetworkDetail: View {
    @Environment(Facets.self) private var facets
    let row: NetworkView.Row
    let close: () -> Void

    @State private var showsResponse = false
    @State private var response: String?

    /// A response longer than this is cut, so a large script doesn't stall the list.
    private static let responseLimit = 200_000

    var body: some View {
        let request = row.request
        VStack(spacing: 0) {
            HStack {
                Picker("Shows", selection: $showsResponse) {
                    Text("Headers").tag(false)
                    Text("Response").tag(true)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Close")
            }
            .padding(.horizontal, ToolsDock.inset)
            .padding(.vertical, 5)
            Divider()
            ScrollView {
                if showsResponse {
                    Text(response ?? "Loading…")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(response == nil ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(ToolsDock.inset)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        fields("General", [("URL", request.url), ("Method", request.method), ("Status", "\(NetworkView.status(request)) \(request.statusText)"), ("Type", request.mimeType), ("Device", row.pane.device)])
                        fields("Response Headers", request.responseHeaders.sorted { $0.key < $1.key })
                        fields("Request Headers", request.requestHeaders.sorted { $0.key < $1.key })
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ToolsDock.inset)
                }
            }
        }
        .background(.background)
        .task(id: "\(row.id) \(showsResponse)") {
            guard showsResponse else { return }
            response = nil
            facets.inspector(row.pane.id, send: "Network.getResponseBody", params: ["requestId": request.id]) { result in
                guard let body = result?["body"] as? String else {
                    response = "The response isn't available any more."
                    return
                }
                if result?["base64Encoded"] as? Bool == true {
                    response = "Not text (\(request.mimeType))."
                } else {
                    response = body.count > Self.responseLimit ? body.prefix(Self.responseLimit) + "\n…" : body
                }
            }
        }
    }

    @ViewBuilder private func fields(_ title: String, _ values: [(String, String)]) -> some View {
        let values = values.filter { !$0.1.trimmingCharacters(in: .whitespaces).isEmpty }
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                ForEach(values, id: \.0) { name, value in
                    Text("\(Text("\(name): ").foregroundStyle(.secondary))\(value)")
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
    }
}
