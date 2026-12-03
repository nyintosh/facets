import AppKit
import WebKit

/// A key an agent presses (MCP), by its name in the DOM (`Enter`, `ArrowDown`) or as one character, with what each
/// engine needs to send it: Chromium the DOM's names and Windows' key code, WebKit the Mac's key code and characters.
struct PageKey {
    let key: String
    let code: String
    let windowsCode: Int
    let macCode: UInt16
    let characters: String
    /// What the key types, if anything.
    let text: String?

    private static let named: [String: PageKey] = [
        "Enter": PageKey(key: "Enter", code: "Enter", windowsCode: 13, macCode: 36, characters: "\r", text: "\r"),
        "Tab": PageKey(key: "Tab", code: "Tab", windowsCode: 9, macCode: 48, characters: "\t", text: "\t"),
        "Escape": PageKey(key: "Escape", code: "Escape", windowsCode: 27, macCode: 53, characters: "\u{1b}", text: nil),
        "Backspace": PageKey(key: "Backspace", code: "Backspace", windowsCode: 8, macCode: 51, characters: "\u{7f}", text: nil),
        "Delete": PageKey(key: "Delete", code: "Delete", windowsCode: 46, macCode: 117, characters: function(NSDeleteFunctionKey), text: nil),
        "ArrowUp": PageKey(key: "ArrowUp", code: "ArrowUp", windowsCode: 38, macCode: 126, characters: function(NSUpArrowFunctionKey), text: nil),
        "ArrowDown": PageKey(key: "ArrowDown", code: "ArrowDown", windowsCode: 40, macCode: 125, characters: function(NSDownArrowFunctionKey), text: nil),
        "ArrowLeft": PageKey(key: "ArrowLeft", code: "ArrowLeft", windowsCode: 37, macCode: 123, characters: function(NSLeftArrowFunctionKey), text: nil),
        "ArrowRight": PageKey(key: "ArrowRight", code: "ArrowRight", windowsCode: 39, macCode: 124, characters: function(NSRightArrowFunctionKey), text: nil),
        "Home": PageKey(key: "Home", code: "Home", windowsCode: 36, macCode: 115, characters: function(NSHomeFunctionKey), text: nil),
        "End": PageKey(key: "End", code: "End", windowsCode: 35, macCode: 119, characters: function(NSEndFunctionKey), text: nil),
        "PageUp": PageKey(key: "PageUp", code: "PageUp", windowsCode: 33, macCode: 116, characters: function(NSPageUpFunctionKey), text: nil),
        "PageDown": PageKey(key: "PageDown", code: "PageDown", windowsCode: 34, macCode: 121, characters: function(NSPageDownFunctionKey), text: nil),
        "Space": PageKey(key: " ", code: "Space", windowsCode: 32, macCode: 49, characters: " ", text: " "),
    ]

    static let names = named.keys.sorted()

    /// A named key, or a single character.
    init?(_ name: String) {
        if let key = Self.named[name] {
            self = key
        } else if name.count == 1, let scalar = name.uppercased().unicodeScalars.first {
            let windowsCode = scalar.properties.isAlphabetic || ("0"..."9").contains(name) ? Int(scalar.value) : 0
            self.init(key: name, code: "", windowsCode: windowsCode, macCode: 0, characters: name, text: name)
        } else {
            return nil
        }
    }

    private init(key: String, code: String, windowsCode: Int, macCode: UInt16, characters: String, text: String?) {
        self.key = key
        self.code = code
        self.windowsCode = windowsCode
        self.macCode = macCode
        self.characters = characters
        self.text = text
    }

    private static func function(_ key: Int) -> String {
        String(UnicodeScalar(UInt16(key)).map(Character.init) ?? " ")
    }

    /// The modifier names an agent gives, as each engine counts them.
    static let modifiers: [String: (chromium: Int, mac: NSEvent.ModifierFlags)] = [
        "Alt": (1, .option), "Control": (2, .control), "Meta": (4, .command), "Shift": (8, .shift),
    ]
}

/// Lets the first of two answers through: a reply, or the time running out.
final class Answered {
    private var done = false

    func claim() -> Bool {
        defer { done = true }
        return !done
    }
}

