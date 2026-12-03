import SwiftUI
import WebKit

/// The Network tab: every request the shown device made, or every device's together, with what each cost and when it
/// ran. Selecting one shows its headers and response beside the list.
struct NetworkView: View {
    @Environment(Facets.self) private var facets
    /// Whether the side panel goes under the rest, the tools being taller than wide.
    @Environment(\.toolsStacked) private var stacked
    /// The device shown; every device when nil.
    let shown: Pane?
    let filter: String
    let kind: NetworkRequest.Kind?

    /// The request selected, kept in the window's state so it outlives switching tabs.
    private var selection: Row.ID? {
        get { facets.networkSelection }
        nonmutating set { facets.networkSelection = newValue }
    }
    /// The column the list is sorted by: when each request started, at first, as Chrome DevTools has it.
    @State private var sortOrder = [KeyPathComparator(\Row.request.start)]

    nonisolated struct Row: Identifiable, Sendable {
        let request: NetworkRequest
        let pane: Pane
        /// How many of the devices asked for this address, when not all of them did.
        let askedBy: Int?

        var id: String { "\(pane.id) \(request.id)" }

        // What the columns sort by; a request still waiting sorts first.
        var status: Int { request.status ?? -1 }
        var kind: String { request.kind.rawValue }
        var size: Int { request.size ?? -1 }
        var duration: Double { request.end.map { $0 - request.start } ?? -1 }
        var device: String { pane.device }
    }

    @AppStorage("networkDetailWidth") private var detailWidth = Self.usualDetailWidth
    private static let usualDetailWidth = 420.0
    private static let detailWidths = 260.0...900.0

