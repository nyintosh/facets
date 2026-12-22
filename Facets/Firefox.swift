import AppKit

/// Firefox devices. Gecko can't be embedded, so Facets starts the installed Firefox hidden (headless), with a profile of
/// its own, and drives it over WebDriver BiDi: each Firefox pane has a page of that Firefox, set up as the device and
/// kept in step with the other panes, drawn in the pane from its screenshots, with the pane's input sent back to it. One
/// Firefox serves every tab; it starts with the first Firefox pane and quits with Facets.
final class Firefox {
    static let shared = Firefox()

    /// The installed Firefox, if there is one.
    static var app: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.mozilla.firefox")
    }

    /// The installed Firefox's major version, which Firefox devices report, as Chromium devices report Chromium's.
    static var majorVersion: String? {
        (app.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] } as? String).map { String($0.prefix { $0 != "." }) }
    }

    /// The Firefox Facets started, until it ends. Firefox may restart itself as it starts (after a crash, say), so the
    /// Firefox really serving Facets is the one holding its profile (`profileHolder`).
    private var process: Process?
    private var socket: URLSessionWebSocketTask?
    /// A BiDi session is open; commands sent before then wait in `waiting`.
    private var connected = false
    private var waiting: [(method: String, params: [String: Any], reply: (([String: Any]?) -> Void)?)] = []
    private var lastID = 0
    private var replies: [Int: ([String: Any]?) -> Void] = [:]
    /// The pages of Firefox panes, by their browsing context, and those still waiting for one.
    private var pages: [String: FirefoxPage] = [:]
    private var opening: [FirefoxPage] = []
    /// The page Firefox starts with, which the first pane takes rather than leave it unused.
    private var spareContexts: [String] = []
    /// Facets is quitting: Firefox isn't started again.
    private var quitting = false

    /// Gives a pane a page of its own (a window of the hidden Firefox), starting Firefox if it isn't running. Only
    /// this starts Firefox, so a Firefox that stopped comes back only when a pane asks.
    func open(_ page: FirefoxPage) {
        opening.append(page)
        if connected {
            giveWindows()
        } else {
            start()
        }
    }

    /// Closes a pane's page.
    func close(_ page: FirefoxPage) {
        opening.removeAll { $0 === page }
        guard let context = page.context else { return }
        pages[context] = nil
        send("browsingContext.close", ["context": context])
    }

    /// Quits Firefox with Facets.
    func quit() {
        quitting = true
        Self.stopProfileHolder(waiting: false)
    }

    /// Sends a BiDi command; `reply` gets its result, or nil when it failed. While Firefox starts, the command waits
    /// for the session; with no Firefox running, it fails.
    func send(_ method: String, _ params: [String: Any], reply: (([String: Any]?) -> Void)? = nil) {
        if connected {
            post(method, params, reply: reply)
        } else if process != nil {
            waiting.append((method, params, reply))
        } else {
            reply?(nil)
        }
    }

    private func giveWindows() {
        while !opening.isEmpty {
            let page = opening.removeFirst()
            if let context = spareContexts.popLast() {
                opened(page, in: context)
            } else {
                send("browsingContext.create", ["type": "window"]) { [weak self] result in
                    guard let context = result?["context"] as? String else {
                        page.failed()
                        return
                    }
                    self?.opened(page, in: context)
                }
            }
        }
    }

    private func opened(_ page: FirefoxPage, in context: String) {
        // The pane went while its page was being made.
        guard !page.discarded else {
            post("browsingContext.close", ["context": context])
            return
        }
        pages[context] = page
        page.opened(in: context)
    }

    private func start() {
        guard process == nil, !quitting else { return }
        guard let app = Self.app else {
            failAll()
            return
        }
        let profile = Self.profile
        try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        // A Firefox left running by a Facets that crashed holds the profile, so a new one couldn't start with it.
        Self.stopProfileHolder(waiting: true)
        let process = Process()
        process.executableURL = app.appending(path: "Contents/MacOS/firefox")
        // Port 0: Firefox picks a free port and names it in its output. A new instance, so the person's own Firefox,
        // with its own profile, can run beside it. Headless: no window, no Dock icon; the panes draw its pages. Its
        // first page is blank, as later ones are: Firefox's New Tab page runs no scripts from Facets, so a device given
        // it would never load.
        process.arguments = ["--headless", "--remote-debugging-port", "0", "--profile", profile.path, "--new-instance", "about:blank"]
        // Firefox counts each time it's quit before it finishes starting as a crash, and after a few it restarts in
        // safe mode, without the remote agent Facets drives it through.
        process.environment = ProcessInfo.processInfo.environment.merging(["MOZ_DISABLE_AUTO_SAFE_MODE": "1"]) { $1 }
        let output = Pipe()
        process.standardError = output
        process.standardOutput = FileHandle.nullDevice
        // Read for as long as Firefox runs, or its output would fill the pipe and stop it.
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            guard let line = text.range(of: #"WebDriver BiDi listening on ws://[^\s]+"#, options: .regularExpression),
                  let address = text[line].range(of: "ws://") else { return }
            let socketAddress = String(text[address.lowerBound..<line.upperBound])
            Task { @MainActor in self.connect(to: socketAddress) }
        }
        // Its end isn't watched: a Firefox that restarts itself ends the process started here. A broken connection
        // ends the session (`ended`), and a Firefox that never connects is given up after `startLimit`.
        do {
            try process.run()
            self.process = process
        } catch {
            failAll()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startLimit) { [weak self, weak process] in
            guard let self, let process, self.process === process, !connected else { return }
            ended()
        }
    }

    private static let profile = URL.applicationSupportDirectory.appending(path: "Facets/Firefox")
    /// How long Firefox may take to start before the panes say it couldn't.
    private static let startLimit = 20.0

    /// The Firefox holding Facets' profile, if one does: the one Facets started, the copy it restarted as, or one left
    /// by a Facets that crashed. Firefox locks the profile's `.parentlock`, and the lock names its process.
    private static func profileHolder() -> pid_t? {
        let descriptor = Darwin.open(profile.appending(path: ".parentlock").path, O_RDONLY)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        var lock = flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        guard fcntl(descriptor, F_GETLK, &lock) == 0, lock.l_type != Int16(F_UNLCK),
              let app, let running = runningPath(of: lock.l_pid),
              running == app.appending(path: "Contents/MacOS/firefox").resolvingSymlinksInPath().path else { return nil }
        return lock.l_pid
    }

    /// Asks the Firefox holding the profile to quit; waiting, it's stopped outright if it hasn't gone after a second,
    /// so the profile is free.
    private static func stopProfileHolder(waiting: Bool) {
        guard let pid = profileHolder() else { return }
        kill(pid, SIGTERM)
        guard waiting else { return }
        for _ in 0..<leftOverChecks where kill(pid, 0) == 0 {
            usleep(leftOverWait)
        }
        if kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
            usleep(leftOverWait)
        }
    }

    private static let leftOverChecks = 20
    private static let leftOverWait: useconds_t = 50_000

    private static func runningPath(of pid: pid_t) -> String? {
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return URL(fileURLWithPath: String(decoding: buffer.prefix(Int(length)), as: UTF8.self)).resolvingSymlinksInPath().path
    }

    private func connect(to address: String) {
        guard socket == nil, let url = URL(string: address + "/session") else { return }
        let socket = URLSession.shared.webSocketTask(with: url)
        // Full-page screenshots come back as one message.
        socket.maximumMessageSize = 256 << 20
        socket.resume()
        self.socket = socket
        receive()
        // A page's alert or confirm is dismissed and leaving a page is allowed, as in the other panes, since nobody
        // sees the hidden Firefox's dialogs; a dialog left open would hold the page.
        post("session.new", ["capabilities": ["alwaysMatch": ["unhandledPromptBehavior": ["default": "dismiss", "beforeUnload": "accept"]]]]) { [weak self] result in
            guard let self, result != nil else {
                // No session: this Firefox is no use.
                self?.ended()
                return
            }
            // Whole modules, so an event an older Firefox doesn't know can't refuse the lot.
            post("session.subscribe", ["events": ["browsingContext", "network", "script"]]) { _ in }
            // By itself, so a Firefox without this event still reports the rest.
            post("session.subscribe", ["events": ["input.fileDialogOpened"]]) { _ in }
            // The page Firefox started with goes to the first pane.
            post("browsingContext.getTree", ["maxDepth": 0]) { [weak self] tree in
                guard let self else { return }
                spareContexts = (tree?["contexts"] as? [[String: Any]] ?? []).compactMap { $0["context"] as? String }
                connected = true
                let commands = waiting
                waiting = []
                commands.forEach { post($0.method, $0.params, reply: $0.reply) }
                giveWindows()
            }
        }
    }

    private func post(_ method: String, _ params: [String: Any], reply: (([String: Any]?) -> Void)? = nil) {
        lastID += 1
        if let reply {
            replies[lastID] = reply
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["id": lastID, "method": method, "params": params]) else { return }
        socket?.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    /// One message at a time, in order.
    private func receive() {
        let socket = socket
        socket?.receive { [weak self] result in
            Task { @MainActor in
                // A connection already given up may still report.
                guard let self, self.socket === socket else { return }
                switch result {
                case .success(.string(let text)):
                    self.handle(Data(text.utf8))
                    self.receive()
                case .success(.data(let data)):
                    self.handle(data)
                    self.receive()
                case .success:
                    self.receive()
                case .failure:
                    self.ended()
                }
            }
        }
    }

    private func handle(_ data: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let id = message["id"] as? Int {
            replies.removeValue(forKey: id)?(message["type"] as? String == "success" ? message["result"] as? [String: Any] : nil)
            return
        }
        guard message["type"] as? String == "event", let method = message["method"] as? String, let params = message["params"] as? [String: Any] else { return }
        let context = params["context"] as? String ?? (params["source"] as? [String: Any])?["context"] as? String
        guard let context, let page = pages[context] else { return }
        if method == "browsingContext.contextDestroyed" {
            pages[context] = nil
        }
        page.received(method, params)
    }

    /// Firefox quit, or its connection broke: every pane's page is gone.
    private func ended() {
        socket?.cancel()
        socket = nil
        // With its connection broken, the Firefox may still be running, holding the profile.
        Self.stopProfileHolder(waiting: false)
        process = nil
        connected = false
        spareContexts = []
        let unanswered = replies.values
        replies = [:]
        unanswered.forEach { $0(nil) }
        let gone = Array(pages.values)
        pages = [:]
        gone.forEach { $0.closed() }
        failAll()
    }

    /// Firefox couldn't start: panes waiting for a page, and commands waiting for the session, get nothing.
    private func failAll() {
        let pages = opening
        opening = []
        pages.forEach { $0.failed() }
        let commands = waiting
        waiting = []
        commands.forEach { $0.reply?(nil) }
    }

    /// A BiDi remote value as plain values: text, numbers, truth values, arrays and objects.
    static func value(_ remote: Any?) -> Any? {
        guard let remote = remote as? [String: Any], let type = remote["type"] as? String else { return nil }
        switch type {
        case "string", "boolean":
            return remote["value"]
        case "number":
            // NaN and the infinities come as text.
            return remote["value"] as? NSNumber
        case "array":
            return (remote["value"] as? [Any])?.map { value($0) ?? NSNull() }
        case "object":
            var object: [String: Any] = [:]
            for pair in remote["value"] as? [[Any]] ?? [] where pair.count == 2 {
                if let key = pair[0] as? String {
                    object[key] = value(pair[1]) ?? NSNull()
                }
            }
            return object
        default:
            return nil
        }
    }
}

