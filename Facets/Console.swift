import Foundation

/// One line of a device's console: something the page logged, an error it hit, or JavaScript the person ran and what
/// it returned.
struct ConsoleEntry: Identifiable {
    enum Level: String {
        case log, info, warning, error, debug
        /// JavaScript the person ran, and its result.
        case input, result

        /// The levels Chrome DevTools filters by, each with the levels it covers; Verbose is off at first, as there.
        static let filters: [(name: String, levels: Set<Level>, shownAtFirst: Bool)] = [
            ("Verbose", [.debug], false),
            ("Info", [.log, .info], true),
            ("Warnings", [.warning], true),
            ("Errors", [.error], true),
        ]
    }

    let id = UUID()
    let level: Level
    let text: String
    /// The script it came from and the line there, counting from 0, when the engine says.
    var url: String?
    var line: Int?
    let time = Date()
    /// How many times in a row the same message came, shown once with this count, as Chrome DevTools does.
    var repeats = 1
    /// The objects in the line, each with its one-line preview, to open as Chrome DevTools does.
    var objects: [(text: String, object: ConsoleObject)] = []

    /// Where it came from, as "file.js:12".
    var source: String? {
        guard let url, !url.isEmpty else { return nil }
        let file = URL(string: url)?.lastPathComponent ?? url
        return line.map { "\(file):\($0 + 1)" } ?? file
    }

    /// A console's entries with one more: counted with the last if it's the same message from the same place, and
    /// with the oldest gone past the limit.
    static func appending(_ entry: ConsoleEntry, to entries: [ConsoleEntry]) -> [ConsoleEntry] {
        var entries = entries
        if let last = entries.last, last.level == entry.level, last.text == entry.text, last.url == entry.url, last.line == entry.line, entry.level != .input, entry.level != .result {
            entries[entries.count - 1].repeats += 1
            return entries
        }
        entries.append(entry)
        if entries.count > limit {
            entries.removeFirst(entries.count - limit)
        }
        return entries
    }

    /// Each pane keeps this many lines; older ones go first.
    static let limit = 1_000

    /// A Chromium console line, from the DevTools protocol's `Runtime.consoleAPICalled`, `Runtime.exceptionThrown`
    /// and `Log.entryAdded` events.
    init?(devToolsEvent method: String, params json: String) {
        guard let params = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        switch method {
        case "Runtime.consoleAPICalled":
            let arguments = params["args"] as? [[String: Any]] ?? []
            let frame = ((params["stackTrace"] as? [String: Any])?["callFrames"] as? [[String: Any]])?.first
            self.init(level: Self.level(params["type"] as? String), text: arguments.map(Self.text(of:)).joined(separator: " "), url: frame?["url"] as? String, line: frame?["lineNumber"] as? Int)
            objects = arguments.compactMap(Self.object(_:))
        case "Runtime.exceptionThrown":
            guard let details = params["exceptionDetails"] as? [String: Any] else { return nil }
            let exception = details["exception"] as? [String: Any]
            let text = exception?["description"] as? String ?? details["text"] as? String ?? "Uncaught error"
            self.init(level: .error, text: text, url: details["url"] as? String, line: details["lineNumber"] as? Int)
        case "Log.entryAdded":
            guard let entry = params["entry"] as? [String: Any], let text = entry["text"] as? String else { return nil }
            self.init(level: Self.level(entry["level"] as? String), text: text, url: entry["url"] as? String, line: entry["lineNumber"] as? Int)
        default:
            return nil
        }
    }

    init(level: Level, text: String, url: String? = nil, line: Int? = nil) {
        self.level = level
        self.text = text
        self.url = url
        self.line = line
    }

    /// The result of `Runtime.evaluate`, as a console line: the value, or the error it threw.
    static func devToolsResult(_ json: String) -> ConsoleEntry {
        let reply = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        if let details = reply?["exceptionDetails"] as? [String: Any] {
            let exception = details["exception"] as? [String: Any]
            return ConsoleEntry(level: .error, text: exception?["description"] as? String ?? details["text"] as? String ?? "Error")
        }
        let result = reply?["result"] as? [String: Any]
        var entry = ConsoleEntry(level: .result, text: result.map(text(of:)) ?? "undefined")
        entry.objects = result.flatMap(object(_:)).map { [$0] } ?? []
        return entry
    }

    /// A remote value that opens: an object or array, not null, not a function.
    private static func object(_ value: [String: Any]) -> (text: String, object: ConsoleObject)? {
        guard value["type"] as? String == "object", value["subtype"] as? String != "null", let id = value["objectId"] as? String else { return nil }
        return (text(of: value), .remote(id))
    }

    /// A DevTools remote object as text: a string as it is, other values as their JSON, an object or array by the
    /// preview of its first fields, otherwise its description.
    private static func text(of object: [String: Any]) -> String {
        if let string = object["value"] as? String, object["type"] as? String == "string" {
            return string
        }
        if let value = object["value"], let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed) {
            return String(decoding: data, as: UTF8.self)
        }
        if let preview = object["preview"] as? [String: Any], let properties = preview["properties"] as? [[String: Any]] {
            let array = preview["subtype"] as? String == "array"
            let fields = properties.map { property in
                let value = property["type"] as? String == "string" ? "\"\(property["value"] as? String ?? "")\"" : property["value"] as? String ?? ""
                return array ? value : "\(property["name"] as? String ?? ""): \(value)"
            }
            let more = preview["overflow"] as? Bool == true ? ", …" : ""
            return array ? "[\(fields.joined(separator: ", "))\(more)]" : "{\(fields.joined(separator: ", "))\(more)}"
        }
        return object["description"] as? String ?? object["type"] as? String ?? ""
    }

    private static func level(_ name: String?) -> Level {
        switch name {
        case "warning", "warn": .warning
        case "error", "assert": .error
        case "info": .info
        case "debug", "verbose": .debug
        default: .log
        }
    }
}

/// An object a console line holds, to ask the engine for its properties.
enum ConsoleObject: Hashable {
    /// An inspector protocol's object id.
    case remote(String)
    /// A value a WebKit page's script kept when it was logged, by its number there; the inspector reaches it by that.
    case kept(Int)
}
