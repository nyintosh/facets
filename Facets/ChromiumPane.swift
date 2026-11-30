import SwiftUI

/// A pane's page in Chromium, for Chrome, Edge, Opera, Brave and Samsung Internet, emulated through the DevTools
/// protocol like Chrome DevTools' device mode: the page lays out at the device's screen size and Chromium draws it at
/// `zoom`.
struct ChromiumPane: NSViewRepresentable {
    let pane: Pane
    let url: URL?
    let zoom: CGFloat
    /// The language the page is told its visitor reads, from Conditions; the Mac's own when nil.
    let language: String?
    let facets: Facets

    final class Coordinator {
        let facets: Facets
        let paneID: Pane.ID
        var device: String?
        var browser: String?
        var touch: Bool?
        var language: String?
        var screen: CGSize?
        var zoom: CGFloat?
        /// The zoom Chromium was last sent, and the redraw at a new zoom waiting for the pane's animation to end.
        var drawnZoom: CGFloat?
        var redraw: Task<Void, Never>?
        var loaded: URL?

        init(facets: Facets, paneID: Pane.ID) {
            self.facets = facets
            self.paneID = paneID
        }
    }

    /// How long a pane's size must hold still, as the window is resized, before Chromium redraws at the new zoom.
    private static let resizeSettle: TimeInterval = 0.2

    func makeCoordinator() -> Coordinator { Coordinator(facets: facets, paneID: pane.id) }

