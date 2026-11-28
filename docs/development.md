# Development notes

How the parts fit, and the facts that are easy to get wrong. The README covers what the app does and how to build it.

## How the parts fit

- `Facets/FacetsApp.swift`: the app delegate starts Chromium before launch and stops it after the last browser closes; every toolbar action is also a menu bar command; Settings is a `Settings` scene (`SettingsView.swift`).
- `Facets/Facets.swift`: the window's state, an `@Observable`. The site, the panes, Zoom to Fit, Sync Scrolling and whether the developer tools show are saved as JSON under the `facets` UserDefaults key (fields added later are optional, so older data still loads). Per-pane state that lives only while the app runs: the browsers, load progress, load errors, consoles and whether each can go back or forward.
- `Facets/History.swift`: the pages the window has shown, newest first, saved as JSON in Application Support. A page is recorded when the site changes, so Back and Forward add nothing; its title comes from whichever pane reports one. `HistoryView.swift` has the History window, the History menu's pages and Clear History. `AddressSuggestions.swift` shows the pages suggested while typing in a panel under the address field; the panel never takes the keyboard, so the field's delegate drives it.
- `Facets/Device.swift`: the presets (screen in points, pixel ratio, touch, a foldable's open screen, the simulator device type) and `Identity.of(device, browser)`, which gives the engine, user agent, `navigator.platform` and client hints a browser sends on that device.
- `Facets/ContentView.swift`: the toolbar and the panes. `Bento.swift` places them: every page at one shared zoom, found by binary search, each pane as high and then as far left as it fits (a skyline packer); Arrange Panes picks the order that packs tightest. A pane is dragged by the tab on its bar; nothing moves until the drop.
- `Facets/PaneView.swift`: a pane's bar, its page, the blueprint shown before a site is open, and the load error. The bar takes the first of a fixed ladder of rows that fits its width.
- `Facets/WebPane.swift`: WebKit panes, a `WKWebView` with the device's `customUserAgent` and three user scripts: the identity (`navigator.platform`, `maxTouchPoints`), the page script and the touch layer. The view is scaled by its bounds for the zoom.
- `Facets/ChromiumPane.swift`, `Chromium.h`, `Chromium.mm`: Chromium panes through CEF, each an Alloy-style browser inside the pane's view. Everything the page sees is set through the DevTools protocol (`Emulation.setDeviceMetricsOverride`, whose `scale` is the zoom, `setUserAgentOverride` with client hints, `setTouchEmulationEnabled`, `setEmitTouchEventsForMouse`, `setScrollbarsHidden`); the page script goes in with `Page.addScriptToEvaluateOnNewDocument` and talks back through `Runtime.addBinding`.
- `Facets/PaneScript.swift`: the script every page runs in both engines. It reports how far down the page is scrolled (as a share of the scrollable height, since each width makes the page a different length) for Sync Scrolling, captures WebKit's console, formats values for the console, and holds the WebKit touch layer. `PaneMessage` reads what it posts.
- `Facets/Console.swift`, `ConsoleView.swift`: console lines, from Chromium's `Runtime.consoleAPICalled`, `Runtime.exceptionThrown` and `Log.entryAdded` events or from the WebKit page script, and the console's list, rows and prompt. `Network.swift` builds each pane's request list from the inspector protocols' Network events (Chromium's and WebKit's are nearly the same) and `NetworkView.swift` shows it. `DOMTree.swift` keeps a pane's document from the protocols' DOM events, `Styles.swift` reads an element's rules, and `ElementsView.swift` shows both; the highlight on the page is the engine's own (`Overlay.highlightNode` in Chromium, `DOM.highlightNode` in WebKit). `WebKitInspector.swift` is a WebKit pane's protocol connection, through its hidden Web Inspector (see below); a WebKit page load waits for it while the tools are open, so the first requests are recorded. `ToolsDock.swift` is the developer tools docked under the panes: the tabs, a filter, the device they show (every device or one) and the open tab.
- Inspect opens each engine's own inspector in a window of its own: `ChromiumView.showDevTools` (CEF's DevTools, titled and placed by Facets once its window exists, since CEF leaves it untitled at a default size) and, for WebKit, `Facets.inspect`.
- `Facets/AddressBar.swift`: the address field, an AppKit text field so a click selects the whole address.
- `Facets/LoadError.swift`: each engine's network errors, worded the same way.
- `Facets/Simulator.swift`: Open in Simulator, through `xcrun simctl`.
- `FacetsHelper/`: CEF's helper processes. One `main.cc` builds the five helper apps (plain, Alerts, GPU, Plugin, Renderer).
- `tools/`: `fetch-cef.sh` downloads the pinned CEF build into `Vendor/` and checks its SHA-1; `embed-cef.sh` is the build phase that copies it into the app; `check-bento.sh`, `check-history.sh`, `check-network.sh` and `check-dom.sh` run the checks in `Tests/`.

