import Foundation
import Observation
import WebKit

/// One pane: a browser on a device, turned and folded as the person left it.
struct Pane: Identifiable, Codable, Hashable {
    var id = UUID()
    var device: String
    var browser: String
    var landscape = false
    var unfolded = false
    /// Whether the mouse acts as a finger; until the person switches it, phones and tablets do.
    var touchInput: Bool?

    var usesTouch: Bool {
        touchInput ?? Device.named(device)?.touch ?? false
    }

    /// The screen the page lays out in, in points.
    var screen: CGSize {
        let base = Device.named(device).map { unfolded ? ($0.unfolded ?? $0.size) : $0.size } ?? .zero
        return landscape ? CGSize(width: base.height, height: base.width) : base
    }
}

/// The developer tools' tabs.
enum ToolTab: String, CaseIterable, Identifiable {
    case console = "Console"
    case network = "Network"

    var id: Self { self }
}

/// The window's state: the site every pane shows, the panes, and how they're shown. The panes come back on the next
/// launch, and the site too when Settings says Facets opens with the last page.
@Observable
final class Facets {
    var url: URL? {
        didSet {
            save()
            if url != oldValue {
                networkLogs = [:]
            }
            if let url, url != oldValue {
                history.visited(url)
                Simulator.follow(url, in: simulators)
            }
        }
    }
    var panes: [Pane] { didSet { save() } }
    var zoomToFit: Bool { didSet { save() } }
    /// Scrolling one pane scrolls the others to the same point of the page.
    var syncScrolling: Bool { didSet { save() } }
    /// The developer tools docked under the panes, the tab they're on, and the device they show (every device when nil).
    var showsTools: Bool {
        didSet {
            save()
            // WebKit's inspectors connect when the tools first show, and stay connected.
            if showsTools {
                webKitInspectors.values.forEach { $0.connect() }
            }
        }
    }
    var toolsTab = ToolTab.console
    var toolsDevice: Pane.ID?
    /// The simulators opened from panes, which follow the page the panes show.
    var simulators: Set<String> = []
    /// The pages this window has shown, for the History menu and window.
    let history = History(file: URL.applicationSupportDirectory.appending(path: "Facets/History.json"))
    /// Counts History › Clear History requests; the window asks how much to clear on each one.
    var clearHistoryRequests = 0

    /// Counts File › Open Location requests; the address field takes focus on each one.
    var addressRequests = 0
    /// Counts View › Arrange Panes requests; the window, which knows its size, arranges on each one.
    var arrangeRequests = 0
    /// Each loading pane's progress, from 0 to 1. The address field shows the slowest one.
    var loadProgress: [Pane.ID: Double] = [:]
    /// The panes whose browser can go back, and forward; Back and Forward work while any can.
    var panesWithBack: Set<Pane.ID> = []
    var panesWithForward: Set<Pane.ID> = []
    /// Panes whose page couldn't load; each shows why, until its next page starts.
    var loadErrors: [Pane.ID: LoadError] = [:]
    /// Each pane's console, cleared when it opens a new page.
    var consoles: [Pane.ID: [ConsoleEntry]] = [:]
    /// Each pane's requests since the site was opened or reloaded.
    var networkLogs: [Pane.ID: NetworkLog] = [:]

    /// The pane browsers, for the toolbar's back, forward and reload.
    @ObservationIgnored var webViews: [Pane.ID: WKWebView] = [:]
    @ObservationIgnored var chromiumViews: [Pane.ID: ChromiumView] = [:]
    /// Each WebKit pane's inspector protocol; Chromium panes have theirs in their view.
    @ObservationIgnored var webKitInspectors: [Pane.ID: WebKitInspector] = [:]

    private struct Saved: Codable {
        var url: URL?
        var panes: [Pane]
        var zoomToFit: Bool
        var syncScrolling: Bool?
        var showsTools: Bool?
    }

    private static let storageKey = "facets"

    init() {
        let saved = UserDefaults.standard.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        url = StartPage.current == .lastPage ? saved?.url : nil
        zoomToFit = saved?.zoomToFit ?? true
        syncScrolling = saved?.syncScrolling ?? false
        showsTools = saved?.showsTools ?? false
        // Saved panes whose device or browser is no longer offered are dropped; with none left, the defaults open.
        let panes = saved?.panes.filter { Device.named($0.device)?.platform.browsers.contains($0.browser) == true } ?? []
        self.panes = panes.isEmpty ? DeviceDefaults.devices.compactMap(Self.pane) : panes
    }

