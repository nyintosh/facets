import SwiftUI

/// A Firefox pane. Firefox can't draw inside Facets, so the device is a page of the hidden Firefox that Facets drives
/// (`FirefoxPage`), drawn here from its screenshots, with the pane's input sent back to it.
struct FirefoxPane: View {
    let pane: Pane
    let url: URL?
    let facets: Facets
    @State private var page: FirefoxPage?

    private static let download = URL(string: "https://www.mozilla.org/firefox/")!

    var body: some View {
        Group {
            switch page?.state ?? .starting {
            case .starting:
                card("Opening Firefox", systemImage: "globe", description: "\(pane.device) draws its page with the Firefox on this Mac.") {
                    ProgressView()
                        .controlSize(.small)
                }
            case .open:
                if let page {
                    FirefoxPageView(page: page, picture: page.picture, screen: pane.screen, touch: pane.usesTouch)
                }
            case .closed:
                card("Firefox Stopped", systemImage: "exclamationmark.triangle", description: "The page on \(pane.device) closed when Firefox stopped.") {
                    Button("Open Again") { page?.reopen() }
                }
            case .unavailable:
                card(
                    Firefox.app == nil ? "Firefox Isn’t Installed" : "Firefox Couldn’t Start",
                    systemImage: "exclamationmark.triangle",
                    description: Firefox.app == nil ? "Install Firefox to use \(pane.device) in Firefox." : "Firefox didn’t answer Facets."
                ) {
                    if Firefox.app == nil {
                        Link("Get Firefox", destination: Self.download)
                    }
                    Button("Try Again") { page?.reopen() }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .onAppear {
            let page = FirefoxPage(paneID: pane.id, facets: facets)
            self.page = page
            facets.firefoxPages[pane.id] = page
            page.update(pane: pane, url: url)
            Firefox.shared.open(page)
        }
        .onDisappear {
            page?.close()
            // A new view of the same pane may have appeared first, with its own page.
            guard let page, facets.firefoxPages[pane.id] === page else {
                self.page = nil
                return
            }
            self.page = nil
            facets.firefoxPages[pane.id] = nil
            facets.forgetTools(for: pane.id)
            facets.loadingChanged(pane.id, progress: 1, loading: false)
            facets.historyChanged(pane.id, canGoBack: false, canGoForward: false)
            facets.loadErrors[pane.id] = nil
            facets.consoles[pane.id] = nil
        }
        .onChange(of: pane) { page?.update(pane: pane, url: url) }
        .onChange(of: url) { page?.update(pane: pane, url: url) }
    }

    /// What the pane shows instead of its page; a pane too short for all of it, beside bigger ones, leaves out the
    /// description, and one too narrow for the buttons side by side puts them one above the other.
    private func card<Actions: View>(_ title: String, systemImage: String, description: String, @ViewBuilder actions: () -> Actions) -> some View {
        let actions = ViewThatFits(in: .horizontal) {
            HStack {
                actions()
            }
            VStack {
                actions()
            }
        }
        return ViewThatFits(in: .vertical) {
            ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } description: {
                Text(description)
            } actions: {
                actions
            }
            ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } actions: {
                actions
            }
        }
    }
}

/// A Firefox page's latest drawing, scaled to the pane.
private struct FirefoxPageView: NSViewRepresentable {
    let page: FirefoxPage
    let picture: NSImage?
    let screen: CGSize
    let touch: Bool

    func makeNSView(context: Context) -> FirefoxView {
        let view = FirefoxView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: FirefoxView, context: Context) {
        view.page = page
        view.screen = screen
        view.touch = touch
        view.layer?.contents = picture
    }

