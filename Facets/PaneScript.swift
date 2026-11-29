import Foundation

/// The script every pane's page runs: it tells the app what the page does (how far down it is scrolled and, in WebKit,
/// what it logs) and lets the app move it. Only `post`, the way a message leaves the page, differs per engine, and
/// Chromium pages leave the console to Chromium's own events.
enum PaneScript {
    /// The WebKit message handler's name, and the Chromium binding's.
    static let channel = "facets"
    /// The selector of the touch layer's own rule (the finger cursor, below), which the Elements tab leaves out.
    static let touchCursorSelector = "html, html *"
    /// The touch layer's cursor, a circle, and its address as a page asks for it, which the Network tab leaves out.
    private static let touchCircle = "<svg xmlns='http://www.w3.org/2000/svg' width='24' height='24'><circle cx='12' cy='12' r='10' fill='rgba(0,0,0,0.25)' stroke='white' stroke-width='2'/></svg>"
    static let touchCursorAddress = "data:image/svg+xml," + touchCircle

    static let webKit = source(post: "window.webkit.messageHandlers.\(channel).postMessage(message)", reportsConsole: true)
    static let chromium = marked(source(post: "window.\(channel)(JSON.stringify(message))", reportsConsole: false), as: "page")

    /// The addresses the app's own code in a page has, so a recording of the page's script leaves it out: WebKit gives
    /// every user script its own `user-script:` address; Chromium takes the address the script names (`marked`).
    /// The Sources list shows only web and file addresses, so it lists neither.
    static let appSources = ["user-script:", sourceScheme]
    private static let sourceScheme = "facets:"

    /// The app's script, named as the app's own for Chromium (`//# sourceURL`; WebKit ignores it).
    static func marked(_ source: String, as name: String) -> String {
        source + "\n//# sourceURL=\(sourceScheme)\(name)"
    }

    /// Runs `code` in the page and returns its value as text, for the console's prompt in a WebKit pane.
    static let run = "const value = (0, eval)(code); return { text: (window.__facetsFormat ?? String)(value), kept: window.__facetsKeep?.(value) ?? null }"

    /// Turns the WebKit touch layer on or off in the page that's open.
    static func touch(_ on: Bool) -> String {
        "window.__facetsTouch?.(\(on))"
    }