/// A Firefox pane's page in Firefox, set up as the pane's device: its drawing, the input sent to it, and what Firefox
/// reports of it.
@Observable
final class FirefoxPage {
    enum State {
        case starting, open, closed
        /// Firefox isn't installed, or couldn't start.
        case unavailable
    }

    private(set) var state = State.starting
    @ObservationIgnored let paneID: Pane.ID
    @ObservationIgnored private weak var facets: Facets?
    @ObservationIgnored private(set) var context: String?
    /// The pane is gone; a page made for it now is closed at once.
    @ObservationIgnored private(set) var discarded = false
    /// The pane and site to show, kept until the page is there.
    @ObservationIgnored private var pane: Pane?
    @ObservationIgnored private var url: URL?
    /// What the page was last set up for.
    @ObservationIgnored private var device: String?
    @ObservationIgnored private var browser: String?
    @ObservationIgnored private var touch: Bool?
    @ObservationIgnored private var screen: CGSize?
    @ObservationIgnored var loaded: URL?
    /// The page as last drawn, at the device's pixels, which the pane shows.
    private(set) var picture: NSImage?
    /// The pane is on screen, so its page is drawn.
    @ObservationIgnored var showing = false {
        didSet { draw() }
    }
    /// A screenshot is with Firefox; the next waits in `nextDrawing`, later the longer the page stays the same.
    @ObservationIgnored private var drawing = false
    @ObservationIgnored private var nextDrawing: DispatchWorkItem?
    @ObservationIgnored private var lastDrawing: Data?
    @ObservationIgnored private var unchangedDelay = 0.0
    /// Pointer moves and scrolling sent while the last ones are still with Firefox, gathered into one.
    @ObservationIgnored private var pointerBusy = false
    @ObservationIgnored private var nextMove: CGPoint?
    @ObservationIgnored private var wheelBusy = false
    @ObservationIgnored private var nextScroll: (point: CGPoint, delta: CGSize)?
    @ObservationIgnored private var preloadScripts: [String] = []
    /// Counts the times the scripts were set; a script from an earlier time that arrives late is removed.
    @ObservationIgnored private var scriptsSet = 0
    /// Set-up commands not yet answered; the site loads once there are none, so its first request already sees the
    /// device.
    @ObservationIgnored private var settingUp = 0
    @ObservationIgnored private var pendingURL: URL?
    @ObservationIgnored private var leftStartPage = false
    /// Back or Forward was asked for and its page hasn't been reported.
    @ObservationIgnored private var traversing = false