    private func save() {
        let saved = Saved(url: url, panes: panes, zoomToFit: zoomToFit, syncScrolling: syncScrolling, showsTools: showsTools)
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.storageKey)
    }

    /// Opens what was typed in the address field: a site, a local server, or a search.
    func open(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        url = Self.url(for: value)
    }

    static func url(for value: String) -> URL? {
        if value.contains("://") || value.hasPrefix("about:") { return URL(string: value) }
        if value.range(of: #"^(localhost|127\.0\.0\.1|\[::1\])(:|/|$)"#, options: .regularExpression) != nil {
            return URL(string: "http://\(value)")
        }
        // Like Safari, text that isn't a website name is searched for.
        if value.contains(where: \.isWhitespace) || !value.contains(".") {
            return URL(string: SearchEngine.current.searchURL + (value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value))
        }
        return URL(string: "https://\(value)")
    }

    /// A device opens in the browser Settings chose for its kind of device.
    private static func pane(_ device: String) -> Pane? {
        Device.named(device).map { Pane(device: device, browser: $0.platform.defaultBrowser) }
    }

    func addPane(_ device: String) {
        if let pane = Self.pane(device) { panes.append(pane) }
    }

    func addDefaultDevices() {
        panes += DeviceDefaults.devices.compactMap(Self.pane)
    }

    /// Settings › Privacy: every cookie and cache, in WebKit and in Chromium.
    func removeCookiesAndCaches(then done: @escaping () -> Void) {
        let types: Set<String> = [WKWebsiteDataTypeCookies, WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache]
        Task {
            await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast)
            await Chromium.removeCookiesAndCaches()
            done()
        }
    }

    func goBack() {
        networkLogs = [:]
        webViews.values.forEach { $0.goBack() }
        chromiumViews.values.forEach { $0.goBack() }
    }

    func goForward() {
        networkLogs = [:]
        webViews.values.forEach { $0.goForward() }
        chromiumViews.values.forEach { $0.goForward() }
    }

    func reload() {
        networkLogs = [:]
        webViews.values.forEach { $0.reload() }
        chromiumViews.values.forEach { $0.reload() }
    }

    func reloadFromOrigin() {
        networkLogs = [:]
        webViews.values.forEach { $0.reloadFromOrigin() }
        chromiumViews.values.forEach { $0.reloadFromOrigin() }
    }

    func stopLoading() {
        webViews.values.forEach { $0.stopLoading() }
        chromiumViews.values.forEach { $0.stopLoading() }
    }

    func loadingChanged(_ pane: Pane.ID, progress: Double, loading: Bool) {
        loadProgress[pane] = loading ? progress : nil
    }

    func historyChanged(_ pane: Pane.ID, canGoBack: Bool, canGoForward: Bool) {
        if canGoBack { panesWithBack.insert(pane) } else { panesWithBack.remove(pane) }
        if canGoForward { panesWithForward.insert(pane) } else { panesWithForward.remove(pane) }
    }

    /// A pane's page reported its title; the site's place in the history takes it.
    func titleChanged(_ title: String) {
        if let url {
            history.titled(url, title)
        }
    }

    /// What a pane's page script reports.
    func received(_ message: PaneMessage, from pane: Pane.ID) {
        switch message {
        case .logged(let entry):
            log(entry, in: pane)
        case .scrolled(let ratio):
            guard syncScrolling else { return }
            let script = PaneScript.scroll(to: ratio)
            for (id, webView) in webViews where id != pane {
                webView.evaluateJavaScript(script)
            }
            for (id, view) in chromiumViews where id != pane {
                view.sendDevToolsMethod("Runtime.evaluate", params: ["expression": script])
            }
        }
    }

    /// Opens the pane engine's own inspector in a window of its own: Chrome DevTools for a Chromium pane, Web Inspector
    /// for a WebKit pane.
    func inspect(_ pane: Pane.ID) {
        if let view = chromiumViews[pane] {
            view.showDevTools()
        } else {
            webKitInspectors[pane]?.show()
        }
    }

    /// An inspector protocol event from a pane's page, in either engine.
    func inspectorEvent(_ method: String, _ params: [String: Any], from pane: Pane.ID) {
        if method.hasPrefix("Network.") {
            networkLogs[pane, default: NetworkLog()].apply(method, params)
        }
    }

    /// Sends an inspector protocol command to a pane's page, in either engine; `reply` gets its result, or nil.
    func inspector(_ pane: Pane.ID, send method: String, params: [String: Any] = [:], reply: @escaping ([String: Any]?) -> Void) {
        if let view = chromiumViews[pane] {
            view.sendDevToolsMethod(method, params: params) { success, result in
                reply(success ? (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any] : nil)
            }
        } else if let inspector = webKitInspectors[pane] {
            inspector.send(method, params: params, reply: reply)
        } else {
            reply(nil)
        }
    }

    /// Opens the developer tools on a tab, for one device (from its bar) or every device.
    func showTools(_ tab: ToolTab, for pane: Pane.ID?) {
        toolsTab = tab
        toolsDevice = pane
        showsTools = true
    }

    func log(_ entry: ConsoleEntry, in pane: Pane.ID) {
        consoles[pane, default: []].append(entry)
        if consoles[pane, default: []].count > ConsoleEntry.limit {
            consoles[pane]?.removeFirst()
        }
    }

    /// Runs JavaScript in one pane's page, from its console's prompt, and logs what it returns.
    func run(_ code: String, in pane: Pane.ID) {
        log(ConsoleEntry(level: .input, text: code), in: pane)
        if let webView = webViews[pane] {
            Task {
                do {
                    let value = try await webView.callAsyncJavaScript(PaneScript.run, arguments: ["code": code], contentWorld: .page)
                    log(ConsoleEntry(level: .result, text: value.map { "\($0)" } ?? "undefined"), in: pane)
                } catch {
                    let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
                    log(ConsoleEntry(level: .error, text: message), in: pane)
                }
            }
        }
        chromiumViews[pane]?.sendDevToolsMethod("Runtime.evaluate", params: ["expression": code, "replMode": true, "includeCommandLineAPI": true]) { [weak self] _, result in
            self?.log(ConsoleEntry.devToolsResult(result), in: pane)
        }
    }

    /// Loads the failed page again in that pane only.
    func retry(_ pane: Pane.ID) {
        guard let url = loadErrors[pane]?.url else { return }
        loadErrors[pane] = nil
        webViews[pane]?.load(URLRequest(url: url))
        chromiumViews[pane]?.load(url)
    }

    /// The site, as the address field shows it until it's focused.
    var siteName: String? {
        guard let url else { return nil }
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