    static func dismantleNSView(_ view: FirefoxView, coordinator: ()) {
        view.page?.showing = false
    }
}

/// Shows the drawing and sends the pane's mouse, scrolling and keys to the page, at the page's own pixels. The page is
/// drawn only while the pane's window is on screen.
final class FirefoxView: NSView {
    var page: FirefoxPage? {
        didSet { updateShowing() }
    }
    var screen: CGSize = .zero
    var touch = false
    private var occlusion: NSObjectProtocol?
    private var resignedKey: NSObjectProtocol?
    /// Modifier keys held, as last sent to the page.
    private var held: NSEvent.ModifierFlags = []
    /// Keys held, by key code, with the value each went down as, so each comes up as the same key.
    private var pressed: [UInt16: String] = [:]

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contentsGravity = .resize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        occlusion.map(NotificationCenter.default.removeObserver)
        occlusion = window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateShowing() }
            }
        }
        resignedKey.map(NotificationCenter.default.removeObserver)
        resignedKey = window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseKeys() }
            }
        }
        updateShowing()
    }

    override func resignFirstResponder() -> Bool {
        releaseKeys()
        return super.resignFirstResponder()
    }

    /// Keys held when the pane loses the keyboard never come up by themselves; they come up now.
    private func releaseKeys() {
        for value in pressed.values {
            page?.key(value, down: false)
        }
        pressed = [:]
        for (flag, name) in Self.modifiers where held.contains(flag) {
            if let value = FirefoxPage.webDriverKeys[name] {
                page?.key(value, down: false)
            }
        }
        held = []
    }

    private func updateShowing() {
        page?.showing = window?.occlusionState.contains(.visible) == true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    /// Where an event is on the page, in the page's pixels.
    private func point(of event: NSEvent) -> CGPoint {
        let location = convert(event.locationInWindow, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        return CGPoint(
            x: min(max(location.x / bounds.width * screen.width, 0), screen.width - 1),
            y: min(max(location.y / bounds.height * screen.height, 0), screen.height - 1)
        )
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        page?.press(at: point(of: event), button: 0, down: true)
    }

    override func mouseUp(with event: NSEvent) {
        page?.press(at: point(of: event), button: 0, down: false)
    }

    override func mouseDragged(with event: NSEvent) {
        page?.move(to: point(of: event))
    }

    override func mouseMoved(with event: NSEvent) {
        // A finger isn't on the screen between taps.
        guard !touch else { return }
        page?.move(to: point(of: event))
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        page?.press(at: point(of: event), button: Self.secondaryButton, down: true)
    }

    override func rightMouseUp(with event: NSEvent) {
        page?.press(at: point(of: event), button: Self.secondaryButton, down: false)
    }

    override func scrollWheel(with event: NSEvent) {
        guard bounds.width > 0 else { return }
        // A wheel's notches count lines; a trackpad's deltas are points. Both become the page's pixels, and AppKit's
        // "content moves down" is the page scrolling up.
        let lines = event.hasPreciseScrollingDeltas ? 1 : Self.lineHeight
        let scale = screen.width / bounds.width
        page?.scroll(at: point(of: event), by: CGSize(width: -event.scrollingDeltaX * lines * scale, height: -event.scrollingDeltaY * lines * scale))
    }

    override func keyDown(with event: NSEvent) {
        guard let value = Self.value(of: event) else { return }
        page?.key(value, down: true)
        // AppKit sends no key up for a key pressed with ⌘, so a shortcut's key comes up at once.
        if event.modifierFlags.contains(.command) {
            page?.key(value, down: false)
        } else {
            pressed[event.keyCode] = value
        }
    }

    override func keyUp(with event: NSEvent) {
        guard let value = pressed.removeValue(forKey: event.keyCode) else { return }
        page?.key(value, down: false)
    }

    override func flagsChanged(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        for (flag, name) in Self.modifiers where flags.contains(flag) != held.contains(flag) {
            if let value = FirefoxPage.webDriverKeys[name] {
                page?.key(value, down: flags.contains(flag))
            }
        }
        held = flags
    }

    /// A key's WebDriver value: a named key's code point, else what it types (unshifted while ⌘ or ⌃ is down, as a
    /// shortcut's letter).
    private static func value(of event: NSEvent) -> String? {
        if let name = keyNames[event.keyCode] {
            return FirefoxPage.webDriverKeys[name]
        }
        let shortcut = !event.modifierFlags.intersection([.command, .control]).isEmpty
        let characters = shortcut ? event.charactersIgnoringModifiers : event.characters
        return characters?.isEmpty == false ? characters : nil
    }

    private static let secondaryButton = 2
    /// The page's pixels a wheel's line scrolls, about three lines of text as Firefox scrolls them.
    private static let lineHeight: CGFloat = 40
    private static let modifiers: [(NSEvent.ModifierFlags, String)] = [(.shift, "Shift"), (.control, "Control"), (.option, "Alt"), (.command, "Meta")]
    /// The Mac's key codes for keys that type nothing, by their names in `FirefoxPage.webDriverKeys`.
    private static let keyNames: [UInt16: String] = [
        36: "Enter", 76: "Enter", 48: "Tab", 53: "Escape", 51: "Backspace", 117: "Delete",
        126: "ArrowUp", 125: "ArrowDown", 123: "ArrowLeft", 124: "ArrowRight",
        115: "Home", 119: "End", 116: "PageUp", 121: "PageDown",
    ]
}
