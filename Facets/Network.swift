import Foundation

/// One request a page made, as its engine's inspector reported it.
struct NetworkRequest: Identifiable, Equatable {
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
            requests.append(NetworkRequest(id: id, url: url, method: request["method"] as? String ?? "GET", kind: .init(protocolType: params["type"] as? String), start: start, requestHeaders: Self.headers(request["headers"])))
            if requests.count > Self.limit {
                requests.removeFirst(requests.count - Self.limit)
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

    private func index(of id: String) -> Int? {
        requests.lastIndex { $0.id == id }
    }

    private mutating func respond(_ index: Int, _ response: [String: Any]) {
        requests[index].status = (response["status"] as? Double).map(Int.init)
        requests[index].statusText = response["statusText"] as? String ?? ""
        requests[index].mimeType = response["mimeType"] as? String ?? ""
        requests[index].responseHeaders = Self.headers(response["headers"])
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