    var body: some View {
        let rows = rows
        // The waterfall runs from the first request's start to the last one's end.
        let span = max(rows.map { $0.request.end ?? $0.request.start }.max() ?? 0, 0.001)
        (stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
            VStack(spacing: 0) {
                Table(rows, selection: Binding { selection } set: { selection = $0 }, sortOrder: $sortOrder) {
                    TableColumn("Name", value: \.request.name) { row in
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
                    TableColumn("Status", value: \.status) { row in
                        Text(Self.status(row.request))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .width(72)
                    TableColumn("Type", value: \.kind) { row in
                        Text(row.request.kind.rawValue)
                            .foregroundStyle(.secondary)
                    }
                    .width(72)
                    TableColumn("Size", value: \.size) { row in
                        Text(Self.size(row.request))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(72)
                    TableColumn("Time", value: \.duration) { row in
                        Text(Self.time(row.request))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    .width(64)
                    if shown == nil {
                        TableColumn("Device", value: \.device) { row in
                            HStack(spacing: 4) {
                                Text(facets.name(of: row.pane))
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
                    TableColumn("Waterfall", value: \.request.start) { row in
                        WaterfallBar(start: row.request.start, end: row.request.end, span: span, failed: row.request.failure != nil)
                    }
                    .width(min: 100, ideal: 220)
                }
                .controlSize(.small)
                // A request's own actions, as Chrome DevTools has them on a right-click.
                .contextMenu(forSelectionType: Row.ID.self) { ids in
                    if let row = rows.first(where: { ids.contains($0.id) }), ids.count == 1 {
                        Button("Copy URL") { Self.copy(row.request.url) }
                        Button("Copy as cURL") { Self.copy(row.request.curl) }
                        Button("Copy Response") {
                            facets.inspector(row.pane.id, send: "Network.getResponseBody", params: ["requestId": row.request.id]) { result in
                                if let body = result?["body"] as? String, result?["base64Encoded"] as? Bool != true {
                                    Self.copy(body)
                                } else {
                                    facets.notice = "The response isn’t available to copy."
                                }
                            }
                        }
                        Divider()
                        Button("Open in Default Browser") {
                            if let url = URL(string: row.request.url) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
                .overlay {
                    if rows.isEmpty {
                        ContentUnavailableView("No Requests", systemImage: "arrow.up.arrow.down", description: Text(facets.url == nil ? "Open a page to see what it loads." : "Reload to see what the page loads."))
                    }
                }
                Divider()
                summary(rows)
            }
            if let row = rows.first(where: { $0.id == selection }) {
                if stacked {
                    Divider()
                } else {
                    SideDivider(width: $detailWidth, range: Self.detailWidths, sideLeads: false) { Self.usualDetailWidth }
                }
                NetworkDetail(row: row) { selection = nil }
                    .frame(width: stacked ? nil : detailWidth)
                    .transition(.move(edge: stacked ? .bottom : .trailing).combined(with: .opacity))
            }
        }
        .animation(Motion.quick, value: selection == nil)
    }

    /// The line under the list, as Chrome DevTools has it: how many requests show of how many, what they
    /// transferred, and when the last one finished.
    private func summary(_ rows: [Row]) -> some View {
        let all = facets.panes.filter { shown == nil || $0.id == shown?.id }.reduce(0) { $0 + (facets.networkLogs[$1.id]?.requests.count ?? 0) }
        let transferred = rows.reduce(0) { $0 + ($1.request.fromCache ? 0 : $1.request.size ?? 0) }
        let finish = rows.compactMap(\.request.end).max()
        return HStack(spacing: 14) {
            Text(rows.count == all ? "\(all) \(all == 1 ? "request" : "requests")" : "\(rows.count) / \(all) requests")
            Text("\(Int64(transferred).formatted(.byteCount(style: .file))) transferred")
            if let finish {
                Text("Finish: \(PageTimings.text(finish * 1000, .milliseconds))")
            }
            Spacer()
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(.horizontal, ToolsDock.inset)
        .frame(height: 22)
    }

    private var rows: [Row] {
        let panes = facets.panes.filter { shown == nil || $0.id == shown?.id }
        let logs = Dictionary(uniqueKeysWithValues: panes.map { ($0.id, facets.networkLogs[$0.id] ?? NetworkLog()) })
        let uneven = panes.count > 1 ? NetworkLog.uneven(logs) : [:]
        return panes
            .flatMap { pane in (logs[pane.id]?.requests ?? []).map { Row(request: $0, pane: pane, askedBy: uneven[$0.url]?.count) } }
            .filter { kind == nil || $0.request.kind == kind }
            .filter { filter.isEmpty || $0.request.url.localizedCaseInsensitiveContains(filter) }
            .sorted(using: sortOrder)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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

    @State private var tab = Tab.headers
    @State private var content: Content?
    /// The response as code, coloured and, when pretty-printed, one statement to a line; worked out off the main
    /// thread.
    @State private var code: SourceText?
    @State private var pretty = true
    /// The General, Response Headers and Request Headers sections that are shut.
    @State private var shut: Set<String> = []

    /// What the panel shows, as Chrome DevTools has it; Payload and Cookies only for a request that has some.
    enum Tab: String, CaseIterable, Identifiable {
        case headers = "Headers"
        case payload = "Payload"
        case preview = "Preview"
        case response = "Response"
        case timing = "Timing"
        case cookies = "Cookies"

        var id: Self { self }
    }

    /// The response as read: its text, its bytes, or why there is none.
    enum Content {
        case text(String)
        case data(Data)
        case unavailable(String)
    }

    /// A response longer than this is cut, so a large script doesn't stall the panel.
    private static let responseLimit = 200_000
    private static let nameWidth: CGFloat = 150
    private static let barWidth: CGFloat = 160

    var body: some View {
        let request = row.request
        let tabs = Tab.allCases.filter { tab in
            switch tab {
            case .payload: !request.query.isEmpty || request.requestBody?.isEmpty == false
            case .cookies: !request.sentCookies.isEmpty || !request.setCookies.isEmpty
            default: true
            }
        }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconTarget(20))
                    .buttonStyle(.borderless)
                    .help("Close")
                Picker("Shows", selection: $tab) {
                    ForEach(tabs) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 0)
                if tab == .response, case .text = content, isCode(request) {
                    Toggle(isOn: $pretty) {
                        Label("Pretty Print", systemImage: "curlybraces")
                    }
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
                    .help(pretty ? "Show the Response as Sent" : "Pretty Print")
                }
            }
            .controlSize(.small)
            .padding(.horizontal, ToolsDock.inset)
            .padding(.vertical, 5)
            Divider()
            switch tabs.contains(tab) ? tab : .headers {
            case .headers: headers(request)
            case .payload: payload(request)
            case .preview: preview(request)
            case .response: response(request)
            case .timing: timing(request)
            case .cookies: cookies(request)
            }
        }
        .background(.background)
        .task(id: row.id) { load(request) }
        .task(id: "\(row.id) \(pretty) \(textLength)") {
            code = nil
            guard case .text(let text) = content else { return }
            let tidy = pretty && isCode(request)
            let styles = request.mimeType == "text/css"
            code = await Task.detached { SourceText(text, tidied: tidy, styles: styles) }.value
        }
    }

    /// Changes when the response text arrives, so the code is worked out again.
    private var textLength: Int {
        if case .text(let text) = content { text.count } else { -1 }
    }

    // MARK: - Headers

    private func headers(_ request: NetworkRequest) -> some View {
        let status = request.failure ?? request.status.map { "\($0) \(request.statusText.isEmpty ? HTTPURLResponse.localizedString(forStatusCode: $0).capitalized : request.statusText)" } ?? "Pending"
        let general: [(name: String, value: String)] = [
            ("Request URL", request.url),
            ("Request Method", request.method),
            ("Status Code", status),
            ("Type", [request.kind.rawValue, request.mimeType].filter { !$0.isEmpty }.joined(separator: ", ")),
            ("Size", NetworkView.size(request)),
            ("Device", facets.name(of: row.pane)),
        ]
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                section("General", general, dot: Self.statusColor(request))
                section("Response Headers", Self.sorted(request.responseHeaders))
                section("Request Headers", Self.sorted(request.requestHeaders))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ToolsDock.inset)
        }
    }

    private static func statusColor(_ request: NetworkRequest) -> Color {
        guard request.failure == nil, let status = request.status else { return request.failure == nil ? .secondary : .red }
        switch status {
        case ..<300: return .green
        case ..<400: return .orange
        default: return .red
        }
    }

    private static func sorted(_ headers: [String: String]) -> [(name: String, value: String)] {
        headers.sorted { $0.key.lowercased() < $1.key.lowercased() }.map { ($0.key, $0.value) }
    }

    /// A section that opens and shuts, its names in a column on the right edge and their values beside them. The
    /// General section marks its status with a coloured dot, as Chrome DevTools does.
    @ViewBuilder private func section(_ title: String, _ values: [(name: String, value: String)], dot: Color? = nil) -> some View {
        let values = values.filter { !$0.value.isEmpty && $0.value != "–" }
        if !values.isEmpty {
            DisclosureGroup(isExpanded: Binding { !shut.contains(title) } set: { open in
                if open {
                    shut.remove(title)
                } else {
                    shut.insert(title)
                }
            }) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 3) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, field in
                        GridRow {
                            Text(field.name)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: Self.nameWidth, alignment: .trailing)
                                .gridColumnAlignment(.trailing)
                                .help(field.name)
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                if let dot, field.name == "Status Code" {
                                    Circle()
                                        .fill(dot)
                                        .frame(width: 7, height: 7)
                                }
                                Text(field.value)
                                    .textSelection(.enabled)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .font(.system(size: 11, design: .monospaced))
                .padding(.top, 4)
            } label: {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
        }
    }

    // MARK: - Payload

    private func payload(_ request: NetworkRequest) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                section("Query String Parameters", request.query)
                if let body = request.requestBody, !body.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.isJSON(text: body) ? "Request Payload" : "Form Data")
                            .font(.system(size: 11, weight: .semibold))
                        // JSON reads best as a tree; a form as its fields; anything else as it was sent.
                        if let json = JSONValue(body) {
                            JSONTree(value: json)
                        } else if let fields = URLComponents(string: "?" + body)?.queryItems, !fields.isEmpty, !body.contains("\n") {
                            section("Form Fields", fields.map { ($0.name, $0.value ?? "") })
                        } else {
                            Text(body)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ToolsDock.inset)
        }
    }

    // MARK: - Preview and Response

    /// The response as the browser would show it: JSON as a tree, an image, a font's letters, a page rendered without
    /// its scripts; other text as code.
    @ViewBuilder private func preview(_ request: NetworkRequest) -> some View {
        switch content {
        case nil:
            loading
        case .unavailable(let why):
            message(why)
        case .data(let data):
            if let image = NSImage(data: data), request.mimeType.hasPrefix("image/") || request.kind == .image {
                ScrollView {
                    VStack(spacing: 8) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: min(image.size.width, 600), maxHeight: min(image.size.height, 600))
                            .background(.quaternary)
                        // The image's own pixels, which its size in points can halve.
                        let pixels = image.representations.first.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image.size
                        Text("\(Int(pixels.width)) × \(Int(pixels.height)) · \(Int64(data.count).formatted(.byteCount(style: .file))) · \(request.mimeType)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(ToolsDock.inset)
                }
            } else if let font = Self.font(data) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(font.familyName ?? font.fontName)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text("Aa Bb Cc 0123")
                        .font(Font(NSFont(descriptor: font.fontDescriptor, size: 32) ?? font))
                    Text("The quick brown fox jumps over the lazy dog.")
                        .font(Font(NSFont(descriptor: font.fontDescriptor, size: 15) ?? font))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(ToolsDock.inset)
            } else {
                message("Binary data, \(Int64(data.count).formatted(.byteCount(style: .file))), \(request.mimeType.isEmpty ? "of no stated type" : request.mimeType).")
            }
        case .text(let text):
            if text.isEmpty {
                message("The response is empty.")
            } else if Self.isJSON(request), let json = JSONValue(text) {
                ScrollView([.vertical, .horizontal]) {
                    JSONTree(value: json)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(ToolsDock.inset)
                }
            } else if request.mimeType.contains("html"), let address = URL(string: request.url) {
                PagePreview(html: text, address: address)
            } else {
                response(request)
            }
        }
    }

    /// The response's text with its line numbers, coloured, pretty-printed when it's code and the toggle is on.
    @ViewBuilder private func response(_ request: NetworkRequest) -> some View {
        switch content {
        case nil:
            loading
        case .unavailable(let why):
            message(why)
        case .data(let data):
            message("This response is binary data (\(Int64(data.count).formatted(.byteCount(style: .file)))); see Preview.")
        case .text(let text):
            if text.isEmpty {
                message("The response is empty.")
            } else if let code {
                CodeLines(text: code)
            } else {
                loading
            }
        }
    }

    private var loading: some View {
        ProgressView()
            .controlSize(.small)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// A response pretty-printing suits: script, styles or JSON, not markup or plain text.
    private func isCode(_ request: NetworkRequest) -> Bool {
        let type = request.mimeType
        return Self.isJSON(request) || type.contains("javascript") || type.contains("ecmascript") || type == "text/css"
    }

    private static func isJSON(_ request: NetworkRequest) -> Bool {
        request.mimeType.contains("json")
    }

    private static func isJSON(text: String) -> Bool {
        JSONValue(text) != nil
    }

    /// A font's bytes as a font to draw with, or nil if they aren't one.
    private static func font(_ data: Data) -> NSFont? {
        guard let descriptor = CTFontManagerCreateFontDescriptorFromData(data as CFData) else { return nil }
        return NSFont(descriptor: descriptor as NSFontDescriptor, size: 15)
    }

    private func load(_ request: NetworkRequest) {
        content = nil
        if let failure = request.failure {
            content = .unavailable("The request failed: \(failure).")
            return
        }
        facets.inspector(row.pane.id, send: "Network.getResponseBody", params: ["requestId": request.id]) { result in
            guard let body = result?["body"] as? String else {
                content = .unavailable(request.status.map { (300..<400).contains($0) } == true ? "A redirect has no response body." : "The response isn’t available any more. Reload the page to see it.")
                return
            }
            if result?["base64Encoded"] as? Bool == true {
                content = Data(base64Encoded: body).map { .data($0) } ?? .unavailable("The response couldn’t be read.")
            } else {
                content = .text(body.count > Self.responseLimit ? body.prefix(Self.responseLimit) + "\n…" : body)
            }
        }
    }

    // MARK: - Timing

    /// Each part of the request as a bar on one shared scale, in the order they happened, named as Chrome DevTools
    /// names them.
    private func timing(_ request: NetworkRequest) -> some View {
        let download = request.responded.flatMap { responded in request.end.map { max($0 - responded, 0) * 1000 } }
        let parts: [(name: String, ms: Double?, color: Color)] = [
            ("Queueing", request.timing?.queued, .gray),
            ("DNS Lookup", request.timing?.dns, .teal),
            ("Initial connection", request.timing?.connect, .orange),
            ("SSL", request.timing?.tls, .purple),
            ("Waiting for server response", request.timing?.waiting, .green),
            ("Content Download", download, .blue),
        ]
        let shown = parts.compactMap { part in part.ms.map { (part.name, $0, part.color) } }
        let total = request.end.map { max($0 - request.start, 0) * 1000 } ?? shown.reduce(0) { $0 + $1.1 }
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if shown.isEmpty {
                    message(request.end == nil ? "The request hasn’t finished." : "No timing was reported for this request.")
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                        // Each bar starts where the one before it ended.
                        ForEach(Array(shown.enumerated()), id: \.offset) { index, part in
                            let before = shown[..<index].reduce(0) { $0 + $1.1 }
                            GridRow {
                                Text(part.0)
                                    .foregroundStyle(.secondary)
                                    .gridColumnAlignment(.trailing)
                                Capsule()
                                    .fill(part.2)
                                    .frame(width: max(Self.barWidth * part.1 / max(total, 0.001), 2), height: 6)
                                    .offset(x: Self.barWidth * before / max(total, 0.001))
                                    .frame(width: Self.barWidth, alignment: .leading)
                                Text(PageTimings.text(part.1, .milliseconds))
                                    .monospacedDigit()
                                    .gridColumnAlignment(.trailing)
                            }
                        }
                        Divider()
                            .gridCellColumns(3)
                        GridRow {
                            Text("Total")
                                .fontWeight(.semibold)
                            Color.clear
                                .frame(width: Self.barWidth, height: 1)
                            Text(PageTimings.text(total, .milliseconds))
                                .monospacedDigit()
                                .fontWeight(.semibold)
                        }
                    }
                    .font(.system(size: 11))
                    if request.timing == nil, request.fromCache {
                        Text("Served from the cache, so there was no connection to time.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ToolsDock.inset)
        }
    }

    // MARK: - Cookies

    private func cookies(_ request: NetworkRequest) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                section("Request Cookies", request.sentCookies.map { ($0.name, $0.value) })
                section("Response Cookies", request.setCookies.map { ($0.name, $0.attributes.isEmpty ? $0.value : "\($0.value)  (\($0.attributes))") })
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ToolsDock.inset)
        }
    }
}

/// JSON as an outline, as Chrome DevTools previews it: objects and arrays open and shut, each value coloured by its
/// kind.
private struct JSONTree: View {
    let value: JSONValue
    var name: String?
    /// The outermost object or array starts open, as in Chrome DevTools; the ones inside start shut.
    @State private var open: Bool

