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
    /// A screen size an agent chose (MCP) in place of the device's, in points, upright; it goes with the device.
    var customScreen: CGSize?

    var usesTouch: Bool {
        touchInput ?? Device.named(device)?.touch ?? false
    }

    /// The screen the page lays out in, in points.
    var screen: CGSize {
        let base = customScreen ?? Device.named(device).map { unfolded ? ($0.unfolded ?? $0.size) : $0.size } ?? .zero
        return landscape ? CGSize(width: base.height, height: base.width) : base
    }
}

/// The developer tools' tabs.
enum ToolTab: String, CaseIterable, Identifiable {
    case elements = "Elements"
    case console = "Console"
    case network = "Network"
    case application = "Application"
    case sources = "Sources"
    case performance = "Performance"
    case audits = "Audits"

    var id: Self { self }
}

/// The window's state: the site every pane shows, the panes, and how they're shown. The panes come back on the next
/// launch, and the site too when Settings says Facets opens with the last page. Each tab has its own.
@Observable
final class Facets: Identifiable {
    let id: UUID
    var url: URL? {
        didSet {
            save()
            if url != route {
                route = nil
            }
            if url != revisited {
                revisited = nil
                movingInHistory = false
            }
            if url != oldValue {
                // A single-page app's move keeps the requests: its page stays.
                if route == nil {
                    clearNetworkLogs()
                }
                // An audit belongs to the page it ran on.
                auditResults = [:]
                auditFailures = []
                auditedURL = nil
            }
            if url != nil {
                closedPage = nil
            }
            if let url, url != oldValue {
                // Back and Forward add nothing to the history.
                if url != revisited && !reopening {
                    history.visited(url)
                }
                Simulator.follow(url, in: simulators)
            }
        }
    }
    var panes: [Pane] { didSet { save() } }

    /// A pane's name in the developer tools: its device, with its browser when the tab has that device in another
    /// browser too ("Pixel 10 · Firefox").
    func name(of pane: Pane) -> String {
        panes.contains { $0.device == pane.device && $0.browser != pane.browser } ? "\(pane.device) · \(pane.browser)" : pane.device
    }
    var zoomToFit: Bool { didSet { save() } }
    /// Scrolling one pane scrolls the others to the same point of the page.
    var syncScrolling: Bool { didSet { save() } }
    /// Clicking or typing in one pane's page does the same in the others, where their page has that element.
    var syncInteractions: Bool { didSet { save() } }
    /// The address a single-page app moved to in one pane (`pushState`): the other panes move there in the page, as
    /// their own app would, rather than load it again.
    @ObservationIgnored var route: URL?
    /// An agent (MCP) works in this tab: WebKit panes' inspectors connect as they're made, as with the tools open,
    /// so their requests, cookies and network activity can be read, and their pages keep running while covered.
    @ObservationIgnored var agentAttached = false {
        didSet {
            if agentAttached {
                webKitInspectors.values.forEach { $0.connect() }
                webViews.values.forEach { $0.ignoreWindowOcclusion() }
            }
        }
    }
    /// The page Back or Forward took the panes to: the address field shows it, and the panes, there already, don't
    /// load it again. Until the first pane reports where it went, `movingInHistory` is set.
    @ObservationIgnored var revisited: URL?
    @ObservationIgnored private var movingInHistory = false
    /// The page Back closed from the first page, as Safari goes back to its start page; Forward opens it again.
    private(set) var closedPage: URL?
    @ObservationIgnored private var reopening = false
    /// The developer tools docked under the panes, the tab they're on, and the device they show (every device when nil).
    var showsTools: Bool {
        didSet {
            save()
            // WebKit's inspectors connect when the tools first show, and stay connected; so do the debuggers.
            if showsTools {
                webKitInspectors.values.forEach { $0.connect() }
                panes.forEach { debug($0.id) }
            }
        }
    }
    var toolsTab = ToolTab.console
    var toolsDevice: Pane.ID?
    /// The simulators opened from panes, which follow the page the panes show.
    var simulators: Set<String> = []
    /// The pages every tab has shown, for the History menu and window.
    static let history = History(file: URL.applicationSupportDirectory.appending(path: "Facets/History.json"))
    let history = Facets.history
    /// The sites' icons, for the address field, its suggestions and the history.
    static let favicons = Favicons(folder: URL.applicationSupportDirectory.appending(path: "Facets/Favicons"))
    let favicons = Facets.favicons
    /// Counts History › Clear History requests; the window asks how much to clear on each one.
    var clearHistoryRequests = 0

