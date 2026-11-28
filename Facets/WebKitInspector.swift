import WebKit

/// A WebKit pane's inspector protocol. WebKit gives apps no public one, so this drives WebKit's own Web Inspector,
/// kept hidden: its frontend page runs in a web view of its own, where protocol messages can be sent to the page and
/// the ones coming back read. It is private API; when it's missing, nothing connects and the tools show no data.
final class WebKitInspector: NSObject, WKScriptMessageHandler {
    /// Each protocol event from the page, such as `Network.requestWillBeSent`, with its params.
    var event: ((String, [String: Any]) -> Void)?

    private weak var webView: WKWebView?
    private var frontend: WKWebView?
    private var replies: [Int: ([String: Any]?) -> Void] = [:]
    /// Commands sent before the frontend has loaded wait for it, in order.
    private var waiting: [(id: Int, message: String)] = []
    private var nextID = firstID
    /// What waits for the frontend: a page load that should be recorded from its first request.
    private var whenConnected: [() -> Void] = []
    /// Keeps the frontend running; see `stayAwake`.
    private var awake: Timer?

    private static let channel = "facetsInspector"
    /// Ids from here up are this app's commands; the frontend's own count up from 1 and never reach it.
    private static let firstID = 1_000_000_000
    /// How long a page load waits for the frontend before going ahead unrecorded.
    private static let connectTimeout: TimeInterval = 4
    /// How often the frontend is called to keep it running.
    private static let wakeInterval: TimeInterval = 0.5

    /// In the frontend page: every message from the page being inspected arrives through `InspectorFrontendAPI`, which
    /// puts it in a queue the frontend works through from timers. The messages are read as they arrive, before that
    /// queue: WebKit slows a hidden page's timers, and a busy page's events would hold the app's replies up behind
    /// them. Events are copied to the app; replies to the app's own commands go to the app only, since the frontend
    /// never sent them. The frontend brings its window forward when the page stops at a breakpoint; hidden, it
    /// mustn't, or every stop would open Web Inspector over the app.
    private static let hook = """
    const post = message => webkit.messageHandlers.\(channel).postMessage(JSON.stringify(message));
    const isTheApps = message => {
        const outer = typeof message === 'string' ? JSON.parse(message) : message;
        if (outer.id >= \(firstID)) return true;
        if (outer.method === 'Target.dispatchMessageFromTarget') {
            const inner = JSON.parse(outer.params.message);
            if (inner.id >= \(firstID)) { post(inner); return true; }
            if (inner.method) post(inner);
        }
        return false;
    };
    for (const arrival of ['dispatchMessage', 'dispatchMessageAsync']) {
        const forward = InspectorFrontendAPI[arrival].bind(InspectorFrontendAPI);
        InspectorFrontendAPI[arrival] = message => { if (!isTheApps(message)) forward(message); };
    }
    const bringToFront = InspectorFrontendHost.bringToFront.bind(InspectorFrontendHost);
    InspectorFrontendHost.bringToFront = () => { if (!document.hidden) bringToFront(); };
    """

    private static let send = """
    InspectorFrontendHost.sendMessageToBackend(JSON.stringify({
        id, method: 'Target.sendMessageToTarget',
        params: { targetId: WI.assumingMainTarget().identifier, message }
    }));
    """

    init(webView: WKWebView) {
        self.webView = webView
        super.init()
        inspector?.perform(NSSelectorFromString("setDelegate:"), with: self)
    }

    private var inspector: NSObject? {
        webView?.value(forKey: "_inspector") as? NSObject
    }

    /// Whether the inspector's frontend has been asked for; commands sent before it loads wait for it.
    var isConnected: Bool {
        inspector?.value(forKey: "isConnected") as? Bool == true
    }

    /// Loads the inspector's frontend without showing it; once loaded it stays connected.
    func connect() {
        guard frontend == nil, !isConnected else { return }
        inspector?.perform(NSSelectorFromString("connect"))
    }

    /// Runs `action` once the frontend is connected and events flow, so a page loaded from it is recorded from its
    /// first request; if the frontend takes too long, or was never asked to connect, it runs anyway.
    func afterConnecting(_ action: @escaping () -> Void) {
        guard frontend == nil, inspector?.value(forKey: "isConnected") as? Bool == true else {
            action()
            return
        }
        whenConnected.append(action)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.connectTimeout) { [weak self] in self?.connected() }
    }

    private func connected() {
        let actions = whenConnected
        whenConnected = []
        actions.forEach { $0() }
    }

    /// Shows Web Inspector in a window of its own. WebKit docks it inside a pane tall enough to hold it, such as an
    /// iPad's; its own buttons can still dock it.
    func show() {
        inspector?.perform(NSSelectorFromString("show"))
        if frontend != nil {
            inspector?.perform(NSSelectorFromString("detach"))
        }
    }

    /// Sends a protocol command to the page, such as `Network.getResponseBody`; `reply` gets its result, or nil if it
    /// failed.
    func send(_ method: String, params: [String: Any] = [:], reply: (([String: Any]?) -> Void)? = nil) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["id": nextID, "method": method, "params": params]) else {
            reply?(nil)
            return
        }
        replies[nextID] = reply
        waiting.append((nextID, String(decoding: data, as: UTF8.self)))
        nextID += 1
        flush()
    }

    private func flush() {
        guard let frontend else { return }
        for command in waiting {
            frontend.callAsyncJavaScript(Self.send, arguments: ["id": command.id, "message": command.message], in: nil, in: .page)
        }
        waiting = []
    }

    /// WebKit calls this on the inspector's delegate once the frontend page has loaded, shown or not.
    @objc(inspectorFrontendLoaded:) func inspectorFrontendLoaded(_ inspector: NSObject) {
        if inspector.value(forKey: "isVisible") as? Bool == true {
            inspector.perform(NSSelectorFromString("detach"))
        }
        guard frontend == nil, let page = inspector.value(forKey: "inspectorWebView") as? WKWebView else { return }
        page.configuration.userContentController.add(self, name: Self.channel)
        page.callAsyncJavaScript(Self.hook, arguments: [:], in: nil, in: .page) { [weak self] _ in
            self?.frontend = page
            self?.flush()
            self?.connected()
            self?.stayAwake()
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String, let body = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
        if let id = body["id"] as? Int {
            replies.removeValue(forKey: id)?(body["result"] as? [String: Any])
        } else if let method = body["method"] as? String {
            event?(method, body["params"] as? [String: Any] ?? [:])
        }
    }

    /// Keeps the frontend's page running. WebKit suspends a page nothing shows, as this one never is, and what the
    /// inspected page sends doesn't wake it; only a call into it does. Asleep, it shows nothing new in the tools, and
    /// worse, it never sets up the next page a pane navigates to, which WebKit holds until it has, so the pane stays
    /// on its old page for ever. A call that does nothing, at a steady pace, keeps it up.
    private func stayAwake() {
        awake = Timer.scheduledTimer(withTimeInterval: Self.wakeInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.frontend?.evaluateJavaScript("0")
            }
        }
    }

    /// The pane is going away.
    func close() {
        awake?.invalidate()
        frontend?.configuration.userContentController.removeScriptMessageHandler(forName: Self.channel)
        inspector?.perform(NSSelectorFromString("close"))
    }
}
