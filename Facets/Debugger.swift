import Foundation

/// A script a page loaded, as its engine's debugger reports it.
struct SourceScript: Identifiable, Equatable {
    /// The debugger's id for the script; it changes when the page loads again.
    let id: String
    var url: String

    /// From a `Debugger.scriptParsed` event; nil for scripts with no file of their own (evaluated code, the app's own
    /// page scripts), which the Sources tab doesn't list.
    init?(_ params: [String: Any]) {
        guard let id = params["scriptId"] as? String, let url = params["url"] as? String, url.hasPrefix("http") || url.hasPrefix("file:") else { return nil }
        self.id = id
        self.url = url
    }

    /// The file's name, as the list shows it.
    var name: String {
        URLComponents(string: url)?.path.split(separator: "/").last.map(String.init) ?? url
    }

    var host: String {
        URLComponents(string: url)?.host ?? ""
    }
}

/// A place to stop: a line of a file, on every device that loads it. Lines count from 0, as the protocols do.
struct Breakpoint: Hashable {
    var url: String
    var line: Int
    /// How far along the line, for a file with many statements on one line; 0 for the line's start.
    var column = 0
    /// JavaScript that must come out true for the page to stop here; empty to stop every time.
    var condition = ""
}

/// A page stopped in the debugger, from a `Debugger.paused` event, which Chromium and WebKit share.
struct Pause: Equatable {
    struct Frame: Identifiable, Equatable {
        /// The debugger's id for the call frame, for evaluating in it.
        let id: String
        var function: String
        var scriptID: String
        var line: Int
        var column: Int
        /// The frame's scopes, innermost first: what kind each is and the id of the object holding its variables.
        var scopes: [Scope]
    }

    struct Scope: Equatable {
        var kind: String
        var objectID: String
    }

    /// Why a page stopped, as the Sources tab says it.
    enum Cause {
        case breakpoint, step, error, debuggerStatement, other
    }

    /// Why it stopped, in the protocol's word, such as "breakpoint" or "exception".
    var reason: String

    /// Why it stopped. The engines use one word, "other", for different stops: Chromium for a breakpoint (a step is
    /// "step" there), WebKit for a step (a breakpoint is "Breakpoint" there).
    func cause(chromium: Bool) -> Cause {
        switch reason.lowercased() {
        case "breakpoint", "ambiguous": .breakpoint
        case "", "other": chromium ? .breakpoint : .step
        case "step": .step
        case "exception", "promiserejection": .error
        case "debuggerstatement", "debugcommand": .debuggerStatement
        default: .other
        }
    }
    /// The call stack, the innermost call first.
    var frames: [Frame]

    init?(_ params: [String: Any]) {
        guard let frames = params["callFrames"] as? [[String: Any]], !frames.isEmpty else { return nil }
        reason = params["reason"] as? String ?? ""
        self.frames = frames.compactMap { frame in
            guard let id = frame["callFrameId"] as? String, let location = frame["location"] as? [String: Any], let script = location["scriptId"] as? String else { return nil }
            let scopes = (frame["scopeChain"] as? [[String: Any]] ?? []).compactMap { scope -> Scope? in
                guard let object = (scope["object"] as? [String: Any])?["objectId"] as? String else { return nil }
                return Scope(kind: scope["type"] as? String ?? "", objectID: object)
            }
            let name = frame["functionName"] as? String ?? ""
            return Frame(id: id, function: name.isEmpty ? "(anonymous)" : name, scriptID: script, line: (location["lineNumber"] as? Double).map(Int.init) ?? 0, column: (location["columnNumber"] as? Double).map(Int.init) ?? 0, scopes: scopes)
        }
    }
}

/// A variable in a paused call's scope.
struct ScopeVariable: Identifiable, Equatable {
    var name: String
    var value: String
    /// For an object or array, its id in the inspector, to ask for its own properties.
    var objectID: String?

    var id: String { name }

    /// From the result of `Runtime.getProperties` on a scope's object.
    static func variables(_ result: [String: Any]?) -> [ScopeVariable] {
        // Chromium calls the list `result`; WebKit calls it `properties`.
        let properties = result?["result"] as? [[String: Any]] ?? result?["properties"] as? [[String: Any]] ?? []
        return properties.compactMap { property in
            guard let name = property["name"] as? String, let value = property["value"] as? [String: Any] else { return nil }
            let opens = value["type"] as? String == "object" && value["subtype"] as? String != "null"
            return ScopeVariable(name: name, value: text(of: value), objectID: opens ? value["objectId"] as? String : nil)
        }
    }

    /// A remote value as one line: text in quotes, other plain values as they are, objects by their description.
    static func text(of value: [String: Any]) -> String {
        if value["type"] as? String == "string", let text = value["value"] as? String {
            return "\"\(text)\""
        }
        if value["type"] as? String == "undefined" {
            return "undefined"
        }
        if let description = value["description"] as? String {
            return description
        }
        if let plain = value["value"], !(plain is NSNull) {
            return plain is Bool ? (plain as? Bool == true ? "true" : "false") : "\(plain)"
        }
        return value["subtype"] as? String ?? value["type"] as? String ?? ""
    }
}

/// A row of the Sources tab's outline: a site, a folder on it, or a script.
struct SourceNode: Identifiable, Equatable {
    /// The row's path from the top: the site, then each folder, then the file.
    let id: String
    var name: String
    /// The script, for a file; nil for a site or a folder.
    var script: SourceScript?
    /// What a site or folder holds: folders first, then files, each by name.
    var children: [SourceNode] = []

    /// What a script at a site's root address is listed as, as browsers' tools do.
    static let rootName = "(index)"

    /// The scripts as an outline: each site, the folders of its addresses under it, the files in them.
    static func outline(_ scripts: [SourceScript]) -> [SourceNode] {
        var sites: [SourceNode] = []
        for script in scripts {
            let components = URLComponents(string: script.url)
            let site = components?.host.map { host in components?.port.map { "\(host):\($0)" } ?? host } ?? "(no site)"
            var folders = (components?.path ?? "").split(separator: "/").map(String.init)
            // The page's own scripts have the page's address; at a site's root that leaves no file name.
            let file = folders.isEmpty ? rootName : folders.removeLast()
            insert(script, named: file, under: [site] + folders, at: "", into: &sites)
        }
        return sorted(sites)
    }

    private static func insert(_ script: SourceScript, named file: String, under path: [String], at prefix: String, into nodes: inout [SourceNode]) {
        guard let first = path.first else {
            // The same file loaded twice is two scripts; each gets a row.
            nodes.append(SourceNode(id: "\(prefix)/\(file)#\(script.id)", name: file, script: script))
            return
        }
        let id = "\(prefix)/\(first)"
        if !nodes.contains(where: { $0.id == id }) {
            nodes.append(SourceNode(id: id, name: first))
        }
        let index = nodes.firstIndex { $0.id == id }!
        insert(script, named: file, under: Array(path.dropFirst()), at: id, into: &nodes[index].children)
    }

    private static func sorted(_ nodes: [SourceNode]) -> [SourceNode] {
        nodes
            .map { node in
                var node = node
                node.children = sorted(node.children)
                // A folder holding nothing but one folder shows with it as one row, "js/vendor".
                if node.script == nil, node.children.count == 1, let only = node.children.first, only.script == nil, node.id.dropFirst().contains("/") {
                    return SourceNode(id: only.id, name: "\(node.name)/\(only.name)", children: only.children)
                }
                return node
            }
            .sorted { ($0.script != nil ? 1 : 0, $0.name.lowercased()) < ($1.script != nil ? 1 : 0, $1.name.lowercased()) }
    }
}
