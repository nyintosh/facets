import ObjectiveC
import SwiftUI
import WebKit

extension WKWebView {
    /// Keeps the page shown (drawing, animating, its timers at full speed) while the window is covered by others or
    /// Facets is behind other apps, as an agent driving it needs; WebKit otherwise treats a covered page as hidden.
    /// WebKit's private `_windowOcclusionDetectionEnabled`; a WebKit without it leaves the page as it was.
    func ignoreWindowOcclusion() {
        let selector = Selector(("_setWindowOcclusionDetectionEnabled:"))
        guard responds(to: selector), let method = class_getInstanceMethod(WKWebView.self, selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Setter.self)(self, selector, false)
    }
}

/// Holds a page at the device's full screen size and shows it at the size SwiftUI gives it: its bounds stay the screen
/// while its frame is the zoomed size, so AppKit scales the drawing and maps clicks back (Zoom to Fit).
final class ScaledWebView: NSView {
    let webView: WKWebView
    var screen: CGSize = .zero {
        didSet { needsLayout = true }
    }

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        addSubview(webView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    /// The page lays out at the device's screen and is scaled uniformly to fit, from the top left; at rest the view is
    /// the screen at the zoom, so it fills it exactly. While the view animates to a new size the page keeps its shape.
    override func layout() {
        super.layout()
        guard screen.width > 0, screen.height > 0, frame.width > 0, frame.height > 0 else { return }
        let scale = min(frame.width / screen.width, frame.height / screen.height)
        setBoundsSize(CGSize(width: frame.width / scale, height: frame.height / scale))
        webView.frame = CGRect(origin: .zero, size: screen)
    }
}

/// A pane's page in Safari's engine (WKWebView), for Safari and every iOS browser, laying out at the device's screen
/// size and shown at the size SwiftUI gives it.
struct WebPane: NSViewRepresentable {
    let pane: Pane
    let url: URL?
    let facets: Facets

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        let facets: Facets
        let paneID: Pane.ID
        var device: String?
        var browser: String?
        var touch: Bool?
        var loaded: URL?
        var loadingObservations: [NSKeyValueObservation] = []
        /// Set from the person's click until that page commits: WebKit asks again for each server redirect, with the
        /// click's navigation type, and a redirect (a mobile site, say) must stay in this pane.
        var followingClick = false

        init(facets: Facets, paneID: Pane.ID) {
            self.facets = facets
            self.paneID = paneID
        }

        /// A page the person opens here (a link or a form) opens in every pane; this pane already has it. Redirects
        /// and pages the app loads stay in their pane.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            let mainFrame = action.targetFrame?.isMainFrame ?? true
            if mainFrame, !followingClick, action.navigationType == .linkActivated || action.navigationType == .formSubmitted, let url = action.request.url {
                followingClick = true
                follow(url)
            }
            return .allow
        }