    init(paneID: Pane.ID, facets: Facets) {
        self.paneID = paneID
        self.facets = facets
    }

    private var firefox: Firefox { .shared }

    /// The pane or the site changed; the page follows once it's there.
    func update(pane: Pane, url: URL?) {
        self.pane = pane
        self.url = url
        apply()
    }

    func opened(in context: String) {
        self.context = context
        state = .open
        device = nil
        browser = nil
        touch = nil
        screen = nil
        loaded = nil
        leftStartPage = false
        if let facets {
            if !facets.conditions.isDefault {
                facets.applyConditions(to: paneID)
            }
            if facets.disablesCache {
                facets.applyCacheSetting(to: paneID)
            }
        }
        apply()
        draw()
    }

    /// Firefox quit, or closed the page.
    func closed() {
        context = nil
        picture = nil
        state = .closed
        facets?.loadingChanged(paneID, progress: 1, loading: false)
        facets?.historyChanged(paneID, canGoBack: false, canGoForward: false)
    }

    func failed() {
        state = .unavailable
    }

    /// Opens the page again, after Firefox stopped.
    func reopen() {
        state = .starting
        firefox.open(self)
    }

    func close() {
        discarded = true
        firefox.close(self)
        context = nil
    }

    private func apply() {
        guard let context, let pane, let device = Device.named(pane.device) else { return }
        if self.device != pane.device || browser != pane.browser || touch != pane.usesTouch {
            let identityChanged = self.device != pane.device || browser != pane.browser
            self.device = pane.device
            browser = pane.browser
            touch = pane.usesTouch
            addScripts(for: device, pane: pane)
            if identityChanged {
                setUp("emulation.setUserAgentOverride", ["userAgent": Identity.of(device, pane.browser).userAgent, "contexts": [context]])
                loaded = nil
            } else {
                // Touch switches in the page that's open; the scripts above cover the pages after it.
                evaluate(PaneScript.touch(pane.usesTouch)) { _ in }
            }
        }
        if screen != pane.screen {
            screen = pane.screen
            emulateScreen(of: device, pane.screen, in: context)
        }
        if let url, loaded != url {
            if url == facets?.revisited {
                // Back or Forward took it there already.
            } else if loaded != nil, url == facets?.route {
                evaluate(PaneScript.route(to: url)) { _ in }
            } else {
                pendingURL = url
                loadPending()
            }
            loaded = url
        }
    }

