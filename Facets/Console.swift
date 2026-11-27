import Foundation

/// One line of a device's console: something the page logged, an error it hit, or JavaScript the person ran and what
/// it returned.
struct ConsoleEntry: Identifiable {
    enum Level: String {
        case log, info, warning, error, debug
        /// JavaScript the person ran, and its result.
        case input, result
    }

    let id = UUID()
    let level: Level
    let text: String
    /// Where it came from, as "file.js:12", when the engine says.
    var source: String?
    let time = Date()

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
            self.init(level: Self.level(params["type"] as? String), text: arguments.map(Self.text(of:)).joined(separator: " "), source: Self.source(frame?["url"], frame?["lineNumber"]))
        case "Runtime.exceptionThrown":
            guard let details = params["exceptionDetails"] as? [String: Any] else { return nil }
            let exception = details["exception"] as? [String: Any]
            let text = exception?["description"] as? String ?? details["text"] as? String ?? "Uncaught error"
            self.init(level: .error, text: text, source: Self.source(details["url"], details["lineNumber"]))
        case "Log.entryAdded":
            guard let entry = params["entry"] as? [String: Any], let text = entry["text"] as? String else { return nil }
            self.init(level: Self.level(entry["level"] as? String), text: text, source: Self.source(entry["url"], entry["lineNumber"]))
        default:
            return nil
        }
    }

    init(level: Level, text: String, source: String? = nil) {
        self.level = level
        self.text = text
        self.source = source
    }

    /// The result of `Runtime.evaluate`, as a console line: the value, or the error it threw.
    static func devToolsResult(_ json: String) -> ConsoleEntry {
        let reply = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        if let details = reply?["exceptionDetails"] as? [String: Any] {
            let exception = details["exception"] as? [String: Any]
            return ConsoleEntry(level: .error, text: exception?["description"] as? String ?? details["text"] as? String ?? "Error")
        }
        return ConsoleEntry(level: .result, text: (reply?["result"] as? [String: Any]).map(text(of:)) ?? "undefined")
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

    private static func source(_ url: Any?, _ line: Any?) -> String? {
        guard let url = url as? String, !url.isEmpty else { return nil }
        let file = URL(string: url)?.lastPathComponent ?? url
        // The protocol counts lines from 0.
        return (line as? Int).map { "\(file):\($0 + 1)" } ?? file
    }
}
