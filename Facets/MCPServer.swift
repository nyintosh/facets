import Foundation
import Network

/// The Model Context Protocol (MCP) over Streamable HTTP, for agents that drive Facets: one POST endpoint, `/mcp`,
/// answering each request with one JSON object. It speaks the current revision, where every request names its
/// version, and the earlier ones that start with `initialize`, so clients of either kind connect.
enum MCP {
    static let version = "2026-07-28"
    /// The earlier revisions, newest first; a client that asks for none of them gets the newest.
    static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26"]
    static let path = "/mcp"

    /// What the server offers: who it is, what it tells the agent, its tools, and how a tool runs.
    struct Server {
        let name: String
        let version: String
        let instructions: String
        let tools: [[String: Any]]
        /// Runs a tool with its arguments; `reply` gets the tool's result (`content`, and `isError` when it failed),
        /// or nil for a tool that doesn't exist.
        let call: @MainActor (_ name: String, _ arguments: [String: Any], _ reply: @escaping @MainActor ([String: Any]?) -> Void) -> Void
    }

    /// An HTTP answer: its status and its body, if any (always JSON).
    struct Reply {
        var status: Int
        var body: Data?
    }

    /// Answers one POST to the endpoint. `headers` are keyed in lower case.
    static func handle(_ body: Data, headers: [String: String], server: Server, done: @escaping (Reply) -> Void) {
        guard let message = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            return done(error(nil, code: -32700, "Parse error", status: 400))
        }
        guard message["jsonrpc"] as? String == "2.0", let method = message["method"] as? String else {
            return done(error(message["id"], code: -32600, "Invalid request", status: 400))
        }
        // A notification needs no answer.
        guard let id = message["id"] else {
            return done(Reply(status: 202))
        }
        let params = message["params"] as? [String: Any] ?? [:]
        let meta = params["_meta"] as? [String: Any]
        let serverInfo: [String: Any] = ["name": server.name, "version": server.version]

        if let requested = meta?["io.modelcontextprotocol/protocolVersion"] as? String {
            // The current revision: each request stands alone, its version and method mirrored in headers.
            guard requested == version else {
                return done(error(id, code: -32022, "Unsupported protocol version", data: ["supported": [version] + legacyVersions, "requested": requested], status: 400))
            }
            if let mismatch = headerMismatch(method: method, params: params, version: requested, headers: headers) {
                return done(error(id, code: -32020, "Header mismatch: \(mismatch)", status: 400))
            }
            let finish: ([String: Any]) -> Void = { result in
                var result = result
                result["_meta"] = ["io.modelcontextprotocol/serverInfo": serverInfo]
                done(self.result(id, result))
            }
            switch method {
            case "server/discover":
                finish(["supportedVersions": [version] + legacyVersions, "capabilities": ["tools": [:]], "instructions": server.instructions, "ttlMs": 0, "cacheScope": "private"])
            case "ping":
                finish([:])
            case "tools/list":
                finish(["tools": server.tools, "ttlMs": 0, "cacheScope": "private"])
            case "tools/call":
                call(id, params, server) { reply in
                    switch reply {
                    case .success(let result): finish(result)
                    case .failure(let reply): done(reply)
                    }
                }
            default:
                done(error(id, code: -32601, "Method not found", status: 404))
            }
        } else {
            // An earlier revision: `initialize` first, then plain requests.
            if let headerVersion = headers["mcp-protocol-version"], !legacyVersions.contains(headerVersion) {
                return done(error(id, code: -32600, "Unsupported protocol version \(headerVersion)", status: 400))
            }
            switch method {
            case "initialize":
                let asked = params["protocolVersion"] as? String ?? ""
                done(result(id, [
                    "protocolVersion": legacyVersions.contains(asked) ? asked : legacyVersions[0],
                    "capabilities": ["tools": [:]],
                    "serverInfo": serverInfo,
                    "instructions": server.instructions,
                ]))
            case "ping":
                done(result(id, [:]))
            case "tools/list":
                done(result(id, ["tools": server.tools]))
            case "tools/call":
                call(id, params, server) { reply in
                    switch reply {
                    case .success(let result): done(self.result(id, result))
                    case .failure(let reply): done(reply)
                    }
                }
            default:
                done(error(id, code: -32601, "Method not found", status: 200))
            }
        }
    }

    private enum Outcome {
        case success([String: Any])
        case failure(Reply)
    }

    private static func call(_ id: Any, _ params: [String: Any], _ server: Server, _ done: @escaping (Outcome) -> Void) {
        guard let name = params["name"] as? String else {
            return done(.failure(error(id, code: -32602, "Missing tool name", status: 400)))
        }
        server.call(name, params["arguments"] as? [String: Any] ?? [:]) { result in
            if let result {
                done(.success(result))
            } else {
                done(.failure(error(id, code: -32602, "Unknown tool: \(name)", status: 200)))
            }
        }
    }

    /// What's wrong with the headers that mirror the body, for the current revision; nil when they agree.
    private static func headerMismatch(method: String, params: [String: Any], version: String, headers: [String: String]) -> String? {
        if headers["mcp-protocol-version"] != version {
            return "MCP-Protocol-Version doesn’t match the request’s version"
        }
        if headers["mcp-method"] != method {
            return "Mcp-Method doesn’t match the request’s method"
        }
        if method == "tools/call", headers["mcp-name"].map(decoded) != params["name"] as? String {
            return "Mcp-Name doesn’t match the tool’s name"
        }
        return nil
    }

    /// A header value as sent, or decoded from the spec's Base64 form (`=?base64?…?=`).
    static func decoded(_ value: String) -> String {
        guard value.hasPrefix("=?base64?"), value.hasSuffix("?="), value.count >= 11,
              let data = Data(base64Encoded: String(value.dropFirst(9).dropLast(2))) else { return value }
        return String(decoding: data, as: UTF8.self)
    }

    private static func result(_ id: Any, _ result: [String: Any]) -> Reply {
        Reply(status: 200, body: json(["jsonrpc": "2.0", "id": id, "result": result]))
    }

    private static func error(_ id: Any?, code: Int, _ message: String, data: [String: Any]? = nil, status: Int) -> Reply {
        var error: [String: Any] = ["code": code, "message": message]
        error["data"] = data
        return Reply(status: status, body: json(["jsonrpc": "2.0", "id": id ?? NSNull(), "error": error]))
    }

    private static func json(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object)
    }

    /// Whether a request may come from where it says: from this Mac only, so a website can't reach the server by
    /// pointing its own name at 127.0.0.1 (DNS rebinding). The Host must be this Mac; an Origin, if sent, too.
    static func isLocal(headers: [String: String]) -> Bool {
        func local(_ host: String?) -> Bool {
            guard let host else { return false }
            return ["127.0.0.1", "localhost", "[::1]"].contains(host.lowercased())
        }
        guard local(headers["host"].map { URLComponents(string: "http://\($0)")?.percentEncodedHost ?? $0 }) else { return false }
        guard let origin = headers["origin"] else { return true }
        return local(URLComponents(string: origin)?.percentEncodedHost)
    }
}