    /// The scripts every page of the pane runs before its own: the identity, the page script and the touch layer.
    private func addScripts(for device: Device, pane: Pane) {
        for script in preloadScripts {
            firefox.send("script.removePreloadScript", ["script": script])
        }
        preloadScripts = []
        scriptsSet += 1
        let time = scriptsSet
        let identity = Identity.of(device, pane.browser)
        let scripts: [[String: Any]] = [
            ["functionDeclaration": "() => { \(PaneScript.identity(platform: identity.platform, touchPoints: device.touch ? 5 : 0)) }"],
            ["functionDeclaration": PaneScript.firefox, "arguments": [["type": "channel", "value": ["channel": PaneScript.channel]]]],
            ["functionDeclaration": "() => { \(PaneScript.touchLayer(screen: device.touch, on: pane.usesTouch)) }"],
        ]
        for var script in scripts {
            script["contexts"] = [context]
            setUp("script.addPreloadScript", script) { [weak self] result in
                guard let self, let id = result?["script"] as? String else { return }
                if scriptsSet == time {
                    preloadScripts.append(id)
                } else {
                    firefox.send("script.removePreloadScript", ["script": id])
                }
            }
        }
    }

    /// The page lays out at the device's screen, at its pixel ratio.
    private func emulateScreen(of device: Device, _ screen: CGSize, in context: String) {
        setUp("browsingContext.setViewport", ["context": context, "viewport": ["width": Int(screen.width), "height": Int(screen.height)], "devicePixelRatio": device.scale])
        setUp("emulation.setScreenSettingsOverride", ["screenArea": ["width": Int(screen.width), "height": Int(screen.height)], "contexts": [context]])
        setUp("emulation.setScreenOrientationOverride", ["screenOrientation": [
            "natural": device.size.width > device.size.height ? "landscape" : "portrait",
            "type": screen.width > screen.height ? "landscape-primary" : "portrait-primary",
        ], "contexts": [context]])
    }

    private func setUp(_ method: String, _ params: [String: Any], reply: (([String: Any]?) -> Void)? = nil) {
        settingUp += 1
        firefox.send(method, params) { [weak self] result in
            reply?(result)
            guard let self else { return }
            settingUp -= 1
            loadPending()
        }
    }

    private func loadPending() {
        guard let context, settingUp == 0, let url = pendingURL else { return }
        pendingURL = nil
        if leftStartPage {
            firefox.send("browsingContext.navigate", ["context": context, "url": url.absoluteString, "wait": "none"])
        } else {
            // The first site replaces the blank page the pane starts on, so Back never returns to it.
            leftStartPage = true
            evaluate("location.replace(\(StorageItem.quoted(url.absoluteString)))") { _ in }
        }
    }

    func goBack() {
        traverse(-1)
    }