    /// What every pane's page is told about its surroundings.
    var conditions = Conditions() {
        didSet {
            for pane in panes {
                applyConditions(to: pane.id)
            }
            // WebKit has no way to take a page offline.
            if conditions.network == .offline, oldValue.network != .offline, !webViews.isEmpty {
                notice = "Offline applies to Chromium devices; Safari devices stay online"
            } else if conditions.region != .system, oldValue.region != conditions.region, !webViews.isEmpty {
                notice = "\(conditions.region.rawValue)’s language and time zone apply to Chromium devices; Safari devices keep this Mac’s"
            } else if conditions.cpu != .full, oldValue.cpu != conditions.cpu, !webViews.isEmpty || !firefoxPages.isEmpty {
                let others = [webViews.isEmpty ? nil : "Safari", firefoxPages.isEmpty ? nil : "Firefox"].compactMap { $0 }.joined(separator: " and ")
                notice = "CPU throttling applies to Chromium devices; \(others) devices run at full speed"
            } else if conditions.reducedMotion, !oldValue.reducedMotion, !firefoxPages.isEmpty {
                notice = "Reduce Motion applies to Safari and Chromium devices; Firefox devices keep this Mac’s setting"
            } else if conditions.network != .full, conditions.network != .offline, oldValue.network != conditions.network, !firefoxPages.isEmpty {
                notice = "\(conditions.network.rawValue) applies to Safari and Chromium devices; Firefox devices load at full speed"
            }
        }
    }
    /// The route every device moves along while one is set (Simulate Route), the seconds travelled on it, whether it
    /// moves on, and how many times faster than real time.
    var simulatedRoute: Route?
    var routeElapsed = 0.0
    var routePlaying = false
    var routeRate = 1.0
    @ObservationIgnored var routeMoves: Task<Void, Never>?
    /// Each device's page as it was when Take Before was last pressed, as PNG data, and when that was.
    @ObservationIgnored var befores: [Pane.ID: Data] = [:]
    var beforeTaken: Date?
    /// What the app just did, said briefly over the panes (a screenshot copied or saved); it goes by itself.
    var notice: String?
    /// Counts File › Open Location requests; the address field takes focus on each one.
    var addressRequests = 0
    /// Counts requests for the developer tools to take all the height the panes aren't using.
    var fitToolsRequests = 0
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
    /// Where each tab is, kept while other tabs show, as in Chrome DevTools: each device's Elements and Sources, and
    /// the request selected in Network.
    var elementsPlaces: [Pane.ID: ElementsPlace] = [:]
    var sourcesPlaces: [Pane.ID: SourcesPlace] = [:]
    var networkSelection: String?
    /// Keep the console and the requests when a new page opens, as Chrome DevTools' Preserve Log does.
    var preservesLog = false
    /// Every pane loads everything from the network, as Chrome DevTools' Disable Cache does while the tools show.
    var disablesCache = false {
        didSet {
            for pane in panes {
                applyCacheSetting(to: pane.id)
            }
        }
    }
    /// A script and line to show in the Sources tab, asked for from a console line; the tab shows it and clears this.
    var revealedSource: (pane: Pane.ID, url: String, line: Int)?
    /// What was run from the console's prompt, oldest first, for the arrow keys to bring back.
    @ObservationIgnored var consoleHistory: [String] = []
    /// Each pane's document, once the Elements tab has asked for it; gone when the page loads another.
    var domTrees: [Pane.ID: DOMTree] = [:]
    /// Each pane's scripts and, while its page is stopped in the debugger, where it stopped.
    var scripts: [Pane.ID: [SourceScript]] = [:]
    var pauses: [Pane.ID: Pause] = [:]
    /// The breakpoints, set on every device.
    private(set) var breakpoints: [Breakpoint] = []
    /// Whether a page also stops where it throws an error nothing catches.
    var pausesOnExceptions = false {
        didSet {
            debuggedPanes.forEach(setPauseOnExceptions)
        }
    }
    /// Chromium panes whose debugger is on, and each pane's own id for each breakpoint, for removing it.
    @ObservationIgnored private var debuggedPanes: Set<Pane.ID> = []
    @ObservationIgnored private var breakpointIDs: [Pane.ID: [Breakpoint: String]] = [:]
    /// Styles changed in the Elements tab, applied on every device until removed.
    var styleChanges: [StyleChange] = [] {
        didSet {
            for pane in panes {
                applyStyleChanges(to: pane.id)
            }
        }
    }
    /// Panes whose script time is being recorded, and for WebKit panes what to call when the recording comes back.
    var profiling: Set<Pane.ID> = []
    /// Each pane's last recording, kept until the next Record so it outlives switching tabs, as in Chrome DevTools.
    var recordedProfiles: [Pane.ID: CPUProfile] = [:]
    var recordedTimelines: [Pane.ID: PageTimeline] = [:]
    /// The Audits tab's last run, kept here so it outlives switching tabs: what each device breaks, the devices still
    /// being checked and those that couldn't be, and the page it ran on.
    var auditResults: [Pane.ID: [AuditIssue]] = [:]
    var auditsRunning: Set<Pane.ID> = []
    var auditFailures: Set<Pane.ID> = []
    var auditedURL: URL?
    @ObservationIgnored private var profileReplies: [Pane.ID: (CPUProfile) -> Void] = [:]
    /// A WebKit pane's timeline as its recording comes in, record by record; for a Chromium pane, its page's counts
    /// of time at the start of the recording, to take from the counts at its end.
    @ObservationIgnored private var timelines: [Pane.ID: PageTimeline] = [:]
    @ObservationIgnored private var metricsAtStart: [Pane.ID: [String: Any]] = [:]
    /// Panes waiting for an element to be clicked on their page, and for each pane the element last picked that way.
    var picking: Set<Pane.ID> = []
    var picked: [Pane.ID: Int] = [:]
    /// Chromium panes whose DOM, CSS and Overlay domains are on, and each pane's style sheets by id, for naming where
    /// a rule is written.
    @ObservationIgnored var inspectedDocuments: Set<Pane.ID> = []
    /// Counts each pane's pages, so a document asked for from one page isn't taken for the next page's.
    @ObservationIgnored private(set) var pageCounts: [Pane.ID: Int] = [:]
    @ObservationIgnored var styleSheets: [Pane.ID: [String: String]] = [:]

    /// The pane browsers, for the toolbar's back, forward and reload.
    @ObservationIgnored var webViews: [Pane.ID: WKWebView] = [:]
    @ObservationIgnored var chromiumViews: [Pane.ID: ChromiumView] = [:]
    /// Firefox panes' pages, each a window of the Firefox that Facets drives.
    @ObservationIgnored var firefoxPages: [Pane.ID: FirefoxPage] = [:]
    /// Each WebKit pane's inspector protocol; Chromium panes have theirs in their view.
    @ObservationIgnored var webKitInspectors: [Pane.ID: WebKitInspector] = [:]