    init(value: JSONValue, name: String? = nil) {
        self.value = value
        self.name = name
        _open = State(initialValue: name == nil)
    }

    var body: some View {
        Group {
            switch value {
            case .object(let members):
                DisclosureGroup(isExpanded: $open) {
                    ForEach(Array(members.enumerated()), id: \.offset) { _, member in
                        JSONTree(value: member.value, name: member.key)
                    }
                } label: {
                    label(Text("{…} \(members.count) \(members.count == 1 ? "key" : "keys")").foregroundStyle(.secondary))
                }
            case .array(let array):
                DisclosureGroup(isExpanded: $open) {
                    ForEach(Array(array.enumerated()), id: \.offset) { index, item in
                        JSONTree(value: item, name: "\(index)")
                    }
                } label: {
                    label(Text("Array(\(array.count))").foregroundStyle(.secondary))
                }
            default:
                // A disclosure group centres what it holds; a plain value sits under its siblings' names.
                label(Self.leaf(value))
                    .padding(.leading, 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 11, design: .monospaced))
    }

    private func label(_ value: Text) -> some View {
        Text("\(name.map { Text("\($0): ").foregroundStyle(Color(nsColor: .systemPurple)) } ?? Text(""))\(value)")
            .textSelection(.enabled)
    }

    /// A plain value in the colour its kind has in code: text red, numbers and truth values blue, null grey.
    private static func leaf(_ value: JSONValue) -> Text {
        switch value {
        case .string(let text): Text("\"\(text)\"").foregroundStyle(SourceText.Kind.string.color)
        case .number(let number): Text(number).foregroundStyle(SourceText.Kind.number.color)
        case .bool(let truth): Text(truth ? "true" : "false").foregroundStyle(SourceText.Kind.number.color)
        default: Text("null").foregroundStyle(.secondary)
        }
    }
}

/// A page's HTML rendered as Chrome DevTools previews it: with its images and styles, but none of its scripts.
private struct PagePreview: NSViewRepresentable {
    let html: String
    let address: URL

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.loadHTMLString(html, baseURL: address)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}

/// Code with its line numbers, coloured, read only.
private struct CodeLines: View {
    let text: SourceText