    func goForward() {
        traverse(1)
    }

    private func traverse(_ delta: Int) {
        guard let context else { return }
        traversing = true
        firefox.send("browsingContext.traverseHistory", ["context": context, "delta": delta])
    }

    func reload(ignoringCache: Bool = false) {
        guard let context else { return }
        guard ignoringCache else {
            firefox.send("browsingContext.reload", ["context": context, "wait": "none"])
            return
        }
        // Firefox refuses the reload's own "ignoreCache" ("not supported yet"), so the page skips the cache until
        // the page has loaded again.
        firefox.send("network.setCacheBehavior", ["cacheBehavior": "bypass", "contexts": [context]]) { [weak self] _ in
            self?.firefox.send("browsingContext.reload", ["context": context, "wait": "complete"]) { [weak self] _ in
                guard let self else { return }
                disableCache(facets?.disablesCache == true)
            }
        }
    }

    func load(_ url: URL) {
        guard let context else { return }
        firefox.send("browsingContext.navigate", ["context": context, "url": url.absoluteString, "wait": "none"])
    }

    /// What the page is told about its surroundings. Firefox's BiDi has the colour scheme, offline and a place, not
    /// reduced motion or a slow network.
    func emulate(_ conditions: Conditions) {
        guard let context else { return }
        let contexts = [context]
        let place = conditions.region.place
        setUp("emulation.setMediaFeaturesOverride", [
            "features": conditions.appearance == .system ? NSNull() : ["prefers-color-scheme": conditions.appearance.rawValue.lowercased()],
            "contexts": contexts,
        ])
        setUp("emulation.setNetworkConditions", ["networkConditions": conditions.network == .offline ? ["type": "offline"] : NSNull(), "contexts": contexts])
        setUp("emulation.setLocaleOverride", ["locale": place.map { $0.locale as Any } ?? NSNull(), "contexts": contexts])
        setUp("emulation.setTimezoneOverride", ["timezone": place.map { $0.timeZone as Any } ?? NSNull(), "contexts": contexts])
    }

    /// Tells the page where the device is; nil leaves this Mac's own location.
    func emulateLocation(_ position: Position?) {
        guard let context else { return }
        let coordinates: Any = position.map { position in
            ["latitude": position.latitude, "longitude": position.longitude, "accuracy": position.accuracy,
             "heading": position.heading ?? NSNull(), "speed": position.speed ?? NSNull()] as [String: Any]
        } ?? NSNull()
        setUp("emulation.setGeolocationOverride", ["coordinates": coordinates, "contexts": [context]])
    }

    /// Every request goes to the network, as with Disable Cache in the tools.
    func disableCache(_ disabled: Bool) {
        guard let context else { return }
        setUp("network.setCacheBehavior", ["cacheBehavior": disabled ? "bypass" : "default", "contexts": [context]])
    }

    func stopLoading() {
        evaluate("window.stop()") { _ in }
    }

    /// Runs JavaScript in the page and gives its value as plain values, waiting for a promise it gives, as the other
    /// engines' callers expect. `sandbox` runs it in a world of its own, apart from the page's scripts.
    func evaluate(_ expression: String, sandbox: String? = nil, reply: @escaping (Any?) -> Void) {
        guard let context else { return reply(nil) }
        var target: [String: Any] = ["context": context]
        target["sandbox"] = sandbox
        firefox.send("script.evaluate", [
            "expression": expression,
            "target": target,
            "awaitPromise": true,
            "resultOwnership": "none",
            "serializationOptions": ["maxObjectDepth": Self.objectDepth],
        ]) { result in
            reply(result?["type"] as? String == "success" ? Firefox.value(result?["result"]) : nil)
        }
    }

    /// Runs JavaScript from the console's prompt; `reply` gets its value as text, and whether it threw.
    func run(_ code: String, reply: @escaping (String, Bool) -> Void) {
        guard let context else { return }
        firefox.send("script.evaluate", [
            "expression": "(window.__facetsFormat ?? String)((0, eval)(\(StorageItem.quoted(code))))",
            "target": ["context": context],
            "awaitPromise": false,
            "resultOwnership": "none",
        ]) { result in
            if result?["type"] as? String == "success" {
                reply(Firefox.value(result?["result"]) as? String ?? "undefined", false)
            } else {
                let details = result?["exceptionDetails"] as? [String: Any]
                reply(details?["text"] as? String ?? "Error", true)
            }
        }
    }

    /// A screenshot of what's in view, or of the whole page, at the device's pixels, as PNG data.
    func capture(fullPage: Bool, reply: @escaping (Data?) -> Void) {
        guard let context else { return reply(nil) }
        firefox.send("browsingContext.captureScreenshot", ["context": context, "origin": fullPage ? "document" : "viewport", "format": ["type": "image/png"]]) { result in
            reply((result?["data"] as? String).flatMap { Data(base64Encoded: $0) })
        }
    }