    /// WebKit on the Mac has no touch input. On a touch device's screen (`screen`), or in touch mode, the page sees a
    /// touch screen: `ontouchstart`, and `matchMedia` answering pointer and hover queries as a touch screen does. In
    /// touch mode (`on`) the mouse also acts as a finger: touch events from the button, dragging that scrolls with
    /// momentum and swallows the click, no hover events, and a touch circle for a pointer. Stylesheet
    /// `@media (hover: …)` rules can't be switched from a script, so those stay as on a Mac.
    static func touchLayer(screen: Bool, on: Bool) -> String {
        // A raw string, so the regular expression's backslashes reach the page as they are.
        #"""
        (() => {
          if (window.__facetsTouch) return;
          const screen = \#(screen);
          let on = false;
          const answers = { 'hover': false, 'hover:none': true, 'hover:hover': false,
                            'pointer': true, 'pointer:coarse': true, 'pointer:fine': false, 'pointer:none': false };
          const matchMedia = window.matchMedia.bind(window);
          window.matchMedia = query => matchMedia(screen || on ? String(query).replace(
            /\(\s*(?:any-)?(hover|pointer)\s*(?::\s*([a-z]+))?\s*\)/gi, (whole, feature, value) => {
              const answer = answers[feature.toLowerCase() + (value ? ':' + value.toLowerCase() : '')];
              return answer === undefined ? whole : answer ? '(width >= 0px)' : '(width < 0px)';
            }) : query);
          const touchScreen = () => {
            if (!('ontouchstart' in window)) { window.ontouchstart = null; document.ontouchstart = null; }
          };
          if (screen) touchScreen();
          window.Touch ??= class Touch { constructor(init) { Object.assign(this, init); } };
          window.TouchEvent ??= class TouchEvent extends UIEvent {
            constructor(type, init = {}) {
              super(type, init);
              this.touches = init.touches ?? [];
              this.targetTouches = init.targetTouches ?? [];
              this.changedTouches = init.changedTouches ?? [];
            }
          };

          let target = null, start = null, last = null, moved = false, prevented = false;
          let scroller = null, velocity = { x: 0, y: 0 }, glide = 0;
          const send = (type, event, ended) => {
            const touch = new Touch({ identifier: 1, target, clientX: event.clientX, clientY: event.clientY,
              pageX: event.pageX, pageY: event.pageY, screenX: event.screenX, screenY: event.screenY,
              radiusX: 11, radiusY: 11, force: 1 });
            const touches = ended ? [] : [touch];
            return target.dispatchEvent(new TouchEvent(type, { bubbles: true, cancelable: true, composed: true,
              touches, targetTouches: touches, changedTouches: [touch] }));
          };
          const scrollerOf = element => {
            for (let node = element; node && node !== document.body && node !== document.documentElement; node = node.parentElement) {
              const style = getComputedStyle(node);
              if (/auto|scroll/.test(style.overflowY + style.overflowX) &&
                  (node.scrollHeight > node.clientHeight || node.scrollWidth > node.clientWidth)) return node;
            }
            return document.scrollingElement;
          };
          const editable = element => element.closest?.('input, textarea, select, [contenteditable=""], [contenteditable="true"]');

          window.addEventListener('mousedown', event => {
            if (!on || event.button !== 0) return;
            cancelAnimationFrame(glide);
            target = event.target;
            start = last = event;
            moved = false;
            velocity = { x: 0, y: 0 };
            scroller = scrollerOf(target);
            prevented = !send('touchstart', event, false);
            // A finger drag scrolls instead of selecting text; fields still take the cursor.
            if (!editable(target)) event.preventDefault();
          }, true);
          window.addEventListener('mousemove', event => {
            if (!on) return;
            event.stopImmediatePropagation();
            if (!start || !(event.buttons & 1)) return;
            const dx = event.clientX - last.clientX, dy = event.clientY - last.clientY;
            if (Math.hypot(event.clientX - start.clientX, event.clientY - start.clientY) > 8) moved = true;
            const allowed = send('touchmove', event, false);
            if (moved && allowed && !prevented) {
              scroller.scrollBy(-dx, -dy);
              velocity = { x: dx, y: dy };
            }
            last = event;
          }, true);
          window.addEventListener('mouseup', event => {
            if (!on || !start || event.button !== 0) return;
            send('touchend', event, true);
            start = null;
            if (!moved || prevented) return;
            // The page keeps moving after the finger lifts, slowing down.
            const step = () => {
              velocity = { x: velocity.x * 0.94, y: velocity.y * 0.94 };
              if (Math.hypot(velocity.x, velocity.y) < 0.5) return;
              scroller.scrollBy(-velocity.x, -velocity.y);
              glide = requestAnimationFrame(step);
            };
            glide = requestAnimationFrame(step);
          }, true);
          // After a drag there's no click; after a tap the click goes through, as on iOS.
          window.addEventListener('click', event => {
            if (on && moved) { event.preventDefault(); event.stopImmediatePropagation(); moved = false; }
          }, true);
          for (const type of ['mouseover', 'mouseout', 'mouseenter', 'mouseleave']) {
            window.addEventListener(type, event => { if (on) event.stopImmediatePropagation(); }, true);
          }

          const circle = "\#(touchCircle)";
          // An adopted sheet, so the page's DOM stays exactly as the site serves it.
          const cursor = new CSSStyleSheet();
          cursor.replaceSync('html, html * { cursor: url("data:image/svg+xml,' + encodeURIComponent(circle) + '") 12 12, default !important; }');
          window.__facetsTouch = value => {
            on = value;
            const others = document.adoptedStyleSheets.filter(sheet => sheet !== cursor);
            document.adoptedStyleSheets = on ? [...others, cursor] : others;
            if (on) touchScreen();
          };
          window.__facetsTouch(\#(on));
        })();
        """#
    }

    /// Picks an element on a WebKit page by pointing and clicking, in a script world of its own. Each call waits for
    /// the pointer to reach another element or for a click, and returns that element as a path of tags from the root,
    /// each with its place among its siblings, with whether it was clicked. The click never reaches the page.
    static let pick = """
    const pick = window.facetsPick ??= (() => {
      const pick = { under: null, news: null, resolve: null, stop: new AbortController() };
      pick.tell = () => {
        if (!pick.news || !pick.resolve) return;
        pick.resolve(pick.news);
        pick.news = pick.resolve = null;
      };
      const path = element => {
        const steps = [];
        for (let at = element; at.parentElement; at = at.parentElement) {
          steps.unshift(at.localName + ':nth-child(' + (Array.prototype.indexOf.call(at.parentElement.children, at) + 1) + ')');
        }
        return ['html', ...steps].join(' > ');
      };
      const listen = (types, handle) => {
        for (const type of types) window.addEventListener(type, handle, { capture: true, signal: pick.stop.signal });
      };
      const swallow = event => { event.preventDefault(); event.stopImmediatePropagation(); };
      listen(['mousemove'], event => {
        if (event.target === pick.under || pick.news?.picked) return;
        pick.under = event.target;
        pick.news = { selector: path(event.target), picked: false };
        pick.tell();
      });
      listen(['mousedown', 'mouseup', 'pointerdown', 'pointerup'], swallow);
      listen(['click'], event => {
        swallow(event);
        pick.news = { selector: path(event.target), picked: true };
        pick.tell();
      });
      return pick;
    })();
    return new Promise(resolve => { pick.resolve = resolve; pick.tell(); });
    """

    /// Ends `pick`: its listeners go and a call still waiting returns nothing.
    static let stopPicking = "window.facetsPick?.stop.abort(); window.facetsPick?.resolve?.(null); delete window.facetsPick;"

    /// Moves the page to a share of how far it can scroll, from 0 to 1.
    static func scroll(to ratio: Double) -> String {
        "window.__facetsScrollTo?.(\(ratio))"
    }

    // Scrolling is reported as a share of the scrollable height, since the page is a different length at each width.
    // A page the app moved stays quiet for a moment, so panes never echo each other.
    private static func source(post: String, reportsConsole: Bool) -> String {
        """
        (() => {
          if (window.__facetsScrollTo) return;
          const post = message => { try { \(post) } catch {} };
          // A recording's frame counter (PageTimeline): it lives here, in the app's own script, so the recording
          // leaves its time out as the app's.
          window.__facetsCountFrames = () => {
            window.__facetsFrames = { count: -1, longest: 0, last: performance.now() };
            (function frame(now) {
              const frames = window.__facetsFrames;
              if (!frames) return;
              frames.count += 1;
              frames.longest = Math.max(frames.longest, now - frames.last);
              frames.last = now;
              requestAnimationFrame(frame);
            })(performance.now());
          };
          // Objects read as Chromium's console shows them: their first five fields, then "…".
          const short = value => typeof value === 'string' ? JSON.stringify(value)
            : value && typeof value === 'object' ? (Array.isArray(value) ? `Array(${value.length})` : 'Object') : String(value);
          const format = value => {
            if (typeof value === 'string') return value;
            if (value instanceof Error) return value.stack || String(value);
            if (value instanceof Node) return value.outerHTML?.slice(0, 300) ?? value.nodeName;
            if (value === null || typeof value !== 'object') return String(value);
            if (Array.isArray(value)) {
              return '[' + value.slice(0, 5).map(short).join(', ') + (value.length > 5 ? ', …' : '') + ']';
            }
            const keys = Object.keys(value);
            return '{' + keys.slice(0, 5).map(key => key + ': ' + short(value[key])).join(', ') + (keys.length > 5 ? ', …' : '') + '}';
          };
          window.__facetsFormat = format;
          // Logged objects are kept, the newest few hundred, so the console can open them later through the inspector.
          const kept = new Map();
          let lastKept = 0;
          window.__facetsKeep = value => {
            if (value === null || typeof value !== 'object') return null;
            kept.set(++lastKept, value);
            if (kept.size > 500) kept.delete(kept.keys().next().value);
            return lastKept;
          };
          window.__facetsKept = number => kept.get(number);
          if (\(reportsConsole)) {
            const levels = { log: 'log', info: 'info', warn: 'warning', error: 'error', debug: 'debug' };
            for (const [method, level] of Object.entries(levels)) {
              const original = console[method];
              console[method] = (...values) => {
                // The caller is the stack's second frame, "name@url:line:column", the first being this function.
                const caller = (new Error().stack || '').split('\\n')[1] || '';
                const at = caller.match(/(https?:[^\\s]*?|file:[^\\s]*?):(\\d+):\\d+$/);
                const objects = values.map(value => ({ text: format(value), kept: window.__facetsKeep(value) })).filter(object => object.kept !== null);
                post({ kind: 'console', level, text: values.map(format).join(' '), url: at?.[1], line: at ? Number(at[2]) : undefined, objects });
                original.apply(console, values);
              };
            }
            window.addEventListener('error', event => {
              post({ kind: 'console', level: 'error', text: event.message, url: event.filename || undefined, line: event.lineno || undefined });
            });
            window.addEventListener('unhandledrejection', event => {
              post({ kind: 'console', level: 'error', text: 'Unhandled promise rejection: ' + format(event.reason) });
            });
          }
          const scrollable = () => document.documentElement.scrollHeight - window.innerHeight;
          let quietUntil = 0;
          window.__facetsScrollTo = ratio => {
            quietUntil = Date.now() + 150;
            window.scrollTo({ top: ratio * scrollable(), behavior: 'instant' });
          };
          window.addEventListener('scroll', () => {
            if (Date.now() < quietUntil) return;
            const height = scrollable();
            post({ kind: 'scroll', ratio: height > 0 ? window.scrollY / height : 0 });
          }, { passive: true });
        })();
        """
    }
}

/// What a pane's page tells the app.
enum PaneMessage {
    case scrolled(ratio: Double)
    case logged(ConsoleEntry)

    /// From the message object the script posts: a dictionary from WebKit, or its JSON text from Chromium.
    init?(_ body: Any) {
        let message = (body as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } ?? body
        guard let message = message as? [String: Any], let kind = message["kind"] as? String else { return nil }
        switch kind {
        case "scroll":
            guard let ratio = message["ratio"] as? Double else { return nil }
            self = .scrolled(ratio: ratio)
        case "console":
            guard let text = message["text"] as? String else { return nil }
            let level = (message["level"] as? String).flatMap(ConsoleEntry.Level.init) ?? .log
            // The page counts lines from 1; the protocols, and these entries, from 0.
            var entry = ConsoleEntry(level: level, text: text, url: message["url"] as? String, line: (message["line"] as? Int).map { $0 - 1 })
            entry.objects = (message["objects"] as? [[String: Any]] ?? []).compactMap { object in
                (object["kept"] as? Int).map { (object["text"] as? String ?? "", ConsoleObject.kept($0)) }
            }
            self = .logged(entry)
        default:
            return nil
        }
    }
}