## Facts that are easy to get wrong

- SwiftUI ignores `NSPrincipalClass`, so the `CefAppProtocol` Chromium requires is added to `NSApplication` with a category, and `sendEvent:` is swizzled on SwiftUI's own application class. Without it, trackpad gestures crash in Chromium panes.
- CEF runs on an external message pump: a timer in the common run loop modes, at most 33 ms apart. `Pump` invalidates the timer before anything else, because inside its own block a timer still counts as valid.
- Each Chromium browser starts on `about:blank`. Emulation commands wait for it, and the site loads only after every command has replied, so the first page already sees the device. The first site replaces the blank page (`location.replace`), so Back never returns to it.
- The page script and binding reach new renderer processes only with `Page.enable` and `Runtime.enable`.
- CEF's framework keeps its `Info.plist` in `Resources`, which Xcode's Embed Frameworks phase rejects. `embed-cef.sh` copies it instead, with `SKIP_EMBEDDED_FRAMEWORKS_VALIDATION` set and user script sandboxing off for the app target.
- The app and its helpers must be signed by the same team, or library validation refuses to load CEF.
- Closing a Chromium browser: `DoClose` removes the host view inside an autorelease pool and returns true. On quit the app answers `terminateLater` and replies once every browser has closed.
- WebKit on the Mac has no touch input, and its `pointer` and `hover` media features always describe a mouse. The touch layer turns the mouse into touch events, scrolls on drag and answers `matchMedia`, but stylesheet `@media (hover: …)` rules can't be switched from a script. Open in Simulator is for those.
- Only a navigation the person starts in a pane spreads to the others: in WebKit a link or form after a click, in Chromium `OnBeforeBrowse` with a user gesture and not a redirect. A site's own redirect, such as to its mobile site, stays in its pane.
- iPadOS browsers send the Mac Safari user agent, as iPadOS does by default. Android presets send Chrome's reduced user agent (`Android 10; K`); the real model is only in the client hints.
- `NSAllowsArbitraryLoadsInWebContent` lets WebKit panes open `http` sites.
- WebKit has no public way for an app to open Web Inspector. Facets turns on the `developerExtrasEnabled` preference before the web view is made and calls `show` on its `_inspector`; without the preference `show` does nothing.
- Anything Facets puts in a page must not change what an inspector shows of the site: the touch cursor is an adopted stylesheet, not a `<style>` element, and is there only while Touch is on.
- Motion lives in `Facets/Motion.swift`: springs with no bounce, quick for changes in place and longer when panes move; with Reduce Motion, panes jump and things fade. Window resizing is never animated. While a pane animates to a new size its page is scaled uniformly as a picture of itself: WebKit through the view's bounds, Chromium by keeping its last drawing (`ChromiumView.drawnSize`, set when Chromium confirms a zoom) and sending the new zoom once the pane is in place, so Chromium never redraws every frame.
- WebKit doesn't draw content in a window that's fully covered, so screenshots of a window opened in the background come out blank.
- Mobile Safari opens each page the app sends to a simulator as it would a link from another app. Right after a first boot it takes a while longer than the boot to accept a URL, so the first one is retried.
- Not sandboxed: the app runs `xcrun simctl`.
- Minimum macOS is 26.0. Don't add `#available` branches.

## Web Inspector without its window

WebKit gives apps no public inspector protocol. Its private inspector object (`_inspector` on a `WKWebView`, with `developerExtrasEnabled` set) can `connect` without showing a window, and its `inspectorWebView` then runs the Web Inspector frontend, where `WI.assumingMainTarget()` exposes every protocol agent. Wrapping `InspectorBackend.dispatch` there forwards the raw protocol messages to the app. Checked on macOS 27.2 for DOM, matched styles, evaluate, network events and a debugger pause and resume. It is private API and can change with any macOS release.