    /// Draws the page again while the pane is on screen, one screenshot at a time. BiDi gives no sign that a page
    /// changed, only screenshots: while they differ they come at most 30 a second; while the page stays the same they come
    /// less and less often, up to `slowestDelay`, until input or Firefox's news of the page (`redraw`) speeds them up.
    private func draw() {
        guard showing, !drawing, state == .open, context != nil else { return }
        nextDrawing?.cancel()
        nextDrawing = nil
        drawing = true
        capture(fullPage: false) { [weak self] data in
            guard let self else { return }
            drawing = false
            // Between pages Firefox may have nothing to take, which counts as no change.
            if let data, data != lastDrawing, let image = NSImage(data: data) {
                lastDrawing = data
                picture = image
                unchangedDelay = 0
            } else {
                unchangedDelay = min(max(unchangedDelay * 2, Self.quickestDelay), Self.slowestDelay)
            }
            let next = DispatchWorkItem { [weak self] in self?.draw() }
            nextDrawing = next
            DispatchQueue.main.asyncAfter(deadline: .now() + max(unchangedDelay, Self.quickestDelay), execute: next)
        }
    }

    /// The page may change: the next drawing is taken at once.
    private func redraw() {
        unchangedDelay = 0
        draw()
    }

    private static let quickestDelay = 1.0 / 30
    private static let slowestDelay = 0.5

    /// The pane's mouse button going down or up at a point in the page's pixels. It stays a mouse in touch mode, as in
    /// WebKit panes: the page's touch layer makes it a finger, and drags scroll, which Firefox doesn't do for a finger
    /// it's sent.
    func press(at point: CGPoint, button: Int, down: Bool) {
        // A move still waiting would land after the press; the press goes to its own point instead.
        nextMove = nil
        send(pointer(touch: false, [
            ["type": "pointerMove", "x": Int(point.x), "y": Int(point.y)],
            ["type": down ? "pointerDown" : "pointerUp", "button": button],
        ]))
    }

    /// The pane's pointer moving, with a button held or not; moves sent while one is with Firefox go as the last one.
    func move(to point: CGPoint) {
        guard !pointerBusy else {
            nextMove = point
            return
        }
        pointerBusy = true
        send(pointer(touch: false, [["type": "pointerMove", "x": Int(point.x), "y": Int(point.y)]])) { [weak self] in
            guard let self else { return }
            pointerBusy = false
            if let next = nextMove {
                nextMove = nil
                move(to: next)
            }
        }
    }

    /// The pane's scrolling at a point, in the page's pixels; scrolling sent while some is with Firefox adds up.
    func scroll(at point: CGPoint, by delta: CGSize) {
        guard !wheelBusy else {
            let gathered = nextScroll?.delta ?? .zero
            nextScroll = (point, CGSize(width: gathered.width + delta.width, height: gathered.height + delta.height))
            return
        }
        wheelBusy = true
        send([["type": "wheel", "id": "wheel", "actions": [[
            "type": "scroll", "x": Int(point.x), "y": Int(point.y), "deltaX": Int(delta.width), "deltaY": Int(delta.height),
        ]]]]) { [weak self] in
            guard let self else { return }
            wheelBusy = false
            if let next = nextScroll {
                nextScroll = nil
                scroll(at: next.point, by: next.delta)
            }
        }
    }

    /// A key of the pane's keyboard going down or up, by its WebDriver value: the character it types, or a code point
    /// from `webDriverKeys`.
    func key(_ value: String, down: Bool) {
        send([["type": "key", "id": "keyboard", "actions": [["type": down ? "keyDown" : "keyUp", "value": value]]]])
    }

    /// Sends input from the pane without waiting; Firefox carries out each context's actions in the order sent.
    private func send(_ sources: [[String: Any]], done: (() -> Void)? = nil) {
        guard let context else {
            done?()
            return
        }
        firefox.send("input.performActions", ["context": context, "actions": sources]) { [weak self] _ in
            self?.redraw()
            done?()
        }
    }

    /// A pointer source: the mouse, or a finger in touch mode. Each has its own id, since Firefox keeps one type per
    /// id for the session.
    private func pointer(touch: Bool, _ actions: [[String: Any]]) -> [[String: Any]] {
        [["type": "pointer", "id": touch ? "touch" : "mouse", "parameters": ["pointerType": touch ? "touch" : "mouse"], "actions": actions]]
    }

    /// Real input, through BiDi's input actions: a click (a tap in touch mode), at a point in the page's own pixels.
    func click(at point: CGPoint, count: Int, touch: Bool) async {
        let press: [[String: Any]] = [["type": "pointerDown", "button": 0], ["type": "pointerUp", "button": 0]]
        await perform(pointer(touch: touch, [["type": "pointerMove", "x": Int(point.x), "y": Int(point.y)]] + Array(repeating: press, count: count).flatMap { $0 }))
    }

