import Foundation

/// The script every pane's page runs: it tells the app what the page does (how far down it is scrolled, where its app
/// moves to, what the person clicks and types and, in WebKit, what it logs) and lets the app do the same in it. Only `post`, the way a message leaves the page, differs per engine, and
/// Chromium pages leave the console to Chromium's own events.
enum PaneScript {
    /// The WebKit message handler's name, and the Chromium binding's.
    static let channel = "facets"
    /// The selector of the touch layer's own rule (the finger cursor, below), which the Elements tab leaves out.
    static let touchCursorSelector = "html, html *"
    /// The touch layer's cursor, a circle, and its address as a page asks for it, which the Network tab leaves out.
    private static let touchCircle = "<svg xmlns='http://www.w3.org/2000/svg' width='24' height='24'><circle cx='12' cy='12' r='10' fill='rgba(0,0,0,0.25)' stroke='white' stroke-width='2'/></svg>"
    static let touchCursorAddress = "data:image/svg+xml," + touchCircle

    static let webKit = source(post: "window.webkit.messageHandlers.\(channel).postMessage(message)", reportsConsole: true, providesLocation: true, reportsFollowing: false)
    static let chromium = marked(source(post: "window.\(channel)(JSON.stringify(message))", reportsConsole: false, providesLocation: false, reportsFollowing: false), as: "page")
    /// For Firefox, a function that gets its BiDi channel as its argument.
    static let firefox = "(channel) => {\n" + source(post: "channel(JSON.stringify(message))", reportsConsole: true, providesLocation: false, reportsFollowing: true) + "\n}"

    /// Makes the page's own checks agree with the user agent a pane sends.
    static func identity(platform: String, touchPoints: Int) -> String {
        """
        Object.defineProperty(Navigator.prototype, 'platform', { get: () => '\(platform)' });
        Object.defineProperty(Navigator.prototype, 'maxTouchPoints', { get: () => \(touchPoints) });
        """
    }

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

    /// Moves a single-page app to an address another pane's app moved to.
    static func route(to url: URL) -> String {
        "window.__facetsRoute?.(\(StorageItem.quoted(url.absoluteString)))"
    }

    /// Clicks the element another pane's page named, if this page has it.
    static func click(_ selector: String) -> String {
        "window.__facetsClick?.(\(StorageItem.quoted(selector)))"
    }

    /// Puts what was typed in another pane's field in the same field here, if this page has it.
    static func type(_ value: String, checked: Bool, in selector: String) -> String {
        "window.__facetsType?.(\(StorageItem.quoted(selector)), \(StorageItem.quoted(value)), \(checked))"
    }

    // Scrolling is reported as a share of the scrollable height, since the page is a different length at each width.
    // A page the app moved stays quiet for a moment, so panes never echo each other.
    /// Gives a WebKit page the location it asked for (`id`), or why it can't have it, as the Geolocation API's error
    /// codes: 1 not allowed, 2 not found.
    static func located(_ id: Int, at position: Position) -> String {
        "window.__facetsLocated?.(\(id), \(coordinates(position)))"
    }

    /// A new position for every watch the page has that was answered with one.
    static func moved(to position: Position) -> String {
        "window.__facetsMoved?.(\(coordinates(position)))"
    }

    private static func coordinates(_ position: Position) -> String {
        let heading = position.heading.map { "\($0)" } ?? "null"
        let speed = position.speed.map { "\($0)" } ?? "null"
        return "{ latitude: \(position.latitude), longitude: \(position.longitude), accuracy: \(position.accuracy), heading: \(heading), speed: \(speed) }"
    }

    static func notLocated(_ id: Int, code: Int, message: String) -> String {
        "window.__facetsLocated?.(\(id), null, { code: \(code), message: \(StorageItem.quoted(message)) })"
    }