/// Listens on 127.0.0.1 for MCP requests while Settings › Advanced allows it.
final class MCPListener {
    /// Settings' switch and port.
    static let enabledKey = "mcpEnabled"
    static let portKey = "mcpPort"
    static let defaultPort = 7731
    /// The largest request read; tool calls are small.
    private static let bodyLimit = 1_000_000

    private let server: MCP.Server
    private var listener: NWListener?
    private var activity: NSObjectProtocol?
    /// What the listener is doing, for Settings: nil while stopped.
    private(set) var state: String?
    var stateChanged: () -> Void = {}

    init(server: MCP.Server) {
        self.server = server
    }

    /// Starts listening on a port, or stops (nil).
    func listen(on port: Int?) {
        listener?.cancel()
        listener = nil
        state = nil
        // While agents may drive Facets, macOS doesn't nap it in the background: WebKit draws pages, and runs their
        // timers and frames, from the app's own process.
        if port == nil, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        } else if port != nil, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Agents drive pages over MCP")
        }
        guard let port, let endpointPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            return stateChanged()
        }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: endpointPort)
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else {
            state = "Port \(port) can’t be used."
            return stateChanged()
        }
        // Everything runs on the main queue, where the tools act on the window.
        listener.stateUpdateHandler = { [weak self] update in
            MainActor.assumeIsolated {
                switch update {
                case .ready: self?.state = "Listening at http://127.0.0.1:\(port)\(MCP.path)"
                case .failed(let error): self?.state = "Port \(port) can’t be used: \(error.localizedDescription)"
                default: return
                }
                self?.stateChanged()
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                connection.start(queue: .main)
                self?.read(connection, Data())
            }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    /// Reads an HTTP request: its head up to the blank line, then as much body as Content-Length says.
    private func read(_ connection: NWConnection, _ received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, error == nil else { return connection.cancel() }
                let received = received + (data ?? Data())
                guard let headEnd = received.range(of: Data("\r\n\r\n".utf8)) else {
                    return complete || received.count > Self.bodyLimit ? connection.cancel() : self.read(connection, received)
                }
                let lines = String(decoding: received[..<headEnd.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                let requestLine = lines.first?.split(separator: " ") ?? []
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                let length = Int(headers["content-length"] ?? "0") ?? 0
                let body = received[headEnd.upperBound...]
                if length > Self.bodyLimit {
                    return self.send(MCP.Reply(status: 413), on: connection)
                }
                if body.count < length {
                    return complete ? connection.cancel() : self.read(connection, received)
                }
                self.answer(method: requestLine.first.map(String.init) ?? "", path: requestLine.count > 1 ? String(requestLine[1]) : "", headers: headers, body: Data(body.prefix(length)), on: connection)
            }
        }
    }

    private func answer(method: String, path: String, headers: [String: String], body: Data, on connection: NWConnection) {
        guard MCP.isLocal(headers: headers) else {
            return send(MCP.Reply(status: 403), on: connection)
        }
        guard path.split(separator: "?").first.map(String.init) == MCP.path else {
            return send(MCP.Reply(status: 404), on: connection)
        }
        guard method == "POST" else {
            return send(MCP.Reply(status: 405), on: connection)
        }
        MCP.handle(body, headers: headers, server: server) { [weak self] reply in
            self?.send(reply, on: connection)
        }
    }

    private func send(_ reply: MCP.Reply, on connection: NWConnection) {
        let reason = HTTPURLResponse.localizedString(forStatusCode: reply.status).capitalized
        var head = "HTTP/1.1 \(reply.status) \(reason)\r\nContent-Length: \(reply.body?.count ?? 0)\r\nConnection: close\r\n"
        if reply.body != nil {
            head += "Content-Type: application/json\r\n"
        }
        if reply.status == 405 {
            head += "Allow: POST\r\n"
        }
        connection.send(content: Data((head + "\r\n").utf8) + (reply.body ?? Data()), completion: .contentProcessed { _ in connection.cancel() })
    }
}
