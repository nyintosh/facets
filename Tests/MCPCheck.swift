import Foundation

// Checks the MCP protocol in Facets/MCPServer.swift, for clients of the current revision and of earlier ones.
// Run tools/check-mcp.sh.
@main
struct MCPCheck {
    static let server = MCP.Server(name: "Facets", version: "1.1", instructions: "Test.", tools: [["name": "echo"]]) { name, arguments, reply in
        reply(name == "echo" ? ["content": [["type": "text", "text": arguments["text"] as? String ?? ""]]] : nil)
    }

    static func main() {
        // Earlier revisions: initialize, then plain requests.
        var reply = answer(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]])
        check(reply.status == 200 && result(reply)?["protocolVersion"] as? String == "2025-06-18", "initialize keeps an earlier version it knows")
        check((result(reply)?["serverInfo"] as? [String: Any])?["name"] as? String == "Facets", "initialize names the server")
        reply = answer(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2024-01-01"]])
        check(result(reply)?["protocolVersion"] as? String == MCP.legacyVersions[0], "initialize offers the newest earlier version for one it doesn't know")
        reply = answer(["jsonrpc": "2.0", "method": "notifications/initialized"])
        check(reply.status == 202 && reply.body == nil, "a notification gets 202 and no body")
        reply = answer(["jsonrpc": "2.0", "id": 2, "method": "tools/list"], headers: ["mcp-protocol-version": "2025-06-18"])
        check(((result(reply)?["tools"] as? [[String: Any]])?.first?["name"] as? String) == "echo", "tools/list lists the tools")
        reply = answer(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "echo", "arguments": ["text": "hi"]]])
        check(((result(reply)?["content"] as? [[String: Any]])?.first?["text"] as? String) == "hi", "tools/call runs the tool")
        reply = answer(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "nope"]])
        check(reply.status == 200 && errorCode(reply) == -32602, "an unknown tool is an invalid-params error")
        reply = answer(["jsonrpc": "2.0", "id": 5, "method": "nope"])
        check(reply.status == 200 && errorCode(reply) == -32601, "an unknown method, in an earlier revision, is an error with 200")
        reply = answer(["jsonrpc": "2.0", "id": 6, "method": "ping"], headers: ["mcp-protocol-version": "1999-01-01"])
        check(reply.status == 400, "an unknown version header is refused")

        // The current revision: the version in every request, mirrored in headers.
        let meta = ["io.modelcontextprotocol/protocolVersion": MCP.version]
        let headers = ["mcp-protocol-version": MCP.version, "mcp-method": "server/discover"]
        reply = answer(["jsonrpc": "2.0", "id": 7, "method": "server/discover", "params": ["_meta": meta]], headers: headers)
        check(reply.status == 200 && (result(reply)?["supportedVersions"] as? [String])?.first == MCP.version, "server/discover lists the versions, the current first")
        check(((result(reply)?["_meta"] as? [String: Any])?["io.modelcontextprotocol/serverInfo"] as? [String: Any])?["name"] as? String == "Facets", "a current result names the server in _meta")
        reply = answer(["jsonrpc": "2.0", "id": 8, "method": "server/discover", "params": ["_meta": ["io.modelcontextprotocol/protocolVersion": "2030-01-01"]]], headers: headers)
        check(reply.status == 400 && errorCode(reply) == -32022, "an unsupported version is error -32022 with 400")
        reply = answer(["jsonrpc": "2.0", "id": 9, "method": "tools/list", "params": ["_meta": meta]], headers: headers)
        check(reply.status == 400 && errorCode(reply) == -32020, "a method header that doesn't match is error -32020")
        let call: [String: Any] = ["jsonrpc": "2.0", "id": 10, "method": "tools/call", "params": ["_meta": meta, "name": "echo", "arguments": ["text": "hello"]]]
        reply = answer(call, headers: ["mcp-protocol-version": MCP.version, "mcp-method": "tools/call", "mcp-name": "echo"])
        check(((result(reply)?["content"] as? [[String: Any]])?.first?["text"] as? String) == "hello", "a current tools/call runs the tool")
        reply = answer(call, headers: ["mcp-protocol-version": MCP.version, "mcp-method": "tools/call", "mcp-name": "=?base64?ZWNobw==?="])
        check(reply.status == 200, "a Base64 Mcp-Name is decoded before comparing")
        reply = answer(call, headers: ["mcp-protocol-version": MCP.version, "mcp-method": "tools/call"])
        check(reply.status == 400 && errorCode(reply) == -32020, "a missing Mcp-Name is error -32020")
        reply = answer(["jsonrpc": "2.0", "id": 11, "method": "nope", "params": ["_meta": meta]], headers: ["mcp-protocol-version": MCP.version, "mcp-method": "nope"])
        check(reply.status == 404 && errorCode(reply) == -32601, "an unknown method, in the current revision, is -32601 with 404")

        reply = MCP.Reply(status: 0)
        MCP.handle(Data("{".utf8), headers: [:], server: server) { reply = $0 }
        check(reply.status == 400 && errorCode(reply) == -32700, "a body that isn't JSON is a parse error")

        // Only this Mac.
        check(MCP.isLocal(headers: ["host": "127.0.0.1:7731"]), "a request without an Origin, to 127.0.0.1, is allowed")
        check(MCP.isLocal(headers: ["host": "localhost:7731", "origin": "http://localhost:3000"]), "a page on this Mac is allowed")
        check(!MCP.isLocal(headers: ["host": "127.0.0.1:7731", "origin": "https://example.com"]), "a website's Origin is refused")
        check(!MCP.isLocal(headers: ["host": "evil.example:7731"]), "a rebound host name is refused")
        check(MCP.decoded("plain") == "plain" && MCP.decoded("=?base64?SGVsbG8sIOS4lueVjA==?=") == "Hello, 世界", "header values decode")
        print("MCP checks passed.")
    }

    static func answer(_ message: [String: Any], headers: [String: String] = [:]) -> MCP.Reply {
        var reply = MCP.Reply(status: 0)
        MCP.handle(try! JSONSerialization.data(withJSONObject: message), headers: headers, server: server) { reply = $0 }
        return reply
    }

    static func object(_ reply: MCP.Reply) -> [String: Any]? {
        reply.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    static func result(_ reply: MCP.Reply) -> [String: Any]? {
        object(reply)?["result"] as? [String: Any]
    }

    static func errorCode(_ reply: MCP.Reply) -> Int? {
        (object(reply)?["error"] as? [String: Any])?["code"] as? Int
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