    private static func source(post: String, reportsConsole: Bool, providesLocation: Bool, reportsFollowing: Bool) -> String {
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
          // A single-page app moving to another address (`pushState`) right after the person's click or key spreads
          // like a link; a move the app makes by itself, at load or by `replaceState`, stays in this pane, as a
          // redirect does. Another pane moves the same way, in the page, so its app keeps its state; on another site
          // (its mobile site, say), or for only a new fragment, it opens the address.
          // WebKit on the Mac has no location for an app's web view, so the page's Geolocation API asks the app, which
          // asks the person and reads the Mac's location. A request runs out after its timeout, as the API's own does;
          // a watch gets the Mac's position once, since a Mac rarely moves, and then each position of a route.
          if (\(providesLocation) && navigator.geolocation) {
            const calls = new Map();
            let last = 0;
            const codes = { PERMISSION_DENIED: 1, POSITION_UNAVAILABLE: 2, TIMEOUT: 3 };
            window.__facetsLocated = (id, place, error) => {
              const call = calls.get(id);
              if (!call) return;
              clearTimeout(call.timer);
              if (!call.watch) calls.delete(id);
              if (place) {
                call.located = true;
                call.success?.({ coords: { altitude: null, altitudeAccuracy: null, heading: null, speed: null, ...place }, timestamp: Date.now() });
              } else {
                call.failure?.({ ...codes, ...error });
              }
            };
            const ask = (success, failure, options, watch) => {
              const id = ++last;
              const call = { success, failure, watch };
              if (Number.isFinite(options?.timeout)) {
                call.timer = setTimeout(() => window.__facetsLocated(id, null, { code: 3, message: 'Timeout expired' }), options.timeout);
              }
              calls.set(id, call);
              post({ kind: 'location', id, origin: location.origin });
              return id;
            };
            window.__facetsMoved = place => {
              for (const [id, call] of calls) {
                if (call.located) window.__facetsLocated(id, place);
              }
            };
            navigator.geolocation.getCurrentPosition = (success, failure, options) => { ask(success, failure, options, false); };
            navigator.geolocation.watchPosition = (success, failure, options) => ask(success, failure, options, true);
            navigator.geolocation.clearWatch = id => { calls.delete(id); };
          }
          // A page the person opens (a link or a form) opens in every pane. Firefox reports no user gesture with a
          // navigation, so the page tells it by the Navigation API; a site's own redirect stays in its pane.
          if (\(reportsFollowing) && window.navigation) {
            navigation.addEventListener('navigate', event => {
              if (event.userInitiated && !event.destination.sameDocument && (event.navigationType === 'push' || event.navigationType === 'replace')) {
                post({ kind: 'follow', url: event.destination.url });
              }
            });
          }
          let routing = false;
          const pushState = history.pushState;
          history.pushState = function (...values) {
            pushState.apply(this, values);
            if (!routing && navigator.userActivation?.isActive) post({ kind: 'route', url: location.href });
          };
          window.__facetsRoute = address => {
            const target = new URL(address);
            if (target.href === location.href) return;
            if (target.origin !== location.origin || (target.pathname === location.pathname && target.search === location.search)) {
              location.href = target.href;
              return;
            }
            routing = true;
            history.pushState(null, '', target.href);
            routing = false;
            dispatchEvent(new PopStateEvent('popstate', { state: null }));
          };
          // Clicks and typing, for Sync Clicks and Typing, each naming its element so another device's page finds the
          // same one: by its id, or by its tags from the nearest id or the root, each with its place among its
          // siblings. Only the person's own count (`isTrusted`), so a page the app moved never echoes. Links and the
          // buttons that send a form already open their page in every pane. On the document, not the window, so a
          // drag the touch layer turned into scrolling isn't a click.
          const path = element => {
            const steps = [];
            for (let at = element; at; at = at.parentElement) {
              if (at.id && /^[A-Za-z][\\w-]*$/.test(at.id)) return ['#' + at.id, ...steps].join(' > ');
              if (!at.parentElement) return [at.localName, ...steps].join(' > ');
              steps.unshift(at.localName + ':nth-child(' + (Array.prototype.indexOf.call(at.parentElement.children, at) + 1) + ')');
            }
          };
          document.addEventListener('click', event => {
            if (!event.isTrusted || !(event.target instanceof Element)) return;
            const control = event.target.closest('a[href], button, input');
            if (control?.matches('a[href]') || (control?.form && control.type === 'submit')) return;
            post({ kind: 'click', selector: path(event.target) });
          }, true);
          document.addEventListener('input', event => {
            const field = event.target;
            if (!event.isTrusted || !(field instanceof HTMLInputElement || field instanceof HTMLTextAreaElement || field instanceof HTMLSelectElement)) return;
            post({ kind: 'input', selector: path(field), value: field.value, checked: field.checked ?? false });
          }, true);
          window.__facetsClick = selector => {
            const element = document.querySelector(selector);
            if (!element) return;
            const at = element.getBoundingClientRect();
            const place = { bubbles: true, cancelable: true, composed: true, view: window, clientX: at.x + at.width / 2, clientY: at.y + at.height / 2, button: 0 };
            // The whole press, since menus often open on the pointer going down rather than on the click.
            for (const type of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) {
              element.dispatchEvent(type.startsWith('pointer') ? new PointerEvent(type, { ...place, pointerType: 'mouse', isPrimary: true }) : new MouseEvent(type, place));
            }
            element.dispatchEvent(new MouseEvent('click', place));
          };
          // The value goes in through the field's own setter, as typing does, so frameworks that watch it see it.
          window.__facetsType = (selector, value, checked) => {
            const field = document.querySelector(selector);
            if (!field) return;
            if (field.type === 'checkbox' || field.type === 'radio') {
              field.checked = checked;
            } else {
              Object.getOwnPropertyDescriptor(Object.getPrototypeOf(field), 'value').set.call(field, value);
            }
            field.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
            field.dispatchEvent(new Event('change', { bubbles: true }));
          };
        })();
        """
    }
}

/// What a pane's page tells the app.
enum PaneMessage {
    case scrolled(ratio: Double)
    case logged(ConsoleEntry)
    case routed(URL)
    case clicked(selector: String)
    case typed(selector: String, value: String, checked: Bool)
    case locationWanted(id: Int, origin: String)
    case followed(URL)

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
        case "route":
            guard let url = (message["url"] as? String).flatMap(URL.init(string:)) else { return nil }
            self = .routed(url)
        case "click":
            guard let selector = message["selector"] as? String else { return nil }
            self = .clicked(selector: selector)
        case "follow":
            guard let url = (message["url"] as? String).flatMap(URL.init(string:)) else { return nil }
            self = .followed(url)
        case "location":
            guard let id = message["id"] as? Int, let origin = message["origin"] as? String else { return nil }
            self = .locationWanted(id: id, origin: origin)
        case "input":
            guard let selector = message["selector"] as? String, let value = message["value"] as? String else { return nil }
            self = .typed(selector: selector, value: value, checked: message["checked"] as? Bool ?? false)
        default:
            return nil
        }
    }
}