/// Real input into a pane's page, as the person's own arrives: trusted events, with the person's activation, so a
/// page can't tell it apart (MCP). Chromium takes it through the DevTools protocol's Input domain; WebKit as the
/// Mac's own events sent to its web view, which the touch layer turns into touches on a touch device. Points are in
/// the page's viewport, in CSS pixels.
extension Facets {
    /// A click; on a device in touch mode a tap, since each engine's touch mode turns the mouse into a finger.
    func click(at point: CGPoint, in pane: Pane, count: Int = 1) async {
        if let page = firefoxPages[pane.id] {
            await page.click(at: point, count: count, touch: pane.usesTouch)
        } else if let view = chromiumViews[pane.id] {
            let point = drawn(point, in: pane, view)
            // Sent together: in touch mode Chromium answers the press only after the release, and a press held
            // waiting for that answer turns into a long press.
            post("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": point.x, "y": point.y], to: view)
            post("Input.dispatchMouseEvent", ["type": "mousePressed", "x": point.x, "y": point.y, "button": "left", "clickCount": count], to: view)
            let release: [String: Any] = ["type": "mouseReleased", "x": point.x, "y": point.y, "button": "left", "clickCount": count]
            // A tap's release is answered only once Chromium has decided it isn't a double tap, so it isn't awaited.
            if pane.usesTouch {
                post("Input.dispatchMouseEvent", release, to: view)
            } else {
                await send("Input.dispatchMouseEvent", release, to: pane.id)
            }
        } else if let webView = webViews[pane.id] {
            mouse([.mouseMoved, .leftMouseDown, .leftMouseUp], at: point, in: webView, clickCount: count)
        }
    }

    /// Moves the pointer there; gives whether that was real input. WebKit takes no pointer moves from an app, so
    /// there the element under the point gets the events a pointer arriving sends, made in the page (untrusted),
    /// and stylesheet `:hover` rules don't apply.
    func hover(at point: CGPoint, in pane: Pane) async -> Bool {
        if let page = firefoxPages[pane.id] {
            await page.hover(at: point)
            return true
        }
        if let view = chromiumViews[pane.id] {
            let point = drawn(point, in: pane, view)
            await send("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": point.x, "y": point.y], to: pane.id)
            return true
        }
        _ = try? await webViews[pane.id]?.evaluateJavaScript("""
        (() => {
          const at = { bubbles: true, cancelable: true, composed: true, view: window, clientX: \(point.x), clientY: \(point.y) };
          const target = document.elementFromPoint(at.clientX, at.clientY);
          if (!target) return;
          for (const type of ['pointerover', 'pointerenter', 'mouseover', 'mouseenter', 'pointermove', 'mousemove']) {
            const options = type.endsWith('enter') ? { ...at, bubbles: false } : at;
            target.dispatchEvent(type.startsWith('pointer') ? new PointerEvent(type, { ...options, pointerType: 'mouse', isPrimary: true }) : new MouseEvent(type, options));
          }
        })()
        """)
        return false
    }

    /// Types text where the page's focus is, a key at a time in WebKit; a line break presses Enter.
    func type(_ text: String, in pane: Pane) async {
        if let page = firefoxPages[pane.id] {
            await page.type(text)
        } else if chromiumViews[pane.id] != nil {
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                if index > 0, let enter = PageKey("Enter") {
                    await press(enter, modifiers: [], in: pane)
                }
                if !line.isEmpty {
                    await send("Input.insertText", ["text": line], to: pane.id)
                }
            }
        } else if let webView = webViews[pane.id] {
            webView.window?.makeFirstResponder(webView)
            for character in text {
                let key = character == "\n" ? PageKey("Enter") : PageKey(String(character))
                if let key {
                    keyboard(key, modifiers: [], in: webView)
                    // At a typist's pace: sent all at once, WebKit has been seen to take a key out of order.
                    try? await Task.sleep(for: Self.keyPace)
                }
            }
        }
    }

    func press(_ key: PageKey, modifiers: [String], in pane: Pane) async {
        if let page = firefoxPages[pane.id] {
            await page.press(key, modifiers: modifiers)
        } else if chromiumViews[pane.id] != nil {
            var event: [String: Any] = ["key": key.key, "code": key.code, "windowsVirtualKeyCode": key.windowsCode, "modifiers": modifiers.compactMap { PageKey.modifiers[$0]?.chromium }.reduce(0, |)]
            event["type"] = key.text == nil ? "rawKeyDown" : "keyDown"
            event["text"] = key.text
            await send("Input.dispatchKeyEvent", event, to: pane.id)
            event["type"] = "keyUp"
            event["text"] = nil
            await send("Input.dispatchKeyEvent", event, to: pane.id)
        } else if let webView = webViews[pane.id] {
            webView.window?.makeFirstResponder(webView)
            keyboard(key, modifiers: modifiers.compactMap { PageKey.modifiers[$0]?.mac }.reduce([]) { $0.union($1) }, in: webView)
        }
    }

    /// A point of the page where Chromium takes it: input comes in the drawn page's points, which the zoom
    /// (Emulation's scale) makes smaller than the page's CSS pixels.
    private func drawn(_ point: CGPoint, in pane: Pane, _ view: ChromiumView) -> CGPoint {
        let zoom = pane.screen.width > 0 && view.drawnSize.width > 0 ? view.drawnSize.width / pane.screen.width : 1
        return CGPoint(x: point.x * zoom, y: point.y * zoom)
    }

    /// Sends input without waiting for Chromium's answer.
    private func post(_ method: String, _ params: [String: Any], to view: ChromiumView) {
        view.sendDevToolsMethod(method, params: params)
    }

    /// The time between two keys typed into a WebKit page.
    private static let keyPace: Duration = .milliseconds(15)

    /// Sends input through the DevTools protocol and waits for Chromium to take it, at most `inputLimit`: Chromium
    /// answers input only once the page has handled it, which a page that isn't drawing never does.
    private func send(_ method: String, _ params: [String: Any], to pane: Pane.ID) async {
        let answered = Answered()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            inspector(pane, send: method, params: params) { _ in
                if answered.claim() { done.resume() }
            }
            Task {
                try? await Task.sleep(for: Self.inputLimit)
                if answered.claim() { done.resume() }
            }
        }
    }

    private static let inputLimit: Duration = .seconds(1)

    /// The Mac's mouse events at a point of the page, sent to its web view as the window would.
    private func mouse(_ types: [NSEvent.EventType], at point: CGPoint, in webView: WKWebView, clickCount: Int) {
        guard let window = webView.window else { return }
        let location = webView.convert(point, to: nil)
        for type in types {
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: type == .leftMouseDown ? 1 : 0) else { continue }
            switch type {
            case .leftMouseDown: webView.mouseDown(with: event)
            case .leftMouseUp: webView.mouseUp(with: event)
            default: webView.mouseMoved(with: event)
            }
        }
    }

    private func keyboard(_ key: PageKey, modifiers: NSEvent.ModifierFlags, in webView: WKWebView) {
        guard let window = webView.window else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: key.characters, charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.macCode) else { continue }
            if type == .keyDown {
                webView.keyDown(with: event)
            } else {
                webView.keyUp(with: event)
            }
        }
    }
}