    func hover(at point: CGPoint) async {
        await perform(pointer(touch: false, [["type": "pointerMove", "x": Int(point.x), "y": Int(point.y)]]))
    }

    /// Types text where the page's focus is, a key at a time; a line break presses Enter.
    func type(_ text: String) async {
        let keys = text.map { $0 == "\n" ? Self.webDriverKeys["Enter"] ?? "" : String($0) }
        await perform([["type": "key", "id": "keyboard", "actions": keys.flatMap { [["type": "keyDown", "value": $0], ["type": "keyUp", "value": $0]] }]])
    }

    /// Presses a key with modifiers held down.
    func press(_ key: PageKey, modifiers: [String]) async {
        let held = modifiers.compactMap { Self.webDriverKeys[$0] }
        let value = Self.webDriverKeys[key.key] ?? key.key
        let actions = held.map { ["type": "keyDown", "value": $0] } + [["type": "keyDown", "value": value], ["type": "keyUp", "value": value]] + held.reversed().map { ["type": "keyUp", "value": $0] }
        await perform([["type": "key", "id": "keyboard", "actions": actions]])
    }

    private func perform(_ sources: [[String: Any]]) async {
        guard let context else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            firefox.send("input.performActions", ["context": context, "actions": sources]) { [weak self] _ in
                self?.redraw()
                done.resume()
            }
        }
    }

    /// WebDriver's code points for keys that type nothing, by their names in the DOM (`KeyboardEvent.key`).
    static let webDriverKeys = [
        "Enter": "\u{E007}", "Tab": "\u{E004}", "Escape": "\u{E00C}", "Backspace": "\u{E003}", "Delete": "\u{E017}",
        "ArrowUp": "\u{E013}", "ArrowDown": "\u{E015}", "ArrowLeft": "\u{E012}", "ArrowRight": "\u{E014}",
        "Home": "\u{E011}", "End": "\u{E010}", "PageUp": "\u{E00E}", "PageDown": "\u{E00F}",
        "Shift": "\u{E008}", "Control": "\u{E009}", "Alt": "\u{E00A}", "Meta": "\u{E03D}",
    ]

    /// How deep objects a script gives back are read.
    private static let objectDepth = 20

    /// What Firefox reports of this page.
    func received(_ method: String, _ params: [String: Any]) {
        guard let facets else { return }
        redraw()
        let address = (params["url"] as? String).flatMap(URL.init(string:))
        switch method {
        case "browsingContext.navigationStarted":
            guard address?.scheme != "about" else { return }
            facets.loadErrors[paneID] = nil
            facets.loadingChanged(paneID, progress: Self.startedProgress, loading: true)
            facets.pageCommitted(paneID)
        case "browsingContext.domContentLoaded":
            facets.loadingChanged(paneID, progress: Self.parsedProgress, loading: true)
        case "browsingContext.load":
            facets.loadingChanged(paneID, progress: 1, loading: false)
            guard let address, address.scheme != "about" else { return }
            pageLoaded(address)
        case "script.realmCreated":
            // A page Back or Forward brings back from Firefox's back-forward cache gets a new realm but no load
            // event; its document is complete already, where a page loading anew is still being read.
            guard traversing, params["sandbox"] == nil else { return }
            evaluate("document.readyState == 'complete' ? location.href : ''") { [weak self] href in
                guard let self, let address = (href as? String).flatMap(URL.init(string:)), address.scheme != nil else { return }
                facets.loadingChanged(paneID, progress: 1, loading: false)
                pageLoaded(address)
            }
        case "browsingContext.fragmentNavigated", "browsingContext.historyUpdated":
            if let address {
                facets.addressChanged(address, in: paneID)
            }
            reportHistory()
        case "browsingContext.navigationFailed", "browsingContext.navigationAborted":
            facets.loadingChanged(paneID, progress: 1, loading: false)
        case "browsingContext.contextDestroyed":
            closed()
        case "script.message":
            guard params["channel"] as? String == PaneScript.channel, let data = Firefox.value(params["data"]), let message = PaneMessage(data) else { return }
            // A page the person opens here opens in every pane; this pane already has it.
            if case .followed(let url) = message {
                loaded = url
            }
            facets.received(message, from: paneID)
        case "input.fileDialogOpened":
            chooseFiles(for: params)
        default:
            if method.hasPrefix("network.") {
                network(method, params)
            }
        }
    }

    // A load's progress has no measure in BiDi; these mark its start and its document being read.
    private static let startedProgress = 0.1
    private static let parsedProgress = 0.6

    /// A file upload control was clicked. Nobody sees the hidden Firefox's own panel, so the pane shows one on its
    /// window and gives the control the files chosen.
    private func chooseFiles(for params: [String: Any]) {
        guard let facets, let context, let window = Tabs.shared.window(of: facets),
              let element = (params["element"] as? [String: Any])?["sharedId"] as? String else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = params["multiple"] as? Bool ?? false
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, self.context == context else { return }
            firefox.send("input.setFiles", ["context": context, "element": ["sharedId": element], "files": panel.urls.map(\.path)])
        }
    }

    /// The page has loaded: its address, title and icon, and whether it can go back or forward.
    private func pageLoaded(_ address: URL) {
        traversing = false
        guard let facets else { return }
        facets.addressChanged(address, in: paneID)
        reportHistory()
        evaluate("document.title") { [weak self] title in
            guard let self else { return }
            facets.titleChanged(title as? String ?? "")
            facets.findIcon(in: paneID)
        }
    }

    /// Back and Forward, from the page's own Navigation API.
    private func reportHistory() {
        evaluate("[navigation.canGoBack, navigation.canGoForward]") { [weak self] value in
            guard let self, let flags = value as? [Bool], flags.count == 2 else { return }
            facets?.historyChanged(paneID, canGoBack: flags[0], canGoForward: flags[1])
        }
    }

    /// BiDi's network events, given to the pane's request list in the inspector protocols' shape it reads.
    private func network(_ method: String, _ params: [String: Any]) {
        guard let facets, let request = params["request"] as? [String: Any], let id = request["request"] as? String else { return }
        let timestamp = (params["timestamp"] as? Double ?? 0) / 1000
        let response = params["response"] as? [String: Any] ?? [:]
        let responded: [String: Any] = [
            "status": response["status"] ?? 0,
            "statusText": response["statusText"] ?? "",
            "mimeType": response["mimeType"] ?? "",
            "headers": Self.headers(response["headers"]),
            "timing": Self.timing(request["timings"]) ?? [:],
            "fromDiskCache": response["fromCache"] ?? false,
        ]
        switch method {
        case "network.beforeRequestSent":
            facets.inspectorEvent("Network.requestWillBeSent", [
                "requestId": id,
                "timestamp": timestamp,
                "type": Self.type(of: request),
                "request": ["url": request["url"] ?? "", "method": request["method"] ?? "GET", "headers": Self.headers(request["headers"])],
            ], from: paneID)
        case "network.responseStarted":
            facets.inspectorEvent("Network.responseReceived", ["requestId": id, "timestamp": timestamp, "response": responded], from: paneID)
        case "network.responseCompleted":
            // A response that wasn't reported as it started (from the cache, say) is reported now.
            if facets.networkLogs[paneID]?.requests.last(where: { $0.id == id })?.status == nil {
                facets.inspectorEvent("Network.responseReceived", ["requestId": id, "timestamp": timestamp, "response": responded], from: paneID)
            }
            facets.inspectorEvent("Network.loadingFinished", ["requestId": id, "timestamp": timestamp, "encodedDataLength": response["bytesReceived"] ?? -1], from: paneID)
        case "network.fetchError":
            facets.inspectorEvent("Network.loadingFailed", ["requestId": id, "timestamp": timestamp, "errorText": params["errorText"] ?? "Failed"], from: paneID)
        default:
            break
        }
    }

    /// BiDi gives headers as a list of names with typed values.
    private static func headers(_ value: Any?) -> [String: String] {
        var headers: [String: String] = [:]
        for header in value as? [[String: Any]] ?? [] {
            if let name = header["name"] as? String, let value = (header["value"] as? [String: Any])?["value"] as? String {
                headers[name] = value
            }
        }
        return headers
    }

    /// What was asked for, from the request's destination, or how it was asked for when it has none (fetch, XHR).
    private static func type(of request: [String: Any]) -> String {
        switch request["destination"] as? String ?? "" {
        case "document", "iframe": "Document"
        case "script", "worker", "sharedworker", "serviceworker": "Script"
        case "style": "Stylesheet"
        case "image": "Image"
        case "font": "Font"
        case "audio", "video", "track": "Media"
        default: ["fetch", "xmlhttprequest", "beacon"].contains(request["initiatorType"] as? String ?? "") ? "Fetch" : "Other"
        }
    }

    /// BiDi's timings, in milliseconds with 0 for a part that didn't happen, in the shape WebKit's inspector gives them
    /// (milliseconds after the start, -1 for a part that didn't happen).
    private static func timing(_ value: Any?) -> [String: Any]? {
        guard let timings = value as? [String: Any], let start = timings["fetchStart"] as? Double, start > 0 else { return nil }
        func after(_ key: String) -> Double {
            guard let time = timings[key] as? Double, time > 0 else { return -1 }
            return time - start
        }
        return [
            "startTime": 0,
            "domainLookupStart": after("dnsStart"),
            "domainLookupEnd": after("dnsEnd"),
            "connectStart": after("connectStart"),
            "connectEnd": after("connectEnd"),
            "secureConnectionStart": after("tlsStart"),
            "requestStart": after("requestStart"),
            "responseStart": after("responseStart"),
        ]
    }
}
