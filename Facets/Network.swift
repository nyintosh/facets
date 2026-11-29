import Foundation

/// One request a page made, as its engine's inspector reported it.
nonisolated struct NetworkRequest: Identifiable, Equatable, Sendable {
    /// What was asked for, the groups the Network tab filters by.
    enum Kind: String, CaseIterable, Identifiable {
        case document = "Document"
        case stylesheet = "CSS"
        case script = "JS"
        case fetch = "Fetch/XHR"
        case image = "Image"
        case font = "Font"
        case media = "Media"
        case other = "Other"

        var id: Self { self }

        /// From the inspector protocols' resource types; Chromium and WebKit spell a few differently.
        init(protocolType: String?) {
            switch protocolType?.lowercased() {
            case "document": self = .document
            case "stylesheet": self = .stylesheet
            case "script": self = .script
            case "xhr", "fetch", "eventsource": self = .fetch
            case "image": self = .image
            case "font": self = .font
            case "media", "texttrack": self = .media
            default: self = .other
            }
        }
    }

    /// Unique in its log; a redirected request keeps the protocol's id for the last hop only.
    var id: String
    var url: String
    var method: String
    var kind: Kind
    /// Seconds since the log's first request.
    var start: Double
    var end: Double?
    /// When the response's headers arrived.
    var responded: Double?
    var status: Int?
    var statusText = ""
    var mimeType = ""
    /// Bytes over the network, once the request has finished.
    var size: Int?
    var fromCache = false
    /// Why it failed, when it did.
    var failure: String?
    var requestHeaders: [String: String] = [:]
    var responseHeaders: [String: String] = [:]
    /// What the request sent with it, such as a form or JSON, when the engine gives it.
    var requestBody: String?
    /// How long each part of the request took before its response began, in milliseconds.
    var timing: Timing?

    /// The parts of a request before its response began, in milliseconds; nil for a part that didn't happen, as when
    /// a connection was reused.
    struct Timing: Equatable {
        /// Waiting to be sent: for a free connection, or behind other requests.
        var queued: Double?
        var dns: Double?
        var connect: Double?
        var tls: Double?
        /// From sending the request to the first byte of its response.
        var waiting: Double?

        /// From a response's `timing`. Chromium gives milliseconds after `requestTime` (dnsStart, connectStart,
        /// sslStart, sendStart, receiveHeadersEnd); WebKit gives milliseconds after `startTime` (domainLookupStart,
        /// connectStart, secureConnectionStart, requestStart, responseStart). Both use -1 for a part that didn't happen.
        init?(_ value: Any?) {
            guard let timing = value as? [String: Any] else { return nil }
            func at(_ key: String) -> Double? {
                (timing[key] as? NSNumber).map(\.doubleValue).flatMap { $0 >= 0 ? $0 : nil }
            }
            func span(_ from: Double?, _ to: Double?) -> Double? {
                guard let from, let to, to >= from else { return nil }
                return to - from
            }
            let chromium = timing["requestTime"] != nil
            let dnsStart = at(chromium ? "dnsStart" : "domainLookupStart"), dnsEnd = at(chromium ? "dnsEnd" : "domainLookupEnd")
            let connectStart = at("connectStart"), connectEnd = at("connectEnd")
            let tlsStart = at(chromium ? "sslStart" : "secureConnectionStart")
            let sent = at(chromium ? "sendStart" : "requestStart"), firstByte = at(chromium ? "receiveHeadersEnd" : "responseStart")
            guard firstByte != nil else { return nil }
            queued = dnsStart ?? connectStart ?? sent
            dns = span(dnsStart, dnsEnd)
            tls = span(tlsStart, chromium ? at("sslEnd") : connectEnd)
            connect = span(connectStart, tlsStart ?? connectEnd)
            waiting = span(sent, firstByte)
        }
    }

    /// The address's query, name by name, as it was sent.
    var query: [(name: String, value: String)] {
        (URLComponents(string: url)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }
    }

    /// A cookie a request sent or its response set: its name and value, and for a set one, what came after them,
    /// such as "Path=/; HttpOnly".
    struct Cookie: Equatable {
        var name: String
        var value: String
        var attributes = ""
    }

    /// The cookies the request sent, from its Cookie header.
    var sentCookies: [Cookie] {
        header("cookie", in: requestHeaders).flatMap { $0.components(separatedBy: ";") }.compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return parts.first.flatMap { $0.isEmpty ? nil : Cookie(name: $0, value: parts.count > 1 ? parts[1] : "") }
        }
    }

    /// The cookies the response set, from its Set-Cookie headers; the engines join several with a line break.
    var setCookies: [Cookie] {
        header("set-cookie", in: responseHeaders).flatMap { $0.components(separatedBy: "\n") }.compactMap { line in
            let parts = line.split(separator: ";", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let pair = parts.first?.split(separator: "=", maxSplits: 1).map(String.init) ?? []
            guard let name = pair.first, !name.isEmpty else { return nil }
            return Cookie(name: name, value: pair.count > 1 ? pair[1] : "", attributes: parts.count > 1 ? parts[1] : "")
        }
    }

    /// A header's values whatever the case of its name, as engines report names differently.
    private func header(_ name: String, in headers: [String: String]) -> [String] {
        headers.filter { $0.key.lowercased() == name }.map(\.value)
    }

    /// A curl command that makes the same request. The headers curl works out itself are left to it: the length,
    /// from the body, and the encodings, which `--compressed` asks for and decodes, so the response prints as text.
    var curl: String {
        func quoted(_ text: String) -> String {
            "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        var parts = ["curl", quoted(url)]
        if method != "GET" {
            parts += ["-X", method]
        }
        for (name, value) in requestHeaders.sorted(by: { $0.key < $1.key }) where !Self.curlsOwnHeaders.contains(name.lowercased()) {
            parts += ["-H", quoted("\(name): \(value)")]
        }
        if let requestBody {
            parts += ["--data-raw", quoted(requestBody)]
        }
        if !header("accept-encoding", in: requestHeaders).isEmpty {
            parts.append("--compressed")
        }
        return parts.joined(separator: " ")
    }

    private static let curlsOwnHeaders: Set<String> = ["content-length", "accept-encoding"]

    /// The last part of the address, as browsers' network lists name a request.
    var name: String {
        guard let components = URLComponents(string: url) else { return url }
        let last = components.path.split(separator: "/").last.map(String.init)
        let query = components.query.map { "?\($0)" } ?? ""
        return (last ?? components.host ?? url) + query
    }

    var host: String {
        URLComponents(string: url)?.host ?? ""
    }
}

/// One pane's requests since its page was opened, built from the inspector protocol's Network events, which Chromium
/// (the DevTools protocol) and WebKit (its inspector protocol) share almost field for field.
struct NetworkLog {
    private(set) var requests: [NetworkRequest] = []
    /// The protocol's clock at the first request; times are kept from there.
    private var origin: Double?
    private var redirects = 0
    /// Chromium reports the headers really sent and received, cookies included, in events of their own that can come
    /// before the request they belong to; those wait here until it's known.
    private var extraHeaders: [String: (sent: [String: String], received: [String: String])] = [:]

    /// Each pane keeps this many requests; older ones go first.
    static let limit = 2_000

    mutating func apply(_ method: String, _ params: [String: Any]) {
        guard let id = params["requestId"] as? String else { return }
        let time = (params["timestamp"] as? Double).map { $0 - (origin ?? $0) }
        switch method {
        case "Network.requestWillBeSent":
            guard let request = params["request"] as? [String: Any], let url = request["url"] as? String, let timestamp = params["timestamp"] as? Double else { return }
            if origin == nil { origin = timestamp }
            let start = timestamp - (origin ?? timestamp)
            // A redirect reuses the id: the hop so far ends with the redirect's response and takes an id of its own.
            if let index = index(of: id) {
                if let response = params["redirectResponse"] as? [String: Any] {
                    respond(index, response)
                }
                requests[index].end = start
                redirects += 1
                requests[index].id = "\(id)-redirect-\(redirects)"
            }
            requests.append(NetworkRequest(id: id, url: url, method: request["method"] as? String ?? "GET", kind: .init(protocolType: params["type"] as? String), start: start, requestHeaders: Self.headers(request["headers"]), requestBody: request["postData"] as? String))
            addExtraHeaders(to: requests.count - 1)
            if requests.count > Self.limit {
                let gone = requests.prefix(requests.count - Self.limit).map(\.id)
                requests.removeFirst(gone.count)
                gone.forEach { extraHeaders[$0] = nil }
            }
        case "Network.responseReceived":
            guard let index = index(of: id), let response = params["response"] as? [String: Any] else { return }
            respond(index, response)
            requests[index].responded = time
            if let type = params["type"] as? String {
                requests[index].kind = .init(protocolType: type)
            }
        case "Network.loadingFinished":
            guard let index = index(of: id) else { return }
            // WebKit can time a finish a little before the response it reported; a request never ends before that.
            requests[index].end = max(time ?? 0, requests[index].responded ?? 0, requests[index].start)
            // Chromium gives the bytes directly; WebKit gives them in its metrics.
            let metrics = params["metrics"] as? [String: Any]
            let webKitBytes = (metrics?["responseBodyBytesReceived"] as? Double).map { $0 + (metrics?["responseHeaderBytesReceived"] as? Double ?? 0) }
            if let bytes = params["encodedDataLength"] as? Double ?? webKitBytes, bytes >= 0 {
                requests[index].size = Int(bytes)
            }
        case "Network.requestWillBeSentExtraInfo", "Network.responseReceivedExtraInfo":
            let headers = Self.headers(params["headers"])
            if method == "Network.requestWillBeSentExtraInfo" {
                extraHeaders[id, default: ([:], [:])].sent.merge(headers) { _, extra in extra }
            } else {
                extraHeaders[id, default: ([:], [:])].received.merge(headers) { _, extra in extra }
            }
            if let index = index(of: id) {
                addExtraHeaders(to: index)
            }
        case "Network.requestServedFromCache":
            // Chromium, for its memory cache.
            guard let index = index(of: id) else { return }
            requests[index].fromCache = true
        case "Network.loadingFailed":
            guard let index = index(of: id) else { return }
            // WebKit starts a page in one process, cancels that and loads it again in another; only the load that
            // went ahead is a request the page made.
            if requests[index].kind == .document, requests[index].status == nil, params["canceled"] as? Bool == true {
                requests.remove(at: index)
                return
            }
            requests[index].end = time
            requests[index].failure = params["canceled"] as? Bool == true ? "Cancelled" : params["errorText"] as? String ?? "Failed"
        default:
            break
        }
    }

    /// Adds the extra headers known for a request to the ones it was reported with, the extra ones winning.
    private mutating func addExtraHeaders(to index: Int) {
        guard let extra = extraHeaders[requests[index].id] else { return }
        requests[index].requestHeaders.merge(extra.sent) { _, extra in extra }
        requests[index].responseHeaders.merge(extra.received) { _, extra in extra }
    }

    private func index(of id: String) -> Int? {
        requests.lastIndex { $0.id == id }
    }

    private mutating func respond(_ index: Int, _ response: [String: Any]) {
        requests[index].status = (response["status"] as? Double).map(Int.init)
        requests[index].statusText = response["statusText"] as? String ?? ""
        requests[index].mimeType = response["mimeType"] as? String ?? ""
        requests[index].responseHeaders = Self.headers(response["headers"])
        requests[index].timing = NetworkRequest.Timing(response["timing"])
        addExtraHeaders(to: index)
        // Chromium flags a cached response; WebKit names where it came from.
        let source = response["source"] as? String ?? ""
        requests[index].fromCache = requests[index].fromCache || response["fromDiskCache"] as? Bool == true || source.hasSuffix("cache")
    }

    private static func headers(_ value: Any?) -> [String: String] {
        (value as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
    }

    /// For requests shown from several devices together: the addresses not every device asked for, each with the
    /// devices that did. A responsive image only phones load shows up here.
    static func uneven<Device: Hashable>(_ logs: [Device: NetworkLog]) -> [String: Set<Device>] {
        var devices: [String: Set<Device>] = [:]
        for (device, log) in logs {
            for request in log.requests {
                devices[request.url, default: []].insert(device)
            }
        }
        return devices.filter { $0.value.count < logs.count }
    }
}

/// A JSON value with an object's members in the order they were written, as Chrome DevTools shows them;
/// `JSONSerialization` gives objects as dictionaries, which lose that order.
nonisolated indirect enum JSONValue: Equatable, Sendable {
    struct Member: Equatable, Sendable {
        var key: String
        var value: JSONValue
    }

    case object([Member])
    case array([JSONValue])
    case string(String)
    /// A number as written.
    case number(String)
    case bool(Bool)
    case null

    /// The value the text holds, or nil when it isn't JSON.
    init?(_ text: String) {
        var reader = Reader(bytes: Array(text.utf8))
        guard let value = reader.value(), reader.atEnd() else { return nil }
        self = value
    }

    private struct Reader {
        let bytes: [UInt8]
        var at = 0

        mutating func value() -> JSONValue? {
            skipSpace()
            guard at < bytes.count else { return nil }
            switch bytes[at] {
            case UInt8(ascii: "{"):
                at += 1
                var members: [Member] = []
                skipSpace()
                if take("}") { return .object(members) }
                repeat {
                    skipSpace()
                    guard let key = string() else { return nil }
                    skipSpace()
                    guard take(":"), let value = value() else { return nil }
                    members.append(Member(key: key, value: value))
                    skipSpace()
                } while take(",")
                return take("}") ? .object(members) : nil
            case UInt8(ascii: "["):
                at += 1
                var items: [JSONValue] = []
                skipSpace()
                if take("]") { return .array(items) }
                repeat {
                    guard let item = value() else { return nil }
                    items.append(item)
                    skipSpace()
                } while take(",")
                return take("]") ? .array(items) : nil
            case UInt8(ascii: "\""):
                return string().map { .string($0) }
            case UInt8(ascii: "t"):
                return word("true") ? .bool(true) : nil
            case UInt8(ascii: "f"):
                return word("false") ? .bool(false) : nil
            case UInt8(ascii: "n"):
                return word("null") ? .null : nil
            default:
                let start = at
                while at < bytes.count, "+-0123456789.eE".utf8.contains(bytes[at]) {
                    at += 1
                }
                let number = String(decoding: bytes[start..<at], as: UTF8.self)
                return Double(number) == nil ? nil : .number(number)
            }
        }

        /// A quoted string with its escapes read, `\u` pairs for characters beyond the basic plane included.
        mutating func string() -> String? {
            guard take("\"") else { return nil }
            var units: [UInt16] = []
            var plain: [UInt8] = []
            var text = ""
            func flush() {
                text += String(decoding: plain, as: UTF8.self)
                plain = []
                text += String(decoding: units, as: UTF16.self)
                units = []
            }
            while at < bytes.count {
                let byte = bytes[at]
                at += 1
                if byte == UInt8(ascii: "\"") {
                    flush()
                    return text
                }
                guard byte == UInt8(ascii: "\\") else {
                    if !units.isEmpty { flush() }
                    plain.append(byte)
                    continue
                }
                guard at < bytes.count else { return nil }
                let escaped = bytes[at]
                at += 1
                if escaped == UInt8(ascii: "u") {
                    guard at + 4 <= bytes.count, let unit = UInt16(String(decoding: bytes[at..<at + 4], as: UTF8.self), radix: 16) else { return nil }
                    at += 4
                    if !plain.isEmpty { flush() }
                    units.append(unit)
                    continue
                }
                let replacements: [UInt8: String] = [UInt8(ascii: "\""): "\"", UInt8(ascii: "\\"): "\\", UInt8(ascii: "/"): "/", UInt8(ascii: "b"): "\u{8}", UInt8(ascii: "f"): "\u{C}", UInt8(ascii: "n"): "\n", UInt8(ascii: "r"): "\r", UInt8(ascii: "t"): "\t"]
                guard let replacement = replacements[escaped] else { return nil }
                flush()
                text += replacement
            }
            return nil
        }

        mutating func take(_ character: Character) -> Bool {
            guard at < bytes.count, bytes[at] == character.asciiValue else { return false }
            at += 1
            return true
        }

        mutating func word(_ word: String) -> Bool {
            let letters = Array(word.utf8)
            guard bytes.count - at >= letters.count, Array(bytes[at..<at + letters.count]) == letters else { return false }
            at += letters.count
            return true
        }

        mutating func skipSpace() {
            while at < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[at]) {
                at += 1
            }
        }

        mutating func atEnd() -> Bool {
            skipSpace()
            return at == bytes.count
        }
    }
}
