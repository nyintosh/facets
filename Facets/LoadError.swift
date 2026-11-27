import Foundation

/// A page that couldn't load, said the way Safari says it.
struct LoadError: Equatable {
    enum Reason: Equatable {
        case serverNotFound, offline, refused, timedOut
        case other(String)
    }

    let reason: Reason
    let url: URL

    var title: String {
        switch reason {
        case .serverNotFound: "Can’t Find the Server"
        case .offline: "You Are Not Connected to the Internet"
        case .refused, .timedOut: "Can’t Connect to the Server"
        case .other: "Can’t Open the Page"
        }
    }

    var detail: String {
        let host = url.host() ?? url.absoluteString
        return switch reason {
        case .serverNotFound: "Facets can’t open the page because it can’t find the server “\(host)”."
        case .offline: "This page can’t be displayed because your computer is offline."
        case .refused: "Facets can’t open the page because “\(host)” refused the connection."
        case .timedOut: "Facets can’t open the page because “\(host)” didn’t respond in time."
        case .other(let description): "Facets can’t open “\(url.absoluteString)” (\(description))."
        }
    }

    /// Nil for a load that was only cancelled, by a newer one or by Stop.
    static func webKit(_ error: Error, url: URL) -> LoadError? {
        let error = error as NSError
        // WebKit's "frame load interrupted", sent when a newer navigation replaces this one.
        let interrupted = error.domain == "WebKitErrorDomain" && error.code == 102
        guard !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled), !interrupted else { return nil }
        let reason: Reason = switch (error.domain, error.code) {
        case (NSURLErrorDomain, NSURLErrorCannotFindHost), (NSURLErrorDomain, NSURLErrorDNSLookupFailed): .serverNotFound
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet): .offline
        case (NSURLErrorDomain, NSURLErrorCannotConnectToHost): .refused
        case (NSURLErrorDomain, NSURLErrorTimedOut): .timedOut
        default: .other(error.localizedDescription)
        }
        return LoadError(reason: reason, url: url)
    }

    /// Nil for Chromium's ERR_ABORTED (-3), a load that a newer one replaced.
    static func chromium(code: Int, text: String, url: URL) -> LoadError? {
        let reason: Reason
        switch code {
        case -3: return nil
        case -105: reason = .serverNotFound
        case -106: reason = .offline
        case -102: reason = .refused
        case -118: reason = .timedOut
        default: reason = .other(text)
        }
        return LoadError(reason: reason, url: url)
    }
}