        /// A link that would open a new window opens in the pane, so every pane stays one device.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url {
                follow(url)
                webView.load(URLRequest(url: url))
            }
            return nil
        }

        /// A file upload control was clicked. WebKit on the Mac shows no panel of its own and takes the click as
        /// cancelled, so the pane shows one on its window, as Safari does.
        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
            guard let window = webView.window else { return nil }
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = parameters.allowsDirectories
            return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            facets.loadErrors[paneID] = nil
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            followingClick = false
            facets.pageCommitted(paneID)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            followingClick = false
            failed(error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            failed(error)
        }

        /// The page script's messages.
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let message = PaneMessage(message.body) {
                facets.received(message, from: paneID)
            }
        }

        private func follow(_ url: URL) {
            loaded = url
            facets.url = url
        }

        private func failed(_ error: Error) {
            let url = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? loaded
            if let url, let loadError = LoadError.webKit(error, url: url) {
                facets.loadErrors[paneID] = loadError
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(facets: facets, paneID: pane.id) }

    func makeNSView(context: Context) -> ScaledWebView {
        // Web Inspector, from Inspect on the pane's bar or Inspect Element in the page's menu; WebKit opens it only with
        // its developer extras on. Inspectable also lets Safari's Develop menu attach to the page.
        let configuration = WKWebViewConfiguration()
        configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = true
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.configuration.userContentController.add(context.coordinator, name: PaneScript.channel)
        let inspector = WebKitInspector(webView: webView)
        inspector.event = { [facets, id = pane.id] method, params in
            facets.inspectorEvent(method, params, from: id)
        }
        facets.webKitInspectors[pane.id] = inspector
        if facets.showsTools || facets.agentAttached {
            inspector.connect()
        }
        if facets.agentAttached {
            webView.ignoreWindowOcclusion()
        }
        facets.webViews[pane.id] = webView
        if facets.showsTools {
            facets.debug(pane.id)
        }
        if !facets.conditions.isDefault {
            facets.applyConditions(to: pane.id)
        }
        if facets.disablesCache {
            facets.applyCacheSetting(to: pane.id)
        }
        let report: @MainActor @Sendable (WKWebView) -> Void = { [facets, id = pane.id] webView in
            facets.loadingChanged(id, progress: webView.estimatedProgress, loading: webView.isLoading)
        }
        let reportHistory: @MainActor @Sendable (WKWebView) -> Void = { [facets, id = pane.id] webView in
            facets.historyChanged(id, canGoBack: webView.canGoBack, canGoForward: webView.canGoForward)
        }
        // WebKit reports these on the main thread.
        context.coordinator.loadingObservations = [
            webView.observe(\.estimatedProgress) { webView, _ in MainActor.assumeIsolated { report(webView) } },
            webView.observe(\.isLoading) { webView, _ in MainActor.assumeIsolated { report(webView) } },
            webView.observe(\.canGoBack) { webView, _ in MainActor.assumeIsolated { reportHistory(webView) } },
            webView.observe(\.canGoForward) { webView, _ in MainActor.assumeIsolated { reportHistory(webView) } },
            webView.observe(\.url) { [facets, id = pane.id] webView, _ in
                MainActor.assumeIsolated {
                    if let url = webView.url {
                        facets.addressChanged(url, in: id)
                    }
                }
            },
            webView.observe(\.title) { [facets, id = pane.id] webView, _ in
                MainActor.assumeIsolated {
                    facets.titleChanged(webView.title ?? "")
                    // The title arrives with the page's head, which names the icon.
                    if webView.title?.isEmpty == false {
                        facets.findIcon(in: id)
                    }
                }
            },
        ]
        let view = ScaledWebView(webView: webView)
        update(view, context: context)
        return view
    }

    func updateNSView(_ view: ScaledWebView, context: Context) {
        update(view, context: context)
    }

    static func dismantleNSView(_ view: ScaledWebView, coordinator: Coordinator) {
        view.webView.stopLoading()
        view.webView.configuration.userContentController.removeScriptMessageHandler(forName: PaneScript.channel)
        coordinator.facets.webViews[coordinator.paneID] = nil
        coordinator.facets.webKitInspectors.removeValue(forKey: coordinator.paneID)?.close()
        coordinator.facets.forgetTools(for: coordinator.paneID)
        coordinator.facets.loadingChanged(coordinator.paneID, progress: 1, loading: false)
        coordinator.facets.historyChanged(coordinator.paneID, canGoBack: false, canGoForward: false)
        coordinator.facets.loadErrors[coordinator.paneID] = nil
        coordinator.facets.consoles[coordinator.paneID] = nil
    }

    private func update(_ view: ScaledWebView, context: Context) {
        view.screen = pane.screen
        let webView = view.webView
        let coordinator = context.coordinator
        let identityChanged = coordinator.device != pane.device || coordinator.browser != pane.browser
        if identityChanged || coordinator.touch != pane.usesTouch, let device = Device.named(pane.device) {
            coordinator.device = pane.device
            coordinator.browser = pane.browser
            coordinator.touch = pane.usesTouch
            emulate(device, in: webView)
            if identityChanged {
                coordinator.loaded = nil
            } else {
                // Touch switches in the page that's open; the scripts above cover the pages after it.
                webView.evaluateJavaScript(PaneScript.touch(pane.usesTouch))
            }
        }
        if let url, coordinator.loaded != url {
            // A page that's open follows another pane's single-page app in the page.
            if url == facets.revisited {
                coordinator.loaded = url
            } else if coordinator.loaded != nil, url == facets.route {
                coordinator.loaded = url
                webView.evaluateJavaScript(PaneScript.route(to: url))
            } else {
                coordinator.loaded = url
                // With the tools open, the load waits for the pane's inspector, so the Network tab has its first requests.
                let load = { [weak webView, weak coordinator] in
                    guard coordinator?.loaded == url else { return }
                    _ = webView?.load(URLRequest(url: url))
                }
                if let inspector = facets.webKitInspectors[pane.id] {
                    inspector.afterConnecting(load)
                } else {
                    load()
                }
            }
        }
    }

    /// The user agent goes on every request; the script makes the page's own checks agree with it. The page script goes
    /// in with it, since changing devices replaces every script.
    private func emulate(_ device: Device, in webView: WKWebView) {
        let identity = Identity.of(device, pane.browser)
        webView.customUserAgent = identity.userAgent
        let touchPoints = device.touch ? 5 : 0
        let source = PaneScript.identity(platform: identity.platform, touchPoints: touchPoints)
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.addUserScript(WKUserScript(source: PaneScript.webKit, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: PaneScript.touchLayer(screen: device.touch, on: pane.usesTouch), injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }
}