    struct Saved: Codable {
        var url: URL?
        var panes: [Pane]
        var zoomToFit: Bool
        var syncScrolling: Bool?
        var syncInteractions: Bool?
        var showsTools: Bool?
    }

    init(id: UUID) {
        self.id = id
        let saved = Session.load().tabs[id]
        url = StartPage.current == .lastPage ? saved?.url : nil
        zoomToFit = saved?.zoomToFit ?? true
        syncScrolling = saved?.syncScrolling ?? false
        syncInteractions = saved?.syncInteractions ?? false
        showsTools = saved?.showsTools ?? false
        // Saved panes whose device is no longer offered are dropped; a browser no longer offered becomes the platform's
        // default, as when a pane switches to a device without its browser. With no panes left, the defaults open.
        let panes = saved?.panes.compactMap { saved -> Pane? in
            guard let platform = Device.named(saved.device)?.platform else { return nil }
            var pane = saved
            if !platform.browsers.contains(pane.browser) {
                pane.browser = platform.defaultBrowser
            }
            return pane
        } ?? []
        self.panes = panes.isEmpty ? DeviceDefaults.devices.compactMap(Self.pane) : panes
    }

    private func save() {
        var session = Session.load()
        session.tabs[id] = Saved(url: url, panes: panes, zoomToFit: zoomToFit, syncScrolling: syncScrolling, syncInteractions: syncInteractions, showsTools: showsTools)
        session.store()
    }

    /// Opens what was typed in the address field: a site, a local server, or a search.
    func open(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let target = Self.url(for: value)
        // As in Safari, opening the page that's open loads it again: on every pane, wherever each has gone since.
        if let target, target == url {
            let script = "location.assign(\(StorageItem.quoted(target.absoluteString)))"
            webViews.values.forEach { $0.evaluateJavaScript(script) }
            chromiumViews.values.forEach { $0.sendDevToolsMethod("Runtime.evaluate", params: ["expression": script]) }
            firefoxPages.values.forEach { $0.evaluate(script) { _ in } }
        } else {
            url = target
        }
    }

    static func url(for value: String) -> URL? {
        // Like Safari, a path opens the file there.
        if value.hasPrefix("/") { return URL(fileURLWithPath: value) }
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
    static func removeCookiesAndCaches(then done: @escaping () -> Void) {
        let types: Set<String> = [WKWebsiteDataTypeCookies, WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache]
        Task {
            await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast)
            await Chromium.removeCookiesAndCaches()
            done()
        }
    }