    func makeNSView(context: Context) -> ChromiumView {
        let view = ChromiumView()
        facets.chromiumViews[pane.id] = view
        view.historyChanged = { [facets, id = pane.id] canGoBack, canGoForward in
            facets.historyChanged(id, canGoBack: canGoBack, canGoForward: canGoForward)
        }
        view.loadingChanged = { [facets, id = pane.id, weak view] progress, loading in
            facets.loadingChanged(id, progress: progress, loading: loading)
            if !loading {
                // The loaded page's title, for the history.
                view?.sendDevToolsMethod("Runtime.evaluate", params: ["expression": "document.title"]) { _, result in
                    let reply = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any]
                    facets.titleChanged((reply?["result"] as? [String: Any])?["value"] as? String ?? "")
                    facets.findIcon(in: id)
                }
            }
        }
        // A page the person opens here opens in every pane; this pane already has it.
        view.userNavigated = { [coordinator = context.coordinator] url in
            coordinator.loaded = url
            coordinator.facets.url = url
        }
        view.locationRequested = { [facets] origin, reply in
            facets.askLocation(for: origin, reply: reply)
        }
        view.addressChanged = { [facets, id = pane.id] url in
            facets.addressChanged(url, in: id)
        }
        view.loadStarted = { [facets, id = pane.id] in
            facets.loadErrors[id] = nil
            facets.pageCommitted(id)
        }
        view.loadFailed = { [facets, id = pane.id] code, text, address in
            if let url = URL(string: address), let loadError = LoadError.chromium(code: code, text: text, url: url) {
                facets.loadErrors[id] = loadError
            }
        }
        // The page script's messages arrive as calls of its binding; the console comes from Chromium's own events.
        view.devToolsEvent = { [facets, id = pane.id] method, params in
            if let entry = ConsoleEntry(devToolsEvent: method, params: params) {
                facets.log(entry, in: id)
                return
            }
            guard let event = try? JSONSerialization.jsonObject(with: Data(params.utf8)) as? [String: Any] else { return }
            guard method == "Runtime.bindingCalled" else {
                facets.inspectorEvent(method, event, from: id)
                return
            }
            guard event["name"] as? String == PaneScript.channel,
                  let payload = event["payload"] as? String,
                  let message = PaneMessage(payload) else { return }
            facets.received(message, from: id)
        }
        // Before the site loads, like the emulation: the page script runs in every page this browser opens. With the
        // Page and Runtime domains on, Chromium carries the script and the binding into each new renderer process;
        // without them a cross-site page starts with neither.
        view.sendDevToolsMethod("Page.enable", params: [:])
        view.sendDevToolsMethod("Runtime.enable", params: [:])
        view.sendDevToolsMethod("Log.enable", params: [:])
        view.sendDevToolsMethod("Network.enable", params: [:])
        view.sendDevToolsMethod("Runtime.addBinding", params: ["name": PaneScript.channel])
        view.sendDevToolsMethod("Page.addScriptToEvaluateOnNewDocument", params: ["source": PaneScript.chromium])
        // With the tools showing, the debugger is on from the start; otherwise it waits until they show, so a page
        // with a `debugger` statement doesn't stop a pane nobody is debugging.
        if facets.showsTools {
            facets.debug(pane.id)
        }
        if !facets.conditions.isDefault {
            facets.applyConditions(to: pane.id)
        }
        if facets.disablesCache {
            facets.applyCacheSetting(to: pane.id)
        }
        update(view, context: context)
        return view
    }

    func updateNSView(_ view: ChromiumView, context: Context) {
        update(view, context: context)
    }

    static func dismantleNSView(_ view: ChromiumView, coordinator: Coordinator) {
        view.close()
        coordinator.facets.chromiumViews[coordinator.paneID] = nil
        coordinator.facets.forgetTools(for: coordinator.paneID)
        coordinator.facets.loadingChanged(coordinator.paneID, progress: 1, loading: false)
        coordinator.facets.historyChanged(coordinator.paneID, canGoBack: false, canGoForward: false)
        coordinator.facets.loadErrors[coordinator.paneID] = nil
        coordinator.facets.consoles[coordinator.paneID] = nil
    }

    private func update(_ view: ChromiumView, context: Context) {
        let coordinator = context.coordinator
        guard let device = Device.named(pane.device) else { return }
        if coordinator.device != pane.device || coordinator.browser != pane.browser {
            coordinator.device = pane.device
            coordinator.browser = pane.browser
            emulateIdentity(of: device, in: view)
            view.devToolsTitle = "Chrome DevTools — \(pane.device)"
            coordinator.loaded = nil
            coordinator.touch = nil
        }
        // The language goes with the identity; a change takes effect in the page that's open.
        if coordinator.language != language {
            coordinator.language = language
            emulateIdentity(of: device, in: view)
        }
        // Touch switches in the page that's open, without a reload.
        if coordinator.touch != pane.usesTouch {
            coordinator.touch = pane.usesTouch
            emulateTouch(of: device, in: view)
        }
        // Turning, folding and zooming change only the screen; the page stays, like on a real device.
        if coordinator.screen != pane.screen || coordinator.zoom != zoom {
            let screenChanged = coordinator.screen != pane.screen
            let animated = context.transaction.animation != nil
            coordinator.screen = pane.screen
            coordinator.zoom = zoom
            coordinator.redraw?.cancel()
            if animated || !screenChanged, let drawnZoom = coordinator.drawnZoom {
                // While the pane changes size, by an animation or as the window is resized, Chromium's last drawing
                // scales with it (`drawnSize`), since Chromium can't redraw as fast as the frame moves. A new screen
                // lays the page out at once at the zoom it has; the new zoom is drawn once the pane has settled, sharp.
                if screenChanged {
                    emulateScreen(of: device, zoom: drawnZoom, in: view, coordinator: coordinator)
                }
                coordinator.redraw = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(animated ? Motion.layoutDuration : Self.resizeSettle))
                    guard !Task.isCancelled else { return }
                    emulateScreen(of: device, zoom: zoom, in: view, coordinator: coordinator)
                }
            } else {
                emulateScreen(of: device, zoom: zoom, in: view, coordinator: coordinator)
            }
        }
        if let url, coordinator.loaded != url {
            // A page that's open follows another pane's single-page app in the page.
            if url == facets.revisited {
                // Back or Forward took it there already.
            } else if coordinator.loaded != nil, url == facets.route {
                view.sendDevToolsMethod("Runtime.evaluate", params: ["expression": PaneScript.route(to: url)])
            } else {
                view.load(url)
            }
            coordinator.loaded = url
        }
    }

    private func emulateIdentity(of device: Device, in view: ChromiumView) {
        let identity = Identity.of(device, pane.browser)
        // Phones and tablets draw no scrollbars over the page, like their browsers.
        view.sendDevToolsMethod("Emulation.setScrollbarsHidden", params: ["hidden": device.mobile])
        var userAgent: [String: Any] = ["userAgent": identity.userAgent, "platform": identity.platform]
        userAgent["userAgentMetadata"] = identity.hints
        // Always sent: left out, Chromium would keep the last language it was given.
        userAgent["acceptLanguage"] = language ?? Locale.preferredLanguages.joined(separator: ",")
        view.sendDevToolsMethod("Emulation.setUserAgentOverride", params: userAgent)
    }

    /// A touch device's page always sees a touch screen. In touch mode the mouse also acts as a finger, as in Chrome
    /// DevTools' device mode: taps, dragging that scrolls with a fling, no hover, and Chrome's touch circle for a pointer.
    private func emulateTouch(of device: Device, in view: ChromiumView) {
        let screen = device.touch || pane.usesTouch
        view.sendDevToolsMethod("Emulation.setTouchEmulationEnabled", params: screen ? ["enabled": true, "maxTouchPoints": 5] : ["enabled": false])
        view.sendDevToolsMethod("Emulation.setEmitTouchEventsForMouse", params: ["enabled": pane.usesTouch, "configuration": device.mobile ? "mobile" : "desktop"])
    }

    /// The page lays out at the device's screen and Chromium draws it at `zoom`; once Chromium has it, the view knows
    /// the size of the drawing.
    private func emulateScreen(of device: Device, zoom: CGFloat, in view: ChromiumView, coordinator: Coordinator) {
        let screen = pane.screen
        coordinator.drawnZoom = zoom
        view.sendDevToolsMethod("Emulation.setDeviceMetricsOverride", params: [
            "width": Int(screen.width),
            "height": Int(screen.height),
            "deviceScaleFactor": device.scale,
            "mobile": device.mobile,
            "scale": zoom,
            "screenWidth": Int(screen.width),
            "screenHeight": Int(screen.height),
            "screenOrientation": [
                "type": screen.width > screen.height ? "landscapePrimary" : "portraitPrimary",
                "angle": pane.landscape ? 90 : 0,
            ],
        ], reply: { _, _ in
            view.drawnSize = CGSize(width: screen.width * zoom, height: screen.height * zoom)
        })
    }
}