    /// A line longer than this is cut; a minified file is one very long line.
    private static let lineLimit = 2_000

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(text.lines.enumerated()), id: \.offset) { number, line in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(number + 1)")
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .frame(minWidth: 32, alignment: .trailing)
                        Self.code(line)
                            .textSelection(.enabled)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, ToolsDock.inset)
                }
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func code(_ line: SourceText.Line) -> Text {
        var room = lineLimit
        var shown = Text("")
        for piece in line.pieces where room > 0 {
            let part = piece.text.count > room ? piece.text.prefix(room) + "…" : piece.text
            room -= piece.text.count
            shown = Text("\(shown)\(Text(part).foregroundStyle(piece.kind.color))")
        }
        return shown
    }
}

/// A request's bar in the waterfall: where it started and how long it ran, on the list's shared scale. A view of its
/// own, so it redraws when the scale changes even though the row it's in doesn't.
private struct WaterfallBar: View {
    let start: Double
    let end: Double?
    let span: Double
    let failed: Bool

    private static let height: CGFloat = 6

    var body: some View {
        GeometryReader { geometry in
            Capsule()
                .fill(failed ? AnyShapeStyle(.red) : AnyShapeStyle(.tint))
                .frame(width: max(geometry.size.width * ((end ?? span) - start) / span, 3), height: Self.height)
                .offset(x: geometry.size.width * start / span, y: (geometry.size.height - Self.height) / 2)
        }
    }
}