    /// Clears the open site's data on every device, as Chrome DevTools' Clear Site Data does: its cookies, storage,
    /// IndexedDB and caches, and nothing of other sites.
    func clearSiteData(then done: @escaping () -> Void) {
        guard let host = url?.host(), let scheme = url?.scheme, let origin = url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }).map({ "\(scheme)://\(host)\($0.port.map { ":\($0)" } ?? "")" }) else { return }
        for pane in chromiumViews.keys {
            inspector(pane, send: "Storage.clearDataForOrigin", params: ["origin": origin, "storageTypes": "all"]) { _ in }
        }
        Task {
            // WebKit keeps a site's data under its registrable domain, as "example.com" for "www.example.com".
            let store = WKWebsiteDataStore.default()
            let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
            let site = records.filter { host == $0.displayName || host.hasSuffix("." + $0.displayName) }
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: site)
            done()
        }
    }

    /// The site asking for the device's location, as Safari asks: once for each site, the answer going to every
    /// pane of the tab, and kept while the tab is open.
    var locationRequest: String?
    @ObservationIgnored private var locationReplies: [String: [(Bool) -> Void]] = [:]
    @ObservationIgnored private var locationAnswers: [String: Bool] = [:]

    func askLocation(for origin: String, reply: @escaping (Bool) -> Void) {
        if let answer = locationAnswers[origin] {
            return reply(answer)
        }
        locationReplies[origin, default: []].append(reply)
        if locationRequest == nil {
            locationRequest = origin
        }
    }

    func answerLocation(_ allowed: Bool) {
        guard let origin = locationRequest else { return }
        locationAnswers[origin] = allowed
        locationReplies.removeValue(forKey: origin)?.forEach { $0(allowed) }
        locationRequest = locationReplies.keys.first
    }

    /// A pane's page is at a new address. After Back or Forward, the first pane to get there gives the address field
    /// its page.
    func addressChanged(_ address: URL, in pane: Pane.ID) {
        guard movingInHistory, address.scheme != "about" else { return }
        movingInHistory = false
        revisited = address
        url = address
    }

    /// Back works while any pane can go back, or from the first page to no page, the panes showing their blueprints.
    var canGoBack: Bool {
        !panesWithBack.isEmpty || url != nil
    }

    var canGoForward: Bool {
        !panesWithForward.isEmpty || (url == nil && closedPage != nil)
    }

    func goBack() {
        if panesWithBack.isEmpty, let page = url {
            url = nil
            closedPage = page
            return
        }
        movingInHistory = !panesWithBack.isEmpty
        clearNetworkLogs()
        webViews.values.forEach { $0.goBack() }
        chromiumViews.values.forEach { $0.goBack() }
        firefoxPages.values.forEach { $0.goBack() }
    }

    func goForward() {
        if url == nil, let page = closedPage {
            reopening = true
            url = page
            reopening = false
            return
        }
        movingInHistory = !panesWithForward.isEmpty
        clearNetworkLogs()
        webViews.values.forEach { $0.goForward() }
        chromiumViews.values.forEach { $0.goForward() }
        firefoxPages.values.forEach { $0.goForward() }
    }

    func reload() {
        clearNetworkLogs()
        webViews.values.forEach { $0.reload() }
        chromiumViews.values.forEach { $0.reload() }
        firefoxPages.values.forEach { $0.reload() }
    }

    func reloadFromOrigin() {
        clearNetworkLogs()
        webViews.values.forEach { $0.reloadFromOrigin() }
        chromiumViews.values.forEach { $0.reloadFromOrigin() }
        firefoxPages.values.forEach { $0.reload(ignoringCache: true) }
    }

    func stopLoading() {
        webViews.values.forEach { $0.stopLoading() }
        chromiumViews.values.forEach { $0.stopLoading() }
        firefoxPages.values.forEach { $0.stopLoading() }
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

    /// A pane's page has loaded: its site's icon is found there, for the lists that show the site.
    func findIcon(in pane: Pane.ID) {
        guard let page = url else { return }
        evaluate(Favicons.script, in: pane) { [weak self] value in
            if let address = value as? String, let icon = URL(string: address), self?.url == page {
                self?.favicons.fetch(icon, for: page)
            }
        }
    }

    /// What a pane's page script reports.
    func received(_ message: PaneMessage, from pane: Pane.ID) {
        switch message {
        case .logged(let entry):
            log(entry, in: pane)
        case .scrolled(let ratio):
            if syncScrolling {
                run(PaneScript.scroll(to: ratio), besides: pane)
            }
        case .routed(let url):
            route = url
            self.url = url
        case .followed(let url):
            self.url = url
        case .clicked(let selector):
            if syncInteractions {
                run(PaneScript.click(selector), besides: pane)
            }
        case .typed(let selector, let value, let checked):
            if syncInteractions {
                run(PaneScript.type(value, checked: checked, in: selector), besides: pane)
            }
        case .locationWanted(let id, let origin):
            // A route or a place from Conditions answers at once, as it does in Chromium.
            if let position = emulatedLocation {
                webViews[pane]?.evaluateJavaScript(PaneScript.located(id, at: position))
                return
            }
            askLocation(for: origin) { [weak self] allowed in
                guard allowed else {
                    self?.webViews[pane]?.evaluateJavaScript(PaneScript.notLocated(id, code: 1, message: "User denied Geolocation"))
                    return
                }
                DeviceLocation.shared.locate { location in
                    let script = location.map { PaneScript.located(id, at: Position(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, accuracy: $0.horizontalAccuracy)) }
                        ?? PaneScript.notLocated(id, code: 2, message: "Position unavailable")
                    self?.webViews[pane]?.evaluateJavaScript(script)
                }
            }
        }
    }

    /// Runs a page script's call in every pane's page but one.
    private func run(_ script: String, besides pane: Pane.ID) {
        for (id, webView) in webViews where id != pane {
            webView.evaluateJavaScript(script)
        }
        for (id, view) in chromiumViews where id != pane {
            view.sendDevToolsMethod("Runtime.evaluate", params: ["expression": script])
        }
        for (id, page) in firefoxPages where id != pane {
            page.evaluate(script) { _ in }
        }
    }

    /// Opens the pane engine's own inspector in a window of its own: Chrome DevTools for a Chromium pane, Web Inspector
    /// for a WebKit pane. Firefox runs hidden, with no tools of its own to open.
    func openInspector(_ pane: Pane.ID) {
        if let view = chromiumViews[pane] {
            view.showDevTools()
        } else {
            webKitInspectors[pane]?.show()
        }
    }

    /// How long a resumed device must run on before the tools leave it for one still stopped.
    private static let resumeSettle: Duration = .milliseconds(300)

    /// An inspector protocol event from a pane's page, in either engine.
    func inspectorEvent(_ method: String, _ params: [String: Any], from pane: Pane.ID) {
        if method.hasPrefix("Network.") {
            // The touch layer's own cursor image isn't a request of the site's.
            if method == "Network.requestWillBeSent", ((params["request"] as? [String: Any])?["url"] as? String)?.removingPercentEncoding == PaneScript.touchCursorAddress {
                return
            }
            networkLogs[pane, default: NetworkLog()].apply(method, params)
        } else if method == "Debugger.scriptParsed" {
            // WebKit names code run in a page (by the app, the console or an agent) by the page's own address, from
            // its very start; the page's own scripts start after their `<script>` tag.
            let page = webViews[pane]?.url.map { $0.absoluteString.prefix { $0 != "#" } }
            let runInPage = page != nil && (params["url"] as? String)?.prefix { $0 != "#" } == page
                && (params["startLine"] as? NSNumber)?.intValue == 0 && (params["startColumn"] as? NSNumber)?.intValue == 0
            if !runInPage, let script = SourceScript(params) {
                scripts[pane, default: []].append(script)
            }
        } else if method == "Debugger.paused" {
            // The device that stops takes the tools; the others run on.
            if let pause = Pause(params) {
                pauses[pane] = pause
                showTools(.sources, for: pane)
            }
        } else if method == "Debugger.resumed" {
            pauses[pane] = nil
            // The tools go on to a device that's still stopped, the first in the window. A step resumes and stops
            // again at once, so they wait a moment to see that this device really runs on.
            Task {
                try? await Task.sleep(for: Self.resumeSettle)
                if pauses[pane] == nil, toolsDevice == pane, let stopped = panes.first(where: { pauses[$0.id] != nil }) {
                    showTools(.sources, for: stopped.id)
                }
            }
        } else if method == "ScriptProfiler.trackingComplete" {
            profileReplies.removeValue(forKey: pane)?(CPUProfile(webKit: params, leavingOut: PaneScript.appSources))
        } else if method == "Timeline.eventRecorded", profiling.contains(pane), let record = params["record"] as? [String: Any] {
            timelines[pane, default: PageTimeline()].add(webKit: record)
        } else if method == "Overlay.inspectNodeRequested", let node = params["backendNodeId"] {
            // Chromium names the clicked element by an id the document doesn't use; asking for its node sends the
            // nodes on the way down to it.
            pick(false, in: pane)
            inspector(pane, send: "DOM.pushNodesByBackendIdsToFrontend", params: ["backendNodeIds": [node]]) { [weak self] result in
                self?.picked[pane] = ((result?["nodeIds"] as? [Any])?.first as? NSNumber)?.intValue
            }
        } else if method == "DOM.documentUpdated" {
            domTrees[pane] = nil
        } else if method.hasPrefix("DOM.") {
            domTrees[pane]?.apply(method, params)
        } else if method == "CSS.styleSheetAdded", let header = params["header"] as? [String: Any], let id = header["styleSheetId"] as? String {
            styleSheets[pane, default: [:]][id] = header["sourceURL"] as? String
        }
    }

    /// Readies a pane's debugger, for the Sources tab and for breakpoints, and gives it the breakpoints set so far:
    /// when the tools show, and for a browser made while they do. Chromium's must be turned on, and then lists the
    /// scripts already loaded; WebKit's is on from its inspector connecting. A pane whose browser isn't made yet is
    /// readied when it is.
    func debug(_ pane: Pane.ID) {
        guard chromiumViews[pane] != nil || webKitInspectors[pane] != nil, debuggedPanes.insert(pane).inserted else { return }
        if chromiumViews[pane] != nil {
            inspector(pane, send: "Debugger.enable") { _ in }
        }
        breakpoints.forEach { set($0, in: pane) }
        if pausesOnExceptions {
            setPauseOnExceptions(in: pane)
        }
    }

    /// Sets a breakpoint on every device, or removes it if it's set.
    func toggle(_ breakpoint: Breakpoint) {
        if let index = breakpoints.firstIndex(of: breakpoint) {
            breakpoints.remove(at: index)
            for pane in panes {
                if let id = breakpointIDs[pane.id]?.removeValue(forKey: breakpoint) {
                    inspector(pane.id, send: "Debugger.removeBreakpoint", params: ["breakpointId": id]) { _ in }
                }
            }
        } else {
            breakpoints.append(breakpoint)
            for pane in panes {
                // A pane readied now gets every breakpoint, this one too.
                if debuggedPanes.contains(pane.id) {
                    set(breakpoint, in: pane.id)
                } else {
                    debug(pane.id)
                }
            }
        }
    }

    private func setPauseOnExceptions(in pane: Pane.ID) {
        inspector(pane, send: "Debugger.setPauseOnExceptions", params: ["state": pausesOnExceptions ? "uncaught" : "none"]) { _ in }
    }

    private func set(_ breakpoint: Breakpoint, in pane: Pane.ID) {
        var params: [String: Any] = ["url": breakpoint.url, "lineNumber": breakpoint.line, "columnNumber": breakpoint.column]
        if !breakpoint.condition.isEmpty {
            // The same condition, where each protocol keeps it.
            if chromiumViews[pane] != nil {
                params["condition"] = breakpoint.condition
            } else {
                params["options"] = ["condition": breakpoint.condition]
            }
        }
        inspector(pane, send: "Debugger.setBreakpointByUrl", params: params) { [weak self] result in
            if let id = result?["breakpointId"] as? String, self?.breakpoints.contains(breakpoint) == true {
                self?.breakpointIDs[pane, default: [:]][breakpoint] = id
            }
        }
    }

    /// Works out an expression in a paused call of a pane's page, with that call's variables in reach; `reply` gets
    /// the value as one line and whether working it out threw an error.
    func evaluate(_ expression: String, inCall frame: String, of pane: Pane.ID, reply: @escaping (String, Bool) -> Void) {
        inspector(pane, send: "Debugger.evaluateOnCallFrame", params: ["callFrameId": frame, "expression": expression, "generatePreview": true]) { result in
            // WebKit flags a throw; Chromium gives its details.
            let threw = result?["wasThrown"] as? Bool == true || result?["exceptionDetails"] != nil
            reply(ScopeVariable.text(of: result?["result"] as? [String: Any] ?? [:]), threw)
        }
    }

    /// A pane's page gave way to a new one: its scripts and any stop belong to the old page; the styles changed in
    /// the Elements tab go onto the new one.
    func pageCommitted(_ pane: Pane.ID) {
        if preservesLog {
            log(ConsoleEntry(level: .info, text: "Navigated to \(url?.absoluteString ?? "a new page")"), in: pane)
        } else {
            consoles[pane] = nil
        }
        scripts[pane] = nil
        pauses[pane] = nil
        // The Elements tab asks for the new page's document when it next shows this pane.
        pageCounts[pane, default: 0] += 1
        domTrees[pane] = nil
        // The old page's elements and scripts are gone; the open folders, named by address, stay.
        elementsPlaces[pane] = nil
        sourcesPlaces[pane]?.scriptID = nil
        if !styleChanges.isEmpty {
            applyStyleChanges(to: pane)
        }
    }

    /// A pane is gone, with everything the tools kept for it.
    func forgetTools(for pane: Pane.ID) {
        networkLogs[pane] = nil
        elementsPlaces[pane] = nil
        sourcesPlaces[pane] = nil
        domTrees[pane] = nil
        styleSheets[pane] = nil
        inspectedDocuments.remove(pane)
        scripts[pane] = nil
        pauses[pane] = nil
        debuggedPanes.remove(pane)
        breakpointIDs[pane] = nil
        picking.remove(pane)
        picked[pane] = nil
        profiling.remove(pane)
        recordedProfiles[pane] = nil
        recordedTimelines[pane] = nil
        auditResults[pane] = nil
        auditsRunning.remove(pane)
        auditFailures.remove(pane)
        profileReplies[pane] = nil
        timelines[pane] = nil
        metricsAtStart[pane] = nil
        pageCounts[pane] = nil
    }

    /// Turns a pane's cache off or back on, in its engine's way.
    func applyCacheSetting(to pane: Pane.ID) {
        if let page = firefoxPages[pane] {
            page.disableCache(disablesCache)
        } else if chromiumViews[pane] != nil {
            inspector(pane, send: "Network.setCacheDisabled", params: ["cacheDisabled": disablesCache]) { _ in }
        } else {
            webKitInspectors[pane]?.connect()
            inspector(pane, send: "Network.setResourceCachingDisabled", params: ["disabled": disablesCache]) { _ in }
        }
    }

    private func clearNetworkLogs() {
        if !preservesLog {
            networkLogs = [:]
        }
    }

    /// An object's own properties, for the console to open it; each one that is an object can be opened in turn.
    func properties(of object: ConsoleObject, in pane: Pane.ID, reply: @escaping ([ScopeVariable]) -> Void) {
        switch object {
        case .remote(let id):
            inspector(pane, send: "Runtime.getProperties", params: ["objectId": id, "ownProperties": true]) { result in
                reply(ScopeVariable.variables(result).filter { $0.name != "__proto__" })
            }
        case .kept(let number):
            inspector(pane, send: "Runtime.evaluate", params: ["expression": "window.__facetsKept(\(number))"]) { [weak self] result in
                guard let id = (result?["result"] as? [String: Any])?["objectId"] as? String else {
                    reply([])
                    return
                }
                self?.properties(of: .remote(id), in: pane, reply: reply)
            }
        }
    }

    /// Shows a script at a line in the Sources tab, for the pane whose console named it.
    func revealSource(_ url: String, line: Int, in pane: Pane.ID) {
        showTools(.sources, for: pane)
        revealedSource = (pane, url, line)
    }

    /// Runs JavaScript in a pane's page, in either engine, and gives what it returned (text, a number or a truth value).
    func evaluate(_ script: String, in pane: Pane.ID, reply: @escaping (Any?) -> Void) {
        if let page = firefoxPages[pane] {
            page.evaluate(script, reply: reply)
        } else if let webView = webViews[pane] {
            webView.evaluateJavaScript(script) { value, _ in
                MainActor.assumeIsolated { reply(value) }
            }
        } else {
            inspector(pane, send: "Runtime.evaluate", params: ["expression": script, "returnByValue": true]) { result in
                reply((result?["result"] as? [String: Any])?["value"])
            }
        }
    }

    /// Runs JavaScript that gives a promise in a pane's page, in either engine, and gives what the promise came to.
    func evaluateAsync(_ expression: String, in pane: Pane.ID, reply: @escaping (Any?) -> Void) {
        if let page = firefoxPages[pane] {
            page.evaluate(expression, reply: reply)
        } else if let webView = webViews[pane] {
            webView.callAsyncJavaScript("return await \(expression)", arguments: [:], in: nil, in: .page) { result in
                MainActor.assumeIsolated { reply(try? result.get()) }
            }
        } else {
            inspector(pane, send: "Runtime.evaluate", params: ["expression": expression, "awaitPromise": true, "returnByValue": true]) { result in
                reply((result?["result"] as? [String: Any])?["value"])
            }
        }
    }

    /// The cookies a pane's page can use, including the ones scripts can't read.
    func cookies(in pane: Pane.ID, reply: @escaping ([SiteCookie]) -> Void) {
        let chromium = chromiumViews[pane] != nil
        inspector(pane, send: chromium ? "Network.getCookies" : "Page.getCookies") { result in
            reply(SiteCookie.cookies(result, milliseconds: !chromium))
        }
    }

    func removeCookie(_ cookie: SiteCookie, in pane: Pane.ID, then done: @escaping () -> Void) {
        if chromiumViews[pane] != nil {
            inspector(pane, send: "Network.deleteCookies", params: ["name": cookie.name, "domain": cookie.domain, "path": cookie.path]) { _ in done() }
        } else {
            // WebKit finds the cookie by an address it would be sent to.
            let host = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            inspector(pane, send: "Page.deleteCookie", params: ["cookieName": cookie.name, "url": "\(cookie.secure ? "https" : "http")://\(host)\(cookie.path)"]) { _ in done() }
        }
    }

    /// Asks a pane for its document, for the Elements tab.
    func loadDocument(_ pane: Pane.ID) {
        // Chromium sends DOM and CSS data only with their domains on; WebKit's are on from its inspector connecting.
        if chromiumViews[pane] != nil, inspectedDocuments.insert(pane).inserted {
            for domain in ["DOM", "CSS", "Overlay"] {
                inspector(pane, send: "\(domain).enable") { _ in }
            }
        }
        let page = pageCounts[pane]
        inspector(pane, send: "DOM.getDocument") { [weak self] result in
            if let root = result?["root"] as? [String: Any], self?.pageCounts[pane] == page {
                self?.domTrees[pane] = DOMTree(document: root)
            }
        }
    }

    /// Asks for a node's children; they arrive as a `DOM.setChildNodes` event.
    func requestChildren(of node: Int, in pane: Pane.ID) {
        inspector(pane, send: "DOM.requestChildNodes", params: ["nodeId": node]) { _ in }
    }

    /// Highlights an element on its pane's page, with its size and its margin, border and padding, or clears the
    /// highlight. The engine draws it over the page.
    func highlight(_ node: Int?, in pane: Pane.ID) {
        // The same commands, in the Overlay domain in Chromium and the DOM domain in WebKit.
        let domain = chromiumViews[pane] != nil ? "Overlay" : "DOM"
        if let node {
            inspector(pane, send: "\(domain).highlightNode", params: ["nodeId": node, "highlightConfig": Self.highlightColors]) { _ in }
        } else {
            inspector(pane, send: "\(domain).hideHighlight") { _ in }
        }
    }

    /// Starts recording what a pane's page does: where its script time goes, and its timeline of style, layout,
    /// paint and frames.
    func startRecording(_ pane: Pane.ID) {
        // Firefox's BiDi has no script profiler or timeline; its load timings still show.
        guard firefoxPages[pane] == nil else { return }
        profiling.insert(pane)
        timelines[pane] = nil
        metricsAtStart[pane] = nil
        if chromiumViews[pane] != nil {
            inspector(pane, send: "Profiler.enable") { _ in }
            inspector(pane, send: "Profiler.start") { _ in }
            // The page's own counts of its time, not a trace: Chromium records one trace at a time, of one page, so
            // a second Chromium pane would get none.
            inspector(pane, send: "Performance.enable") { [weak self] _ in
                self?.inspector(pane, send: "Performance.getMetrics") { self?.metricsAtStart[pane] = $0 }
            }
            inspector(pane, send: "Runtime.evaluate", params: ["expression": PageTimeline.frameCounter]) { _ in }
        } else {
            inspector(pane, send: "ScriptProfiler.startTracking", params: ["includeSamples": true]) { _ in }
            // Only the timeline's own records: left to itself WebKit also takes screenshots and more while recording.
            inspector(pane, send: "Timeline.setInstruments", params: ["instruments": ["Timeline"]]) { _ in }
            inspector(pane, send: "Timeline.start") { _ in }
            webViews[pane]?.evaluateJavaScript(PageTimeline.frameCounter)
        }
    }

    /// Stops the recording; `profile` and `timeline` each get what was found, as it comes in.
    func stopRecording(_ pane: Pane.ID, profile: @escaping (CPUProfile) -> Void, timeline: @escaping (PageTimeline) -> Void) {
        if chromiumViews[pane] != nil {
            profiling.remove(pane)
            inspector(pane, send: "Profiler.stop") { profile(CPUProfile(chromium: $0, leavingOut: PaneScript.appSources)) }
            inspector(pane, send: "Performance.getMetrics") { [weak self] metrics in
                var recorded = PageTimeline(chromium: metrics, since: self?.metricsAtStart.removeValue(forKey: pane))
                self?.inspector(pane, send: "Performance.disable") { _ in }
                self?.evaluate(PageTimeline.frameCount, in: pane) { count in
                    recorded.setFrames(json: count)
                    timeline(recorded)
                }
            }
        } else {
            // WebKit sends the script recording as an event once it has stopped; its timeline has come in all along.
            profileReplies[pane] = profile
            inspector(pane, send: "ScriptProfiler.stopTracking") { _ in }
            inspector(pane, send: "Timeline.stop") { [weak self] _ in
                self?.profiling.remove(pane)
                var recorded = self?.timelines.removeValue(forKey: pane) ?? PageTimeline()
                self?.evaluate(PageTimeline.frameCount, in: pane) { count in
                    recorded.setFrames(json: count)
                    timeline(recorded)
                }
            }
        }
    }

    /// Starts or stops picking an element by clicking it on a pane's page: while on, the engine highlights what's
    /// under the pointer and the click selects it instead of reaching the page.
    func pick(_ on: Bool, in pane: Pane.ID) {
        if on {
            picking.insert(pane)
        } else {
            picking.remove(pane)
        }
        if chromiumViews[pane] != nil {
            inspector(pane, send: "Overlay.setInspectMode", params: ["mode": on ? "searchForNode" : "none", "highlightConfig": Self.highlightColors]) { _ in }
        } else if on {
            // WebKit's own inspect mode opens Web Inspector's window at the click, so a script watches the pointer
            // instead; the mouse stays a mouse meanwhile.
            webViews[pane]?.evaluateJavaScript(PaneScript.touch(false))
            watchPick(in: pane)
        } else {
            webViews[pane]?.evaluateJavaScript(PaneScript.stopPicking, in: nil, in: Self.pickWorld)
            webViews[pane]?.evaluateJavaScript(PaneScript.touch(panes.first { $0.id == pane }?.usesTouch == true))
            highlight(nil, in: pane)
        }
    }

    /// The script world a WebKit page's element picker runs in, apart from the page.
    private static let pickWorld = WKContentWorld.world(name: "facetsPick")

    /// Waits for the next element the pointer reaches on a WebKit page, which is highlighted, or the one clicked,
    /// which is picked: found in the document by its path, so the nodes down to it arrive first.
    private func watchPick(in pane: Pane.ID) {
        webViews[pane]?.callAsyncJavaScript(PaneScript.pick, arguments: [:], in: nil, in: Self.pickWorld) { [weak self] result in
            guard let self, picking.contains(pane) else { return }
            guard let step = (try? result.get()) as? [String: Any], let selector = step["selector"] as? String else {
                picking.remove(pane)
                return
            }
            guard step["picked"] as? Bool == true else {
                inspector(pane, send: "DOM.highlightSelector", params: ["selectorString": selector, "highlightConfig": Self.highlightColors]) { _ in }
                watchPick(in: pane)
                return
            }
            pick(false, in: pane)
            guard let document = domTrees[pane]?.root else { return }
            inspector(pane, send: "DOM.querySelector", params: ["nodeId": document, "selector": selector]) { [weak self] result in
                self?.picked[pane] = (result?["nodeId"] as? NSNumber)?.intValue
            }
        }
    }

    /// Browsers' own highlight colours: blue content, green padding, yellow border, orange margin.
    private static let highlightColors: [String: Any] = [
        "showInfo": true,
        "contentColor": ["r": 111, "g": 168, "b": 220, "a": 0.66],
        "paddingColor": ["r": 147, "g": 196, "b": 125, "a": 0.55],
        "borderColor": ["r": 255, "g": 229, "b": 153, "a": 0.66],
        "marginColor": ["r": 246, "g": 178, "b": 107, "a": 0.66],
    ]

    /// Changes a property for a selector on every device; the same property changed again takes the new value.
    func changeStyle(_ change: StyleChange) {
        var changes = styleChanges
        changes.removeAll { $0.selector == change.selector && $0.name == change.name }
        changes.append(change)
        styleChanges = changes
    }

    /// Puts the changed styles over a pane's page; each new page a pane opens gets them again.
    func applyStyleChanges(to pane: Pane.ID) {
        let script = StyleChange.script(applying: StyleChange.css(styleChanges, important: true))
        webViews[pane]?.evaluateJavaScript(script)
        chromiumViews[pane]?.sendDevToolsMethod("Runtime.evaluate", params: ["expression": script])
        firefoxPages[pane]?.evaluate(script) { _ in }
    }

    /// An element's rules and computed properties.
    func styles(of node: Int, in pane: Pane.ID, reply: @escaping ([StyleRule], [StyleRule.Property]) -> Void) {
        inspector(pane, send: "CSS.getInlineStylesForNode", params: ["nodeId": node]) { [weak self] inline in
            self?.inspector(pane, send: "CSS.getMatchedStylesForNode", params: ["nodeId": node]) { matched in
                self?.inspector(pane, send: "CSS.getComputedStyleForNode", params: ["nodeId": node]) { computed in
                    let sheets = self?.styleSheets[pane] ?? [:]
                    let changes = self?.styleChanges ?? []
                    let rules = StyleRule.rules(inline: inline, matched: matched) { sheets[$0] }
                        // Not the site's: the touch layer's cursor, and the changes made here, which have their own list.
                        // The changes' rule is known by what it holds, every change for its selector and each important,
                        // since WebKit gives it the page's address like a rule of the site's.
                        .filter { $0.selector != PaneScript.touchCursorSelector || $0.properties.map(\.name) != ["cursor"] }
                        .filter { rule in
                            let changed = Set(changes.filter { $0.applies && $0.selector == rule.selector }.map { $0.name.lowercased() })
                            return changed.isEmpty || rule.selector == StyleRule.elementSelector || !rule.properties.allSatisfy(\.important) || Set(rule.properties.map(\.name)) != changed
                        }
                    reply(rules, StyleRule.computed(computed))
                }
            }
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
        consoles[pane] = ConsoleEntry.appending(entry, to: consoles[pane] ?? [])
    }

    /// Runs JavaScript in one pane's page, from its console's prompt, and logs what it returns.
    func run(_ code: String, in pane: Pane.ID) {
        log(ConsoleEntry(level: .input, text: code), in: pane)
        // A stopped page can't run anything new; the code runs in the call it stopped in, where its variables are.
        if let frame = pauses[pane]?.frames.first {
            evaluate(code, inCall: frame.id, of: pane) { [weak self] text, threw in
                self?.log(ConsoleEntry(level: threw ? .error : .result, text: text), in: pane)
            }
            return
        }
        if let webView = webViews[pane] {
            Task {
                do {
                    let value = try await webView.callAsyncJavaScript(PaneScript.run, arguments: ["code": code], contentWorld: .page) as? [String: Any]
                    var entry = ConsoleEntry(level: .result, text: value?["text"] as? String ?? "undefined")
                    if let kept = value?["kept"] as? Int {
                        entry.objects = [(entry.text, .kept(kept))]
                    }
                    log(entry, in: pane)
                } catch {
                    let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
                    log(ConsoleEntry(level: .error, text: message), in: pane)
                }
            }
        }
        chromiumViews[pane]?.sendDevToolsMethod("Runtime.evaluate", params: ["expression": code, "replMode": true, "includeCommandLineAPI": true, "generatePreview": true]) { [weak self] _, result in
            self?.log(ConsoleEntry.devToolsResult(result), in: pane)
        }
        firefoxPages[pane]?.run(code) { [weak self] text, threw in
            self?.log(ConsoleEntry(level: threw ? .error : .result, text: text), in: pane)
        }
    }

    /// Loads the failed page again in that pane only.
    func retry(_ pane: Pane.ID) {
        guard let url = loadErrors[pane]?.url else { return }
        loadErrors[pane] = nil
        webViews[pane]?.load(URLRequest(url: url))
        chromiumViews[pane]?.load(url)
        firefoxPages[pane]?.load(url)
    }

    /// The site, as the address field shows it until it's focused.
    var siteName: String? {
        guard let url else { return nil }
        let host = url.host() ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
