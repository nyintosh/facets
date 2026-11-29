import Foundation

// Checks the network log in Facets/Network.swift. Run tools/check-network.sh.
@main
struct NetworkCheck {
    static func main() {
        var log = NetworkLog()
        // Chromium's shape: a document that redirects once, then a script.
        log.apply("Network.requestWillBeSent", ["requestId": "1", "timestamp": 100.0, "type": "Document", "request": ["url": "http://shop.test/", "method": "GET", "headers": ["Accept": "text/html"]]])
        log.apply("Network.requestWillBeSent", ["requestId": "1", "timestamp": 100.2, "type": "Document", "request": ["url": "https://shop.test/", "method": "GET", "headers": [:]], "redirectResponse": ["status": 301.0, "statusText": "Moved", "mimeType": "", "headers": ["Location": "https://shop.test/"]]])
        log.apply("Network.responseReceived", ["requestId": "1", "timestamp": 100.5, "type": "Document", "response": ["status": 200.0, "statusText": "OK", "mimeType": "text/html", "headers": ["Content-Type": "text/html"], "fromDiskCache": false]])
        log.apply("Network.loadingFinished", ["requestId": "1", "timestamp": 100.75, "encodedDataLength": 5120.0])
        check(log.requests.count == 2, "a redirect is two rows")
        check(log.requests[0].status == 301 && near(log.requests[0].end, 0.2), "the first hop ends with the redirect")
        check(log.requests[0].id != log.requests[1].id, "each hop has its own id")
        check(log.requests[1].status == 200 && log.requests[1].size == 5120 && near(log.requests[1].end, 0.75), "the last hop takes the response and size")
        check(log.requests[1].requestHeaders.isEmpty && log.requests[0].requestHeaders["Accept"] == "text/html", "headers stay with their hop")

        // WebKit's shape: the type is spelled StyleSheet, sizes come in metrics, a cached response names its source.
        log.apply("Network.requestWillBeSent", ["requestId": "0.7", "timestamp": 101.0, "type": "StyleSheet", "request": ["url": "https://shop.test/css/site.css?v=2", "method": "GET", "headers": [:]]])
        log.apply("Network.responseReceived", ["requestId": "0.7", "timestamp": 101.1, "type": "StyleSheet", "response": ["status": 200.0, "statusText": "", "mimeType": "text/css", "headers": [:], "source": "disk-cache"]])
        log.apply("Network.loadingFinished", ["requestId": "0.7", "timestamp": 101.2, "metrics": ["responseBodyBytesReceived": 900.0, "responseHeaderBytesReceived": 100.0]])
        let css = log.requests[2]
        check(css.kind == .stylesheet && css.fromCache && css.size == 1000, "WebKit's type, cache source and metrics are read")
        check(css.name == "site.css?v=2" && css.host == "shop.test", "a request is named by the end of its address")

        log.apply("Network.requestWillBeSent", ["requestId": "9", "timestamp": 102.0, "type": "Fetch", "request": ["url": "https://api.test/prices", "method": "POST", "headers": [:]]])
        log.apply("Network.loadingFailed", ["requestId": "9", "timestamp": 102.5, "errorText": "net::ERR_FAILED", "canceled": false])
        check(log.requests[3].failure == "net::ERR_FAILED" && log.requests[3].kind == .fetch && log.requests[3].method == "POST", "a failed fetch keeps its error")
        // WebKit sometimes times the finish before the response; Chromium reports its memory cache in an event of its own.
        log.apply("Network.requestWillBeSent", ["requestId": "10", "timestamp": 103.0, "type": "Script", "request": ["url": "https://shop.test/app.js", "method": "GET", "headers": [:]]])
        log.apply("Network.requestServedFromCache", ["requestId": "10"])
        log.apply("Network.responseReceived", ["requestId": "10", "timestamp": 103.3, "type": "Script", "response": ["status": 200.0, "mimeType": "text/javascript", "headers": [:]]])
        log.apply("Network.loadingFinished", ["requestId": "10", "timestamp": 102.9, "encodedDataLength": 0.0])
        check(near(log.requests[4].end, 3.3) && log.requests[4].fromCache, "a request never ends before its response; the memory cache counts as cache")
        log.apply("Network.requestWillBeSent", ["requestId": "11", "timestamp": 104.0, "type": "Document", "request": ["url": "https://shop.test/cart", "method": "GET", "headers": [:]]])
        log.apply("Network.loadingFailed", ["requestId": "11", "timestamp": 104.1, "errorText": "", "canceled": true])
        log.apply("Network.loadingFinished", ["requestId": "unknown", "timestamp": 103.0])
        check(log.requests.count == 5, "events for requests never seen are ignored, and a page load cancelled before any response is dropped")

        // Two devices: only the phone loads the small image.
        var phone = NetworkLog(), laptop = NetworkLog()
        for (index, url) in ["https://shop.test/", "https://shop.test/hero-small.jpg"].enumerated() {
            phone.apply("Network.requestWillBeSent", ["requestId": "\(index)", "timestamp": 1.0, "type": "Image", "request": ["url": url, "method": "GET", "headers": [:]]])
        }
        laptop.apply("Network.requestWillBeSent", ["requestId": "0", "timestamp": 1.0, "type": "Document", "request": ["url": "https://shop.test/", "method": "GET", "headers": [:]]])
        check(NetworkLog.uneven(["phone": phone, "laptop": laptop]) == ["https://shop.test/hero-small.jpg": ["phone"]], "requests only some devices make are found")
        // Timing, in each engine's shape, and what a reused connection leaves out.
        let chromiumTiming = NetworkRequest.Timing(["requestTime": 100.0, "dnsStart": 2.0, "dnsEnd": 12.0, "connectStart": 12.0, "connectEnd": 60.0, "sslStart": 30.0, "sslEnd": 60.0, "sendStart": 61.0, "sendEnd": 61.5, "receiveHeadersEnd": 141.0])
        check(chromiumTiming.map { [$0.queued, $0.dns, $0.connect, $0.tls, $0.waiting] } == [2, 10, 18, 30, 80], "Chromium's timing splits into its parts")
        let webKitTiming = NetworkRequest.Timing(["startTime": 5.0, "domainLookupStart": -1.0, "domainLookupEnd": -1.0, "connectStart": -1.0, "connectEnd": -1.0, "secureConnectionStart": -1.0, "requestStart": 3.0, "responseStart": 43.0])
        check(webKitTiming.map { [$0.queued, $0.dns, $0.connect, $0.tls, $0.waiting] } == [3, nil, nil, nil, 40], "a reused connection has no DNS, connect or TLS")
        check(NetworkRequest.Timing(nil) == nil && NetworkRequest.Timing(["requestTime": 1.0]) == nil, "no timing without a first byte")

        // A request as curl, quoted for the shell, and its query.
        var post = NetworkRequest(id: "p", url: "https://api.test/cart?id=7&q=a%20b", method: "POST", kind: .fetch, start: 0)
        post.requestHeaders = ["Content-Type": "application/json", "X-Note": "it's", "Content-Length": "12", "Accept-Encoding": "gzip, br"]
        post.requestBody = #"{"sku":"A1"}"#
        check(post.curl == #"curl 'https://api.test/cart?id=7&q=a%20b' -X POST -H 'Content-Type: application/json' -H 'X-Note: it'\''s' --data-raw '{"sku":"A1"}' --compressed"#, "curl repeats the request, safely quoted, and leaves the length and encodings to curl")
        check(post.query.map { "\($0.name)=\($0.value)" } == ["id=7", "q=a b"], "the query is read name by name")
        var withCookies = NetworkRequest(id: "c", url: "https://shop.test/", method: "GET", kind: .document, start: 0)
        withCookies.requestHeaders = ["Cookie": "sid=abc; theme=dark;flag"]
        withCookies.responseHeaders = ["set-cookie": "sid=xyz; Path=/; HttpOnly\nlang=th"]
        check(withCookies.sentCookies == [.init(name: "sid", value: "abc"), .init(name: "theme", value: "dark"), .init(name: "flag", value: "")], "sent cookies are read from the Cookie header")
        check(withCookies.setCookies == [.init(name: "sid", value: "xyz", attributes: "Path=/; HttpOnly"), .init(name: "lang", value: "th")], "set cookies are read line by line, with what follows them")
        // Chromium's extra headers, before and after the request they belong to.
        var extra = NetworkLog()
        extra.apply("Network.requestWillBeSentExtraInfo", ["requestId": "e", "headers": ["Cookie": "sid=abc"]])
        extra.apply("Network.requestWillBeSent", ["requestId": "e", "timestamp": 1.0, "type": "Fetch", "request": ["url": "https://shop.test/api", "method": "GET", "headers": ["Accept": "*/*"]]])
        extra.apply("Network.responseReceived", ["requestId": "e", "timestamp": 1.1, "type": "Fetch", "response": ["status": 200.0, "mimeType": "application/json", "headers": ["Content-Type": "application/json"]]])
        extra.apply("Network.responseReceivedExtraInfo", ["requestId": "e", "headers": ["Content-Type": "application/json", "Set-Cookie": "cart=7; Path=/"]])
        check(extra.requests[0].requestHeaders == ["Accept": "*/*", "Cookie": "sid=abc"] && extra.requests[0].sentCookies.map(\.name) == ["sid"], "extra request headers that came first are added")
        check(extra.requests[0].setCookies.map(\.name) == ["cart"], "extra response headers that came after are added")
        // JSON keeps its members in the order written.
        let json = JSONValue(#"{"zeta": 1, "alpha": [true, null, -2.5e3], "mid": {"b": "x\"y\u00e9\ud83d\ude00", "a": {}}}"#)
        check(json == .object([.init(key: "zeta", value: .number("1")), .init(key: "alpha", value: .array([.bool(true), .null, .number("-2.5e3")])), .init(key: "mid", value: .object([.init(key: "b", value: .string("x\"yé😀")), .init(key: "a", value: .object([]))]))]), "members keep their order; escapes and pairs are read")
        check(JSONValue("[1, 2") == nil && JSONValue("{\"a\" 1}") == nil && JSONValue("1 2") == nil && JSONValue("nul") == nil, "what isn't JSON gives nothing")
        check(JSONValue(" \"text\" ") == .string("text") && JSONValue("[]") == .array([]), "a lone value or an empty list is JSON")
        print("Network checks passed.")
    }

    static func near(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 0.000_001 } ?? false
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
