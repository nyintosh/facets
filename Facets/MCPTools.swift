import AppKit

/// The tools Facets offers an agent over MCP, each a call into what the window already does. A tool acts on the tab
/// in front unless it names another (`tab`, from `list_tabs`), and on every device in it unless it names one.
enum MCPTools {
    static let listener = MCPListener(server: MCP.Server(
        name: "Facets",
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        instructions: "Facets shows one website on many devices at once (phones, tablets, laptops, desktops), each in a real browser engine: WebKit for Safari and every iOS browser, Chromium for Chrome and Samsung Internet. Open a page, take a snapshot to see each device's elements with refs, then click, tap, type, press keys, hover and scroll with real input (by ref, selector or point), wait for what should happen, and read each device's console, network, storage, accessibility audit and load timings, or take and compare screenshots. A tool acts on every device of the tab in front unless it names a device or a tab.",
        tools: definitions,
        call: respond
    ))

    /// Runs a tool for the server. No tool keeps an agent waiting for ever, whatever a page or engine does.
    private static func respond(_ name: String, _ arguments: [String: Any], _ reply: @escaping @MainActor ([String: Any]?) -> Void) {
        let answered = Answered()
        Task {
            let result = await call(name, arguments)
            if answered.claim() { reply(result) }
        }
        Task {
            try? await Task.sleep(for: callLimit)
            if answered.claim() { reply(failure("\(name) took longer than \(callLimit.components.seconds) seconds and was given up; the page or a device may be stuck.")) }
        }
    }

    /// Starts or stops listening as Settings says, at launch and whenever Settings changes.
    static func apply() {
        let defaults = UserDefaults.standard
        let port = defaults.object(forKey: MCPListener.portKey) as? Int ?? MCPListener.defaultPort
        listener.listen(on: defaults.bool(forKey: MCPListener.enabledKey) ? port : nil)
    }

    /// How long a tool waits for each device to take its new page, for pages to finish loading, and for the network
    /// to go quiet, and how long it must stay quiet.
    private static let pageLimit: Duration = .seconds(5)
    private static let callLimit: Duration = .seconds(90)
    private static let loadLimit: Duration = .seconds(30)
    private static let idleLimit: Duration = .seconds(10)
    private static let quiet: Duration = .milliseconds(500)
    /// How long input waits for the page to answer it before the tool returns.
    private static let settle: Duration = .milliseconds(300)
    private static let waitLimitMilliseconds = 10_000

    private static let tab = property("string", "A tab's id from list_tabs; the tab in front when left out.")
    private static let device = property("string", "One device by its name, as list_tabs shows it, or as \"name / browser\" (\"Pixel 10 / Chrome\") where the tab has that device in more than one browser; every device in the tab when left out.")
    /// Where input goes: an element, or a point.
    private static let target: [String: Any] = [
        "selector": property("string", "A CSS selector; the first element it finds on each device."),
        "ref": property("string", "An element's ref from snapshot. Refs belong to one device, so name the device too."),
        "x": property("number", "A point in the device's viewport, in CSS pixels from the left, with y; instead of an element."),
        "y": property("number", "A point in the device's viewport, in CSS pixels from the top, with x."),
    ]
    private static let waitUntil: [String: Any] = ["type": "string", "enum": ["load", "network_idle"], "description": "When the pages count as ready: once they've loaded, or (the default) once their network has also been quiet for half a second, which a single-page app needs to finish drawing."]

    private static let definitions: [[String: Any]] = [
        tool("list_tabs", "Lists the open tabs, each with its id, page and devices (name, browser, engine and screen size). The tab in front is first.", [:]),
        tool("new_tab", "Opens a tab after the one in front, with the devices named (Settings' default devices when left out), and opens a page in it if one is given. Gives the tab's id.", [
            "devices": ["type": "array", "items": ["type": "string"], "description": "The devices, each by its name in its platform's default browser, or as \"name / browser\" (\"MacBook Pro 14\\\" / Chrome\"). Names: \(Device.all.map(\.name).joined(separator: ", "))."],
            "url": property("string", "A page to open in the new tab."),
            "wait_until": waitUntil,
        ]),
        tool("close_tab", "Closes a tab.", ["tab": property("string", "The tab's id from list_tabs.")], required: ["tab"]),
        tool("open", "Opens a page in every device of a tab, like typing it in the address field (a site, a local server such as localhost:3000, or words to search for), and waits for it to be ready.", [
            "url": property("string", "The address to open."),
            "wait_until": waitUntil,
            "wait_for": property("string", "A CSS selector to wait for as well, on every device, up to 10 seconds."),
            "tab": tab,
        ], required: ["url"]),
        tool("navigate", "Goes back, forward or reloads every device of a tab, and waits for the pages to be ready. Back from the first page closes it, as in Safari; forward then opens it again.", [
            "action": ["type": "string", "enum": ["back", "forward", "reload"]],
            "wait_until": waitUntil,
            "tab": tab,
        ], required: ["action"]),
        tool("wait_for", "Waits until something is true on each device: an element is shown, some text is on the page, the address contains something, or the network has gone quiet. Says how long it took on each device, or that it timed out.", [
            "selector": property("string", "A CSS selector for an element that must be there and drawn."),
            "text": property("string", "Text that must be on the page."),
            "url": property("string", "Text the page's address must contain."),
            "network_idle": property("boolean", "The network must be quiet for half a second."),
            "timeout_ms": property("integer", "How long to wait, in milliseconds; 10,000 when left out."),
            "device": device,
            "tab": tab,
        ]),
        tool("snapshot", "Gives each device's page as a tree of what a person sees and can use: links, buttons, fields, headings, images, lists, landmarks, things that react to clicks, and text, each element with a ref (such as e12) that click, type, hover, scroll and screenshot take. Refs last until the next snapshot or a new page.", [
            "device": device,
            "tab": tab,
        ]),
        tool("click", "Clicks an element or a point with real input, as a person would (on a touch device in touch mode, a tap), on each device; scrolls the element into view first.", target.merging([
            "double": property("boolean", "A double-click."),
            "device": device,
            "tab": tab,
        ]) { first, _ in first }),
        tool("type", "Types text with real key presses, into an element (clicked first, to focus it) or wherever the focus is. A line break presses Enter.", target.merging([
            "text": property("string", "What to type."),
            "clear": property("boolean", "Select what the field holds first, so the typing replaces it."),
            "submit": property("boolean", "Press Enter after typing."),
            "device": device,
            "tab": tab,
        ]) { first, _ in first }, required: ["text"]),
        tool("press_key", "Presses a key with real input where the focus is, with modifiers if given.", [
            "key": property("string", "A key's name (\(PageKey.names.joined(separator: ", "))) or one character."),
            "modifiers": ["type": "array", "items": ["type": "string", "enum": PageKey.modifiers.keys.sorted()]],
            "device": device,
            "tab": tab,
        ], required: ["key"]),
        tool("hover", "Moves the pointer over an element or a point, on each device: real input in Chromium; in Safari devices the page gets the pointer events made for it (untrusted, and :hover styles don't apply), since WebKit takes no pointer moves from an app. Devices in touch mode have no hover.", target.merging([
            "device": device,
            "tab": tab,
        ]) { first, _ in first }),
        tool("scroll", "Scrolls the page, or an element that scrolls, on each device: by an amount, or to the top or bottom. Gives where each one is then.", [
            "selector": target["selector"]!,
            "ref": target["ref"]!,
            "delta_x": property("number", "CSS pixels to the right (negative: left)."),
            "delta_y": property("number", "CSS pixels down (negative: up)."),
            "to": ["type": "string", "enum": ["top", "bottom"]],
            "device": device,
            "tab": tab,
        ]),
        tool("add_device", "Adds a device to a tab, in its platform's default browser or the one named.", [
            "device": ["type": "string", "enum": Device.all.map(\.name)],
            "browser": property("string", "Safari, Chrome, Firefox or Samsung Internet, where the device's platform has it."),
            "tab": tab,
        ], required: ["device"]),
        tool("remove_device", "Removes a device from a tab.", [
            "device": property("string", "The device's name, as list_tabs shows it, or as \"name / browser\" where the tab has that device in more than one browser."),
            "tab": tab,
        ], required: ["device"]),
        tool("set_device", "Changes a device in a tab: its screen to any width and height (in CSS pixels, upright), turned to landscape or back, a foldable opened or closed, or back to its own screen. The device keeps its browser, pixel ratio, user agent and touch.", [
            "device": property("string", "The device's name, as list_tabs shows it, or as \"name / browser\" where the tab has that device in more than one browser."),
            "width": property("integer", "The screen's width when upright."),
            "height": property("integer", "The screen's height when upright."),
            "landscape": property("boolean", "Turned to landscape (true) or upright (false)."),
            "unfolded": property("boolean", "A foldable (Galaxy Z Fold, Pixel 9 Pro Fold, iPhone Duo) opened (true) or closed (false)."),
            "reset": property("boolean", "Back to the device's own screen, upright and closed."),
            "tab": tab,
        ], required: ["device"]),
        tool("screenshot", "Takes a PNG screenshot of the page on each device, at the device's real pixel size: the part in view, the whole page, one element, or a region of the view. Returns the images, or with save_to only the files' paths.", [
            "full_page": property("boolean", "The whole page rather than the part in view."),
            "selector": target["selector"]!,
            "ref": target["ref"]!,
            "clip": ["type": "object", "description": "A region of the viewport, in CSS pixels.", "properties": ["x": ["type": "number"], "y": ["type": "number"], "width": ["type": "number"], "height": ["type": "number"]]],
            "save_to": property("string", "A folder to save the PNGs in; the tool then returns their paths, not the images."),
            "device": device,
            "tab": tab,
        ]),
        tool("compare", "Compares how the page looks, per device, with the changed pixels marked in magenta and the share that differs: take_before keeps each device's page as it is now; with_before compares the page now with that; urls opens url_a then url_b and compares them (staging and production, say).", [
            "action": ["type": "string", "enum": ["take_before", "with_before", "urls"]],
            "url_a": property("string", "For urls: the first page."),
            "url_b": property("string", "For urls: the second page, left open."),
            "save_to": property("string", "A folder to save the difference pictures in; the tool then returns their paths, not the images."),
            "device": device,
            "tab": tab,
        ], required: ["action"]),
        tool("console", "Reads each device's console: what the page logged, its warnings and errors, each with where it came from.", [
            "level": ["type": "string", "enum": ["all", "warning", "error"], "description": "The least severe level to include; all when left out."],
            "device": device,
            "tab": tab,
        ]),
        tool("network", "Lists each device's requests since the page opened (id, method, status, type, size, time, address; failed ones say why), filtered if asked; or with an id, one request's headers and bodies.", [
            "filter": property("string", "Text the address must contain."),
            "status": property("string", "A status (404), a class (4xx, 5xx), or failed."),
            "id": property("string", "A request's id from the list, for its details; name the device too."),
            "device": device,
            "tab": tab,
        ]),
        tool("evaluate", "Runs JavaScript in the page on each device and returns what it gives, as JSON when it can be; a promise is waited for.", [
            "expression": property("string", "The JavaScript to run, as typed in a console."),
            "device": device,
            "tab": tab,
        ], required: ["expression"]),
        tool("storage", "Reads or changes each device's local storage, session storage or cookies for the page open: get lists them (or only the key given); set, remove and clear change them and give what's left of that key. Cookies set from here can't be HttpOnly; remove and clear reach HttpOnly ones too.", [
            "area": ["type": "string", "enum": ["local", "session", "cookies"]],
            "action": ["type": "string", "enum": ["get", "set", "remove", "clear"]],
            "key": property("string", "The entry's key or the cookie's name, for set and remove."),
            "value": property("string", "The value, for set."),
            "device": device,
            "tab": tab,
        ], required: ["area", "action"]),
        tool("clear_site_data", "Clears the open site's cookies, storage, IndexedDB and caches on every device of a tab, as Chrome DevTools' Clear Site Data does (switching a site between staging and production, say). Safari devices clear every port of the same host.", [
            "tab": tab,
        ]),
        tool("audit", "Checks the page on each device for accessibility problems with axe-core, and lists each broken rule with the elements that break it and what to fix.", [
            "device": device,
            "tab": tab,
        ]),
        tool("performance", "Reads how the page loaded on each device: first byte, first and largest contentful paint, DOM content loaded, load, blocking time, layout shift, requests and bytes transferred.", [
            "device": device,
            "tab": tab,
        ]),
        tool("set_conditions", "Sets what every device's page is told about its surroundings, in a tab: colour scheme, reduced motion, network speed, a place (its location on every device; its language and time zone on Chromium devices only) and CPU throttling (Chromium devices only). Only what's given changes.", [
            "appearance": ["type": "string", "enum": Conditions.Appearance.allCases.map(\.rawValue)],
            "reduced_motion": property("boolean", "Whether the page is told to reduce motion."),
            "network": ["type": "string", "enum": Conditions.Network.allCases.map(\.rawValue)],
            "place": ["type": "string", "enum": Conditions.Region.allCases.map(\.rawValue)],
            "cpu": ["type": "string", "enum": Conditions.CPU.allCases.map(\.rawValue)],
            "tab": tab,
        ]),
        tool("simulate_route", "Moves every device's location along a route, in a tab, as its GPS would report a walk, a ride or a drive: from one place to another by the way Apple Maps finds, at the pace Apple Maps expects, one position a second with heading and speed. Pages' watchPosition calls get each position. Places are names or addresses, searched for as in Apple Maps, or \"latitude, longitude\". stop ends it; the devices go back to the place from set_conditions, or this Mac's location.", [
            "from": property("string", "Where the devices start."),
            "to": property("string", "Where the devices end."),
            "travel": ["type": "string", "enum": Route.Travel.allCases.map(\.rawValue), "description": "How the devices travel; Walking at first."],
            "rate": ["type": "number", "enum": Facets.routeRates, "description": "How many times faster than real time; 1 at first."],
            "stop": property("boolean", "End the route instead."),
            "tab": tab,
        ]),
    ]

    private static func tool(_ name: String, _ description: String, _ properties: [String: Any], required: [String] = []) -> [String: Any] {
        ["name": name, "description": description, "inputSchema": ["type": "object", "properties": properties, "required": required]]
    }

    private static func property(_ type: String, _ description: String) -> [String: Any] {
        ["type": type, "description": description]
    }

    /// Runs a tool; nil for a tool that doesn't exist.
    private static func call(_ tool: String, _ arguments: [String: Any]) async -> [String: Any]? {
        guard definitions.contains(where: { $0["name"] as? String == tool }) else { return nil }
        switch tool {
        case "list_tabs":
            return text(listTabs())
        case "new_tab":
            var panes: [Pane] = []
            for entry in arguments["devices"] as? [String] ?? [] {
                let parts = entry.components(separatedBy: " / ")
                guard let device = Device.named(parts[0]) else { return failure("No device has the name \(parts[0]).") }
                let browser = parts.count > 1 ? parts[1] : device.platform.defaultBrowser
                guard device.platform.browsers.contains(browser) else { return failure("\(parts[0]) offers \(device.platform.browsers.formatted(.list(type: .or))).") }
                panes.append(Pane(device: parts[0], browser: browser))
            }
            guard let facets = await Tabs.shared.newTab() else { return failure("The tab couldn’t be opened.") }
            // Before its devices are made, so each Safari device's inspector starts as the device does.
            facets.agentAttached = true
            Tabs.shared.show(facets)
            if !panes.isEmpty {
                facets.panes = panes
            }
            guard let address = arguments["url"] as? String, !address.isEmpty else { return text("Tab \(facets.id.uuidString)") }
            return text("Tab \(facets.id.uuidString)\n" + (await loaded(facets, waitUntil: arguments["wait_until"] as? String) { facets.open(address) }))
        default:
            break
        }
        let tabID = arguments["tab"] as? String
        guard let facets = tabID.map({ id in UUID(uuidString: id).flatMap { Tabs.shared.open[$0] } }) ?? Tabs.shared.front else {
            return failure(tabID == nil ? "No Facets window is open." : "No tab has that id; list_tabs gives the open ones.")
        }
        let deviceName = arguments["device"] as? String
        let panes = facets.panes.filter { deviceName == nil || ["add_device", "remove_device", "set_device"].contains(tool) || isNamed($0, deviceName ?? "") }
        if panes.isEmpty, tool != "add_device", tool != "close_tab" {
            return failure(deviceName.map { "The tab has no \($0)." } ?? "The tab has no devices.")
        }
        // A ref belongs to the device whose snapshot gave it.
        if arguments["ref"] != nil, panes.count > 1, !["add_device", "remove_device", "set_device"].contains(tool) {
            return failure("A ref belongs to one device; name the device too, as \"name / browser\" where the tab has it in more than one browser.")
        }
        switch tool {
        case "close_tab":
            Tabs.shared.close(facets)
            return text("Closed the tab.")
        case "open":
            guard let address = arguments["url"] as? String, !address.isEmpty else { return failure("Give the address to open.") }
            var report = await loaded(facets, waitUntil: arguments["wait_until"] as? String) { facets.open(address) }
            if let selector = arguments["wait_for"] as? String {
                report += "\n" + (await waitFor(.selector(selector), in: facets, panes: facets.panes, limit: waitLimitMilliseconds))
            }
            return text(report)
        case "navigate":
            let action: () -> Void
            switch arguments["action"] as? String {
            case "back":
                // From the first page Back closes it, with nothing to wait for.
                if facets.panesWithBack.isEmpty, facets.url != nil {
                    facets.goBack()
                    return text("No page: Back from the first page closed it; forward opens it again.")
                }
                action = facets.goBack
            case "forward": action = facets.goForward
            case "reload": action = facets.reload
            default: return failure("The action is back, forward or reload.")
            }
            return text(await loaded(facets, waitUntil: arguments["wait_until"] as? String, after: action))
        case "wait_for":
            var conditions: [Condition] = []
            if let selector = arguments["selector"] as? String { conditions.append(.selector(selector)) }
            if let text = arguments["text"] as? String { conditions.append(.text(text)) }
            if let url = arguments["url"] as? String { conditions.append(.url(url)) }
            if arguments["network_idle"] as? Bool == true { conditions.append(.networkIdle) }
            guard !conditions.isEmpty else { return failure("Give a selector, text, url or network_idle to wait for.") }
            let limit = arguments["timeout_ms"] as? Int ?? waitLimitMilliseconds
            var lines: [String] = []
            for condition in conditions {
                lines.append(await waitFor(condition, in: facets, panes: panes, limit: limit))
            }
            return text(lines.joined(separator: "\n"))
        case "snapshot":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            let parts = await perDevice(panes) { pane in
                "\(pane.device), \(pane.browser):\n" + ((await evaluate(snapshotScript, in: pane, facets)) ?? "(the page couldn’t be read)")
            }
            return text(parts.joined(separator: "\n\n"))
        case "click", "hover":
            var lines: [String] = []
            for pane in panes {
                switch await point(arguments, in: pane, facets) {
                case .success(let target):
                    let point = target.point
                    if tool == "click" {
                        await facets.click(at: point, in: pane, count: arguments["double"] as? Bool == true ? 2 : 1)
                        lines.append("\(pane.device), \(pane.browser): \(pane.usesTouch ? "tapped" : "clicked") at \(Int(point.x)), \(Int(point.y))" + target.note)
                    } else if pane.usesTouch {
                        lines.append("\(pane.device), \(pane.browser): in touch mode, which has no hover")
                    } else {
                        let real = await facets.hover(at: point, in: pane)
                        lines.append("\(pane.device), \(pane.browser): pointed at \(Int(point.x)), \(Int(point.y))" + target.note + (real ? "" : " (Safari devices: the hover events were made in the page, since WebKit takes no pointer moves from an app; :hover styles don't apply)"))
                    }
                case .failure(let reason):
                    lines.append("\(pane.device), \(pane.browser): \(reason.text)")
                }
            }
            try? await Task.sleep(for: settle)
            return text(lines.joined(separator: "\n"))
        case "type":
            guard let typed = arguments["text"] as? String else { return failure("Give the text to type.") }
            let focuses = arguments["selector"] != nil || arguments["ref"] != nil || arguments["x"] != nil
            // One device at a time: Safari devices take keys through their window's focus, which one shared.
            let lines = await inOrder(panes) { pane in
                let heading = "\(pane.device), \(pane.browser): "
                var notes = ""
                if focuses {
                    switch await point(arguments, in: pane, facets) {
                    case .success(let target):
                        await facets.click(at: target.point, in: pane)
                        notes = target.note
                        // A tap focuses the field a moment after the click does; text sent before that is lost.
                        let field = elementScript(arguments) ?? "document.elementFromPoint(\(target.point.x), \(target.point.y))"
                        guard await waitUntil("(el => !!el && !!document.activeElement && (el === document.activeElement || el.contains(document.activeElement)))(\(field))", in: pane, facets) else {
                            return heading + "the field didn’t take the focus" + notes + "; nothing was typed"
                        }
                    case .failure(let reason):
                        return heading + reason.text
                    }
                }
                if arguments["clear"] as? Bool == true {
                    _ = await evaluate("document.activeElement?.select?.(); 'ok'", in: pane, facets)
                }
                await facets.type(typed, in: pane)
                // The field should hold what was typed (line breaks press Enter, so they aren't in it).
                let expected = typed.replacingOccurrences(of: "\n", with: "")
                let reads = "(el => el?.matches('input, textarea, select') ? el.value : el?.isContentEditable ? el.textContent : null)(document.activeElement) ?? null"
                let holds = await waitUntil("String(\(reads)).includes(\(StorageItem.quoted(expected)))", in: pane, facets)
                let value = await evaluate("\(reads)?.slice(0, 200) ?? null", in: pane, facets)
                if arguments["submit"] as? Bool == true, let enter = PageKey("Enter") {
                    await facets.press(enter, modifiers: [], in: pane)
                }
                guard let value else { return heading + "no field has the focus, so the text went nowhere" + notes }
                return heading + (holds ? "typed; the field holds “\(value)”" : "the typing didn’t reach the field, which holds “\(value)”") + notes + (arguments["submit"] as? Bool == true ? "; pressed Enter" : "")
            }
            try? await Task.sleep(for: settle)
            return text(lines.joined(separator: "\n"))
        case "press_key":
            guard let name = arguments["key"] as? String, let key = PageKey(name) else { return failure("Name a key (\(PageKey.names.joined(separator: ", "))) or give one character.") }
            let modifiers = arguments["modifiers"] as? [String] ?? []
            for pane in panes {
                await facets.press(key, modifiers: modifiers, in: pane)
            }
            try? await Task.sleep(for: settle)
            return text("Pressed \((modifiers + [name]).joined(separator: "+")) on \(panes.map(\.device).formatted(.list(type: .and))).")
        case "scroll":
            let element = elementScript(arguments) ?? "null"
            let move = switch arguments["to"] as? String {
            case "top": "scroller.scrollTo({ top: 0, behavior: 'instant' })"
            case "bottom": "scroller.scrollTo({ top: scroller.scrollHeight, behavior: 'instant' })"
            default: "scroller.scrollBy({ left: \(arguments["delta_x"] as? Double ?? 0), top: \(arguments["delta_y"] as? Double ?? 0), behavior: 'instant' })"
            }
            let script = "(() => { const scroller = \(element) || document.scrollingElement; if (!scroller) return 'nothing scrolls'; \(move); return 'at ' + Math.round(scroller.scrollLeft) + ', ' + Math.round(scroller.scrollTop) + ' of ' + (scroller.scrollWidth - scroller.clientWidth) + ', ' + (scroller.scrollHeight - scroller.clientHeight); })()"
            var lines: [String] = []
            for pane in panes {
                lines.append("\(pane.device), \(pane.browser): " + (await evaluate(script, in: pane, facets) ?? "couldn’t scroll"))
            }
            try? await Task.sleep(for: settle)
            return text(lines.joined(separator: "\n"))
        case "add_device":
            guard let deviceName, let device = Device.named(deviceName) else { return failure("No device has that name.") }
            let browser = arguments["browser"] as? String ?? device.platform.browsers[0]
            guard device.platform.browsers.contains(browser) else {
                return failure("\(deviceName) offers \(device.platform.browsers.formatted(.list(type: .or))).")
            }
            if facets.url == nil {
                facets.panes.append(Pane(device: deviceName, browser: browser))
                return text("Added \(deviceName) in \(browser).")
            }
            return text("Added \(deviceName) in \(browser).\n" + (await loaded(facets, waitUntil: nil) { facets.panes.append(Pane(device: deviceName, browser: browser)) }))
        case "remove_device":
            guard let deviceName, let index = facets.panes.firstIndex(where: { isNamed($0, deviceName) }) else { return failure("The tab has no device by that name.") }
            if let ambiguity = ambiguity(of: deviceName, in: facets.panes) {
                return failure(ambiguity)
            }
            facets.panes.remove(at: index)
            return text("Removed \(deviceName).")
        case "set_device":
            guard let deviceName, let index = facets.panes.firstIndex(where: { isNamed($0, deviceName) }) else { return failure("The tab has no device by that name.") }
            if let ambiguity = ambiguity(of: deviceName, in: facets.panes) {
                return failure(ambiguity)
            }
            if arguments["reset"] as? Bool == true {
                facets.panes[index].customScreen = nil
                facets.panes[index].landscape = false
                facets.panes[index].unfolded = false
            }
            if let unfolded = arguments["unfolded"] as? Bool {
                guard Device.named(deviceName)?.unfolded != nil else { return failure("\(deviceName) doesn’t fold.") }
                facets.panes[index].unfolded = unfolded
            }
            let width = arguments["width"] as? Int, height = arguments["height"] as? Int
            if width != nil || height != nil {
                let upright = facets.panes[index].customScreen ?? Device.named(deviceName)?.size ?? .zero
                guard (width ?? 1) > 0, (height ?? 1) > 0 else { return failure("A screen needs a width and height above 0.") }
                facets.panes[index].customScreen = CGSize(width: CGFloat(width ?? Int(upright.width)), height: CGFloat(height ?? Int(upright.height)))
            }
            if let landscape = arguments["landscape"] as? Bool {
                facets.panes[index].landscape = landscape
            }
            // The page lays itself out again for the new screen.
            try? await Task.sleep(for: quiet)
            let screen = facets.panes[index].screen
            let pane = facets.panes[index]
            return text("\(deviceName) now has a \(Int(screen.width)) × \(Int(screen.height)) screen: " + (pane.customScreen == nil ? "its own size" : "a size set here") + (pane.unfolded ? ", open" : "") + (pane.landscape ? ", in landscape." : ", upright."))
        case "screenshot":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            let clip = arguments["clip"] as? [String: Double]
            let element = elementScript(arguments)
            var shots: [(Pane, Data?)] = []
            for pane in panes {
                var area: CGRect?
                if let clip {
                    area = CGRect(x: clip["x"] ?? 0, y: clip["y"] ?? 0, width: clip["width"] ?? 0, height: clip["height"] ?? 0)
                } else if let element {
                    let box = await evaluate("(el => { if (!el) return null; el.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'instant' }); const r = el.getBoundingClientRect(); return JSON.stringify([r.x, r.y, r.width, r.height]); })(\(element))", in: pane, facets)
                    guard let numbers = box.flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [Double] }), numbers.count == 4 else {
                        shots.append((pane, nil))
                        continue
                    }
                    area = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
                }
                let png: Data? = await withCheckedContinuation { done in
                    facets.capture(pane, fullPage: area == nil && arguments["full_page"] as? Bool == true) { done.resume(returning: $0) }
                }
                shots.append((pane, area.flatMap { area in png.flatMap { crop($0, to: area, screenWidth: pane.screen.width) } } ?? (area == nil ? png : nil)))
            }
            return images(shots, saveTo: arguments["save_to"] as? String, site: facets.siteName ?? "page", label: "screenshot")
        case "compare":
            return await compare(arguments, facets, panes)
        case "console":
            let levels: Set<ConsoleEntry.Level> = switch arguments["level"] as? String {
            case "error": [.error]
            case "warning": [.warning, .error]
            default: [.log, .info, .warning, .error, .debug, .input, .result]
            }
            return text(panes.map { pane in
                let lines = (facets.consoles[pane.id] ?? []).filter { levels.contains($0.level) }.map { entry in
                    "[\(entry.level.rawValue)] " + entry.text + (entry.repeats > 1 ? " (×\(entry.repeats))" : "") + (entry.source.map { "  — \($0)" } ?? "")
                }
                return "\(pane.device), \(pane.browser):\n" + (lines.isEmpty ? "  (nothing)" : lines.map { "  " + $0 }.joined(separator: "\n"))
            }.joined(separator: "\n\n"))
        case "network":
            if let id = arguments["id"] as? String {
                guard panes.count == 1, let pane = panes.first else { return failure("A request's id belongs to one device; name the device too.") }
                guard let request = facets.networkLogs[pane.id]?.requests.first(where: { $0.id == id }) else { return failure("\(pane.device) has no request with that id.") }
                return text(await details(request, in: pane, facets))
            }
            let filter = arguments["filter"] as? String
            let status = arguments["status"] as? String
            return text(panes.map { pane in
                let lines = (facets.networkLogs[pane.id]?.requests ?? []).filter { request in
                    (filter.map { request.url.localizedCaseInsensitiveContains($0) } ?? true) && (status.map { matches(request, status: $0) } ?? true)
                }.map { request in
                    let time = request.end.map { "\(Int((($0 - request.start) * 1000).rounded())) ms" } ?? "pending"
                    let outcome = request.failure.map { "failed: \($0)" } ?? request.status.map(String.init) ?? "–"
                    let size = request.fromCache ? "cache" : request.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "–"
                    return "  [\(request.id)] \(request.method) \(outcome) \(request.kind.rawValue) \(size) \(time) \(request.url)"
                }
                return "\(pane.device), \(pane.browser):\n" + (lines.isEmpty ? "  (no requests)" : lines.joined(separator: "\n"))
            }.joined(separator: "\n\n"))
        case "evaluate":
            guard let expression = arguments["expression"] as? String else { return failure("Give the JavaScript to run.") }
            // The value as JSON where it can be, else as text; what it throws comes back as an error.
            let script = """
            (async () => {
              try {
                const value = await (0, eval)(\(StorageItem.quoted(expression)));
                if (value === undefined) return 'undefined';
                try { return JSON.stringify(value) ?? String(value); } catch { return String(value); }
              } catch (error) {
                return 'Error: ' + (error?.stack || error);
              }
            })()
            """
            let lines = await perDevice(panes) { pane in
                let value: String = await withCheckedContinuation { done in
                    facets.evaluateAsync(script, in: pane.id) { done.resume(returning: $0 as? String ?? "(no value)") }
                }
                return "\(pane.device), \(pane.browser): \(value)"
            }
            return text(lines.joined(separator: "\n"))
        case "storage":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            return await storage(arguments, facets, panes)
        case "clear_site_data":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            await withCheckedContinuation { done in facets.clearSiteData { done.resume() } }
            return text("Cleared \(facets.siteName ?? "the site")’s cookies, storage and caches on every device. Reload to start the page afresh.")
        case "audit":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            let parts = await perDevice(panes) { pane in
                let issues: [AuditIssue]? = await withCheckedContinuation { done in
                    facets.audit(pane.id) { done.resume(returning: $0) }
                }
                guard let issues else { return "\(pane.device), \(pane.browser): the audit couldn’t run." }
                let found = issues.sorted { $0.impact < $1.impact }.map { issue in
                    "  \(issue.impact.rawValue): \(issue.id): \(issue.help) (\(issue.helpURL))\n" + issue.elements.prefix(10).map { "    \($0.target): \($0.summary.split(whereSeparator: \.isWhitespace).joined(separator: " "))" }.joined(separator: "\n")
                }
                return "\(pane.device), \(pane.browser): " + (found.isEmpty ? "no problems found." : "\(found.count) rules broken\n" + found.joined(separator: "\n"))
            }
            return text(parts.joined(separator: "\n\n"))
        case "performance":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            let parts = await perDevice(panes) { pane in
                let json: String? = await withCheckedContinuation { done in
                    facets.evaluateAsync(PageTimings.script, in: pane.id) { done.resume(returning: $0 as? String) }
                }
                let values = PageTimings(json: json)?.values ?? [:]
                let lines = PageTimings.Metric.allCases.map { metric in
                    "  \(metric.rawValue): " + (values[metric].map { PageTimings.text($0, metric.unit) } ?? "not measured")
                }
                return "\(pane.device), \(pane.browser):\n" + lines.joined(separator: "\n")
            }
            return text(parts.joined(separator: "\n\n"))
        case "set_conditions":
            var conditions = facets.conditions
            if let value = arguments["appearance"] as? String {
                guard let appearance = Conditions.Appearance(rawValue: value) else { return failure("Unknown appearance.") }
                conditions.appearance = appearance
            }
            if let reduced = arguments["reduced_motion"] as? Bool {
                conditions.reducedMotion = reduced
            }
            if let value = arguments["network"] as? String {
                guard let network = Conditions.Network(rawValue: value) else { return failure("Unknown network.") }
                conditions.network = network
            }
            if let value = arguments["place"] as? String {
                guard let region = Conditions.Region(rawValue: value) else { return failure("Unknown place.") }
                conditions.region = region
            }
            if let value = arguments["cpu"] as? String {
                guard let cpu = Conditions.CPU(rawValue: value) else { return failure("Unknown CPU throttling.") }
                conditions.cpu = cpu
            }
            facets.notice = nil
            facets.conditions = conditions
            return text("Appearance: \(conditions.appearance.rawValue). Reduce Motion: \(conditions.reducedMotion ? "on" : "off"). Network: \(conditions.network.rawValue). Place: \(conditions.region.rawValue). CPU: \(conditions.cpu.rawValue)." + (facets.notice.map { " \($0)." } ?? ""))
        case "simulate_route":
            if arguments["stop"] as? Bool == true {
                facets.stopRoute()
                return text("The route has ended.")
            }
            guard let from = arguments["from"] as? String, let to = arguments["to"] as? String else { return failure("Give from and to, or stop.") }
            var travel = Route.Travel.walking
            if let value = arguments["travel"] as? String {
                guard let given = Route.Travel(rawValue: value) else { return failure("Unknown travel.") }
                travel = given
            }
            if let rate = arguments["rate"] as? Double {
                guard Facets.routeRates.contains(rate) else { return failure("The rate is one of \(Facets.routeRates.map { $0.formatted() }.formatted(.list(type: .or))).") }
                facets.routeRate = rate
            }
            do {
                let route = try await Route.find(from: from, to: to, travel: travel)
                facets.simulate(route)
                let length = Measurement(value: route.length, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
                let time = Duration.seconds(route.duration / facets.routeRate).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
                return text("\(travel.rawValue) from \(route.from) to \(route.to): \(length) at \(route.speed.formatted(.number.precision(.fractionLength(1)))) m/s, \(time) at \(facets.routeRate.formatted())×.")
            } catch {
                return failure(error.localizedDescription)
            }
        default:
            return nil
        }
    }

    /// Does what loads pages, then waits for every device to be ready, and says how each one did. Safari devices'
    /// inspectors connect first, as when the developer tools open, so their requests are recorded and the network
    /// can be watched.
    private static func loaded(_ facets: Facets, waitUntil: String?, after action: () -> Void) async -> String {
        facets.agentAttached = true
        let pagesBefore = facets.pageCounts
        let start = ContinuousClock.now
        action()
        let settled = await settle(facets, panes: facets.panes, start: start, pagesBefore: pagesBefore, idle: waitUntil != "load", idleLimit: idleLimit)
        // Where each device really is: a redirect, or a device that didn't move, shows here.
        let addresses = await perDevice(facets.panes) { pane in (await evaluate("location.href", in: pane, facets)) ?? "" }
        let lines = facets.panes.enumerated().map { index, pane in
            var state = facets.loadErrors[pane.id].map { "\($0.title). \($0.detail)" }
                ?? (settled.loadedAt[pane.id] == nil ? "still loading" : settled.busy[pane.id] != nil ? "loaded" : "ready")
            if let loaded = settled.loadedAt[pane.id] {
                state += "; loaded in \(seconds(loaded - start))"
            }
            if let holding = settled.busy[pane.id] {
                state += "; its site’s network was still busy \(seconds(idleLimit)) after it loaded (\(holding))"
            } else if let quiet = settled.quietSince[pane.id] {
                state += "; network quiet from \(seconds(quiet - start))"
            }
            if let longLived = settled.longLived[pane.id], !longLived.requests.isEmpty {
                state += "; not waited for, open over \(seconds(longLived.limit)): \(longLived.requests.prefix(3).joined(separator: ", "))"
            }
            if let opened = facets.url?.absoluteString, !addresses[index].isEmpty, addresses[index] != opened {
                state += "; at \(addresses[index])"
            }
            return "\(pane.device), \(pane.browser): \(state)"
        }
        return "\(facets.url?.absoluteString ?? "No page") (\(seconds(ContinuousClock.now - start)) in all)\n" + lines.joined(separator: "\n")
    }

    /// How each device settled.
    private struct Settled {
        /// When each device had its new page loaded.
        var loadedAt: [Pane.ID: ContinuousClock.Instant] = [:]
        /// When each device's network went quiet, for good.
        var quietSince: [Pane.ID: ContinuousClock.Instant] = [:]
        /// The devices still busy at the limit, each with a request in flight.
        var busy: [Pane.ID: String] = [:]
        /// The requests left out as long-lived, per device.
        var longLived: [Pane.ID: (limit: Duration, requests: [String])] = [:]
    }

    /// Waits for each device on its own: to take its new page (when `pagesBefore` is given; a single-page app's
    /// move brings none, so that wait ends after `pageLimit`), to load it, and (with `idle`) for its network to be
    /// quiet for half a second, up to `idleLimit` after it loaded. Only the page's own site's documents, scripts,
    /// styles and data count: other sites' requests (analytics, ads, chat), images, video and fonts (lazy images
    /// can stay open), and any request open longer than `longLived` say nothing about whether the page is ready.
    private static func settle(_ facets: Facets, panes: [Pane], start: ContinuousClock.Instant, pagesBefore: [Pane.ID: Int]?, idle: Bool, idleLimit: Duration) async -> Settled {
        let site = facets.url?.host().map(Self.site)
        var settled = Settled()
        var firstSeen: [String: ContinuousClock.Instant] = [:]
        while true {
            let now = ContinuousClock.now
            var waiting = false
            for pane in panes {
                let committed = pagesBefore == nil || facets.pageCounts[pane.id] != pagesBefore?[pane.id] || facets.loadErrors[pane.id] != nil || now - start >= pageLimit
                guard committed, facets.loadProgress[pane.id] == nil else {
                    if now - start < loadLimit { waiting = true }
                    continue
                }
                let loadedAt = settled.loadedAt[pane.id] ?? now
                settled.loadedAt[pane.id] = loadedAt
                guard idle else { continue }
                var inFlight: String?
                for request in facets.networkLogs[pane.id]?.requests ?? [] where request.end == nil && request.failure == nil {
                    guard URL(string: request.url)?.host().map(Self.site) == site, ![.image, .media, .font].contains(request.kind) else { continue }
                    let key = "\(pane.id) \(request.id)"
                    let seen = firstSeen[key] ?? now
                    firstSeen[key] = seen
                    if now - seen > longLived {
                        if !(settled.longLived[pane.id]?.requests.contains(request.url) ?? false) {
                            settled.longLived[pane.id, default: (longLived, [])].requests.append(request.url)
                        }
                    } else if inFlight == nil {
                        inFlight = request.url
                    }
                }
                if let inFlight {
                    settled.quietSince[pane.id] = nil
                    if now - loadedAt < idleLimit {
                        waiting = true
                    } else {
                        settled.busy[pane.id] = inFlight
                    }
                } else {
                    settled.busy[pane.id] = nil
                    let quietSince = settled.quietSince[pane.id] ?? now
                    settled.quietSince[pane.id] = quietSince
                    if now - quietSince < quiet { waiting = true }
                }
            }
            if !waiting {
                return settled
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// How long a request may be open before it no longer counts as network activity.
    private static let longLived: Duration = .seconds(5)

    /// A duration as "1.2 s".
    private static func seconds(_ duration: Duration) -> String {
        let value = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return value.formatted(.number.precision(.fractionLength(1))) + " s"
    }

    /// A host's site, as its last two labels ("example.com" for "api.example.com"), or three where the second-level
    /// label is a country's registry ("example.co.th"); an address (127.0.0.1) or a lone name (localhost) is its own.
    private static func site(_ host: String) -> String {
        let labels = host.split(separator: ".")
        if labels.count < 2 || labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) || host.contains(":") {
            return host
        }
        let registries: Set<Substring> = ["co", "com", "ac", "or", "net", "org", "gov", "edu", "ne", "go", "in"]
        let count = labels.count >= 3 && registries.contains(labels[labels.count - 2]) && labels.last!.count == 2 ? 3 : 2
        return labels.suffix(count).joined(separator: ".")
    }

    /// What wait_for and open can wait for.
    private enum Condition {
        case selector(String), text(String), url(String), networkIdle

        var name: String {
            switch self {
            case .selector(let selector): "“\(selector)”"
            case .text(let text): "the text “\(text)”"
            case .url(let url): "an address with “\(url)”"
            case .networkIdle: "a quiet network"
            }
        }

        /// JavaScript that's true once the condition holds; nil for the network, which the app watches.
        var script: String? {
            switch self {
            case .selector(let selector): "String((el => !!el && el.getClientRects().length > 0)(document.querySelector(\(StorageItem.quoted(selector)))))"
            case .text(let text): "String(!!document.body && document.body.innerText.includes(\(StorageItem.quoted(text))))"
            case .url(let url): "String(location.href.includes(\(StorageItem.quoted(url))))"
            case .networkIdle: nil
            }
        }
    }

    private static func waitFor(_ condition: Condition, in facets: Facets, panes: [Pane], limit milliseconds: Int) async -> String {
        let start = ContinuousClock.now
        let limit = Duration.milliseconds(milliseconds)
        if condition.script == nil {
            facets.agentAttached = true
            let settled = await settle(facets, panes: panes, start: start, pagesBefore: nil, idle: true, idleLimit: limit)
            return panes.map { pane in
                "\(pane.device), \(pane.browser): " + (settled.busy[pane.id].map { "the site’s network was still busy after \(milliseconds) ms (\($0))" } ?? settled.quietSince[pane.id].map { "the network went quiet after \(seconds($0 - start))" } ?? "the network went quiet")
            }.joined(separator: "\n")
        }
        var met: [Pane.ID: Duration] = [:]
        while met.count < panes.count, ContinuousClock.now - start < limit {
            for pane in panes where met[pane.id] == nil {
                if await evaluate(condition.script!, in: pane, facets) == "true" {
                    met[pane.id] = ContinuousClock.now - start
                }
            }
            if met.count < panes.count {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        return panes.map { pane in
            "\(pane.device), \(pane.browser): " + (met[pane.id].map { "\(condition.name) after \(Int($0.components.seconds * 1000 + $0.components.attoseconds / 1_000_000_000_000_000)) ms" } ?? "no \(condition.name) after \(milliseconds) ms")
        }.joined(separator: "\n")
    }

    /// JavaScript for the element a tool names, by ref or selector; nil when it names none.
    private static func elementScript(_ arguments: [String: Any]) -> String? {
        if let ref = arguments["ref"] as? String {
            return "window.__facetsRefs?.get(\(StorageItem.quoted(ref)))?.deref()"
        }
        return (arguments["selector"] as? String).map { "document.querySelector(\(StorageItem.quoted($0)))" }
    }

    private struct Missing: Error {
        let text: String
    }

    /// Where input goes on a device: the middle of the element, scrolled into view first, or the point given.
    /// Where input goes, and what's on top there when it isn't the element named (an overlay, a splash screen).
    private struct Target {
        var point: CGPoint
        var onTop: String?
        /// For a point given, the element there.
        var under: String?
        /// What input waited for before it went.
        var waits: [String] = []

        /// How the result says what the input reached.
        var note: String {
            (waits.isEmpty ? "" : " (\(waits.joined(separator: "; ")))") + (onTop.map { " — but \($0) is on top there, so that’s what got it" } ?? under.map { " (on \($0))" } ?? "")
        }
    }

    /// Where input goes on a device: the point given, if it's in the view, or the middle of the element once it's
    /// ready for input, as a person would wait for it: scrolled into view, shown, holding still for two frames,
    /// enabled, and on top at its middle. Up to `readyLimit`; then the input goes where the element is, with what
    /// wasn't ready said, unless it's out of reach (missing, hidden, disabled, outside the view).
    private static func point(_ arguments: [String: Any], in pane: Pane, _ facets: Facets) async -> Result<Target, Missing> {
        if let x = arguments["x"] as? Double, let y = arguments["y"] as? Double {
            let found = await evaluate("JSON.stringify({ view: innerWidth + ' × ' + innerHeight, inside: \(x) >= 0 && \(y) >= 0 && \(x) < innerWidth && \(y) < innerHeight, under: (el => el ? \(describe) : null)(document.elementFromPoint(\(x), \(y))) })", in: pane, facets)
            let object = found.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
            guard object["inside"] as? Bool == true else {
                return .failure(Missing(text: "\(Int(x)), \(Int(y)) is outside the \(object["view"] as? String ?? "") view; nothing was sent"))
            }
            return .success(Target(point: CGPoint(x: x, y: y), under: object["under"] as? String))
        }
        guard let element = elementScript(arguments) else { return .failure(Missing(text: "name an element (ref or selector) or a point (x and y)")) }
        let script = """
        (async el => {
          if (!el) return JSON.stringify({ missing: true });
          const frame = () => new Promise(done => requestAnimationFrame(() => done()));
          const start = performance.now();
          let last = null;
          let coveredSince = null;
          while (true) {
            el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
            await frame();
            const r = el.getBoundingClientRect();
            const box = [r.x, r.y, r.width, r.height].map(Math.round).join(',');
            const stable = box === last;
            last = box;
            const x = r.x + r.width / 2, y = r.y + r.height / 2;
            const shown = el.isConnected && r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden';
            const inside = x >= 0 && y >= 0 && x < innerWidth && y < innerHeight;
            const enabled = !el.disabled && el.getAttribute('aria-disabled') !== 'true';
            const top = inside ? document.elementFromPoint(x, y) : null;
            const receives = !!top && (top === el || el.contains(top));
            const waited = Math.round(performance.now() - start);
            // Still, but under something else: waiting longer rarely helps, so it goes after half a second.
            coveredSince = shown && inside && stable && enabled && !receives ? (coveredSince ?? performance.now()) : null;
            const coveredLong = coveredSince !== null && performance.now() - coveredSince > 500;
            if ((shown && inside && stable && enabled && receives) || coveredLong || waited > \(readyLimitMilliseconds)) {
              return JSON.stringify({ x, y, shown, inside, stable, enabled, waited, view: innerWidth + ' × ' + innerHeight, onTop: receives || !top ? null : (el => \(describe))(top) });
            }
          }
        })(\(element))
        """
        let found: String? = await withCheckedContinuation { done in
            facets.evaluateAsync(script, in: pane.id) { done.resume(returning: $0 as? String) }
        }
        guard let object = found.flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }), object["missing"] == nil else {
            return .failure(Missing(text: "the element isn’t there"))
        }
        let point = CGPoint(x: object["x"] as? Double ?? 0, y: object["y"] as? Double ?? 0)
        let waited = object["waited"] as? Int ?? 0
        if object["shown"] as? Bool != true {
            return .failure(Missing(text: "the element isn’t shown (no box) after \(waited) ms; nothing was sent"))
        }
        if object["inside"] as? Bool != true {
            return .failure(Missing(text: "the element’s middle is at \(Int(point.x)), \(Int(point.y)), outside the \(object["view"] as? String ?? "") view even after scrolling; nothing was sent"))
        }
        if object["enabled"] as? Bool != true {
            return .failure(Missing(text: "the element is disabled; nothing was sent"))
        }
        var waits: [String] = []
        if object["stable"] as? Bool != true {
            waits.append("it was still moving after \(waited) ms")
        } else if waited > readyNoticeMilliseconds {
            waits.append("waited \(waited) ms for it to be ready")
        }
        return .success(Target(point: point, onTop: object["onTop"] as? String, waits: waits))
    }

    /// How long input waits for its element to be ready, and from how long on the wait is mentioned.
    private static let readyLimitMilliseconds = 3_000
    private static let readyNoticeMilliseconds = 100

    /// Checks a condition in a device's page every 50 ms until it holds, for up to 1.5 s.
    private static func waitUntil(_ condition: String, in pane: Pane, _ facets: Facets) async -> Bool {
        for _ in 0..<30 {
            if await evaluate("String(\(condition))", in: pane, facets) == "true" {
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// JavaScript naming an element `el` briefly, as <div#id.class>.
    private static let describe = "'<' + el.localName + (el.id ? '#' + el.id : '') + [...el.classList].slice(0, 2).map(c => '.' + c).join('') + '>'"

    /// Does the same on every device at once, giving the answers in the devices' order.
    private static func perDevice(_ panes: [Pane], _ work: @escaping (Pane) async -> String) async -> [String] {
        // Started together, each waits on its own device's page at the same time as the others.
        let tasks = panes.map { pane in Task { await work(pane) } }
        var answers: [String] = []
        for task in tasks {
            answers.append(await task.value)
        }
        return answers
    }

    /// Does the same on each device in turn, giving the answers in the devices' order.
    private static func inOrder(_ panes: [Pane], _ work: (Pane) async -> String) async -> [String] {
        var answers: [String] = []
        for pane in panes {
            answers.append(await work(pane))
        }
        return answers
    }

    /// Runs JavaScript in a device's page and gives what it returns as text.
    private static func evaluate(_ script: String, in pane: Pane, _ facets: Facets) async -> String? {
        await withCheckedContinuation { done in
            facets.evaluate(script, in: pane.id) { done.resume(returning: $0 as? String) }
        }
    }

    /// The page as a tree of what a person sees and uses, each element with a ref kept in the page for input.
    private static let snapshotScript = """
    (() => {
      const refs = window.__facetsRefs = new Map();
      const lines = [];
      const limit = 1500;
      const leaves = new Set(['link', 'button', 'textbox', 'searchbox', 'checkbox', 'radio', 'slider', 'combobox', 'img', 'heading', 'clickable', 'switch', 'tab', 'menuitem', 'option']);
      const inputRoles = { button: 'button', submit: 'button', reset: 'button', image: 'button', checkbox: 'checkbox', radio: 'radio', range: 'slider', search: 'searchbox' };
      const tagRoles = { A: 'link', BUTTON: 'button', SELECT: 'combobox', TEXTAREA: 'textbox', IMG: 'img', NAV: 'navigation', MAIN: 'main', ASIDE: 'complementary', FORM: 'form', DIALOG: 'dialog', UL: 'list', OL: 'list', LI: 'listitem', TABLE: 'table', TR: 'row', TD: 'cell', TH: 'columnheader', SUMMARY: 'button', HEADER: 'banner', FOOTER: 'contentinfo' };
      const role = el => {
        const explicit = el.getAttribute('role');
        if (explicit) return explicit.split(' ')[0];
        if (/^H[1-6]$/.test(el.tagName)) return 'heading';
        if (el.tagName === 'A') return el.hasAttribute('href') ? 'link' : null;
        if (el.tagName === 'INPUT') return el.type === 'hidden' ? null : inputRoles[el.type] || 'textbox';
        if (el.tagName === 'IMG' && !el.getAttribute('alt')) return null;
        if (tagRoles[el.tagName]) return tagRoles[el.tagName];
        if (el.isContentEditable && !el.parentElement?.isContentEditable) return 'textbox';
        // What reacts to clicks without saying so: the pointer turns to a hand on it and not on what holds it.
        if (getComputedStyle(el).cursor === 'pointer' && el.parentElement && getComputedStyle(el.parentElement).cursor !== 'pointer') return 'clickable';
        return null;
      };
      const short = text => { const t = (text || '').replace(/\\s+/g, ' ').trim(); return t.length > 80 ? t.slice(0, 79) + '…' : t; };
      const name = (el, kind) => {
        const labelled = el.getAttribute('aria-labelledby');
        const named = el.getAttribute('aria-label') || (labelled && labelled.split(' ').map(id => document.getElementById(id)?.innerText).join(' '));
        if (named) return short(named);
        if (el.labels?.length) return short(el.labels[0].innerText);
        if (el.alt) return short(el.alt);
        if (leaves.has(kind) && !['textbox', 'searchbox', 'combobox'].includes(kind)) return short(el.innerText || el.value || el.title);
        return short(el.title || el.placeholder);
      };
      const shown = el => {
        if (el.getAttribute('aria-hidden') === 'true') return false;
        const style = getComputedStyle(el);
        return style.display !== 'none' && style.visibility !== 'hidden';
      };
      const walk = (node, depth) => {
        for (const child of node.childNodes) {
          if (lines.length >= limit) return;
          if (child.nodeType === Node.TEXT_NODE) {
            const text = short(child.textContent);
            if (text) lines.push('  '.repeat(depth) + '- text: ' + JSON.stringify(text));
            continue;
          }
          if (child.nodeType !== Node.ELEMENT_NODE || ['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'SVG', 'svg'].includes(child.tagName) || !shown(child)) continue;
          const kind = role(child);
          if (!kind) {
            walk(child.shadowRoot || child, depth);
            continue;
          }
          const ref = 'e' + (refs.size + 1);
          refs.set(ref, new WeakRef(child));
          let line = '  '.repeat(depth) + '- ' + kind;
          const label = name(child, kind);
          if (label) line += ' ' + JSON.stringify(label);
          if (kind === 'heading') line += ' [level=' + (child.getAttribute('aria-level') || child.tagName.slice(1)) + ']';
          if (child.disabled || child.getAttribute('aria-disabled') === 'true') line += ' [disabled]';
          if (child.checked || child.getAttribute('aria-checked') === 'true') line += ' [checked]';
          if (child.getAttribute('aria-expanded')) line += ' [expanded=' + child.getAttribute('aria-expanded') + ']';
          if (child.getAttribute('aria-selected') === 'true') line += ' [selected]';
          line += ' [ref=' + ref + ']';
          if (kind === 'link' && child.getAttribute('href')) line += ' ' + child.getAttribute('href');
          if (['textbox', 'searchbox', 'combobox'].includes(kind) && 'value' in child) line += ' value=' + JSON.stringify(short(child.value));
          lines.push(line);
          if (!leaves.has(kind)) walk(child.shadowRoot || child, depth + 1);
        }
      };
      walk(document.body || document.documentElement, 0);
      if (lines.length >= limit) lines.push('… (cut at ' + limit + ' lines)');
      return lines.join('\\n');
    })()
    """

    /// A screenshot's region, in the viewport's CSS pixels, at the picture's own pixels.
    private static func crop(_ png: Data, to area: CGRect, screenWidth: CGFloat) -> Data? {
        guard let image = NSBitmapImageRep(data: png)?.cgImage, screenWidth > 0 else { return nil }
        let scale = CGFloat(image.width) / screenWidth
        let pixels = CGRect(x: (area.minX * scale).rounded(), y: (area.minY * scale).rounded(), width: (area.width * scale).rounded(), height: (area.height * scale).rounded())
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !pixels.isEmpty, let cropped = image.cropping(to: pixels) else { return nil }
        return NSBitmapImageRep(cgImage: cropped).representation(using: .png, properties: [:])
    }

    /// Pictures as the tool's result: inline, or saved in a folder with only their paths given.
    private static func images(_ shots: [(Pane, Data?)], saveTo folder: String?, site: String, label: String, notes: [Pane.ID: String] = [:]) -> [String: Any] {
        var content: [[String: Any]] = []
        let date = Date()
        for (pane, png) in shots {
            let heading = "\(pane.device), \(pane.browser)" + (notes[pane.id].map { ": \($0)" } ?? "")
            guard let png else {
                content.append(["type": "text", "text": heading + (notes[pane.id] == nil ? ": the \(label) couldn’t be taken (is the element there?)" : "")])
                continue
            }
            if let folder {
                let directory = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
                let name = Capture.fileName(site: site, device: "\(pane.device) \(label)", date: date, fullPage: false)
                // Two pictures in the same second get the same name; the later one takes a number.
                var file = directory.appending(path: name)
                var number = 2
                while FileManager.default.fileExists(atPath: file.path) {
                    file = directory.appending(path: (name as NSString).deletingPathExtension + " \(number).png")
                    number += 1
                }
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try png.write(to: file)
                    content.append(["type": "text", "text": "\(heading): \(file.path)"])
                } catch {
                    content.append(["type": "text", "text": "\(heading): couldn’t save to \(directory.path): \(error.localizedDescription)"])
                }
            } else {
                content.append(["type": "text", "text": heading])
                content.append(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"])
            }
        }
        return ["content": content]
    }

    private static func compare(_ arguments: [String: Any], _ facets: Facets, _ panes: [Pane]) async -> [String: Any] {
        func capture(_ pane: Pane) async -> Data? {
            await withCheckedContinuation { done in facets.capture(pane, fullPage: false) { done.resume(returning: $0) } }
        }
        var firsts: [Pane.ID: Data] = [:]
        switch arguments["action"] as? String {
        case "take_before":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            for pane in panes {
                facets.befores[pane.id] = await capture(pane)
            }
            facets.beforeTaken = Date()
            return text("Kept each device’s page as Before. Make the change, then compare with action with_before.")
        case "with_before":
            guard panes.contains(where: { facets.befores[$0.id] != nil }) else { return failure("Nothing was kept yet; use action take_before first.") }
            firsts = facets.befores
        case "urls":
            guard let first = arguments["url_a"] as? String, let second = arguments["url_b"] as? String else { return failure("Give url_a and url_b.") }
            _ = await loaded(facets, waitUntil: nil) { facets.open(first) }
            for pane in panes {
                firsts[pane.id] = await capture(pane)
            }
            _ = await loaded(facets, waitUntil: nil) { facets.open(second) }
        default:
            return failure("The action is take_before, with_before or urls.")
        }
        var shots: [(Pane, Data?)] = []
        var notes: [Pane.ID: String] = [:]
        for pane in panes {
            guard let before = firsts[pane.id].flatMap({ NSBitmapImageRep(data: $0)?.cgImage }), let now = await capture(pane).flatMap({ NSBitmapImageRep(data: $0)?.cgImage }) else {
                shots.append((pane, nil))
                continue
            }
            // As the Compare window does: the second picture drawn at the first's width, from the top.
            let width = min(before.width, CompareView.comparedWidth)
            let height = before.height * width / before.width
            guard let one = CompareView.pixels(of: before, width: width, height: height, drawnHeight: height),
                  let two = CompareView.pixels(of: now, width: width, height: height, drawnHeight: now.height * width / now.width) else {
                shots.append((pane, nil))
                continue
            }
            let difference = ImageDifference(one, two)
            notes[pane.id] = "\((difference.share * 100).formatted(.number.precision(.fractionLength(1))))% of pixels differ"
            let png = CompareView.image(from: difference.pixels, width: width, height: height)
                .flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
                .flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
            shots.append((pane, png))
        }
        return images(shots, saveTo: arguments["save_to"] as? String, site: facets.siteName ?? "page", label: "difference", notes: notes)
    }

    private static func matches(_ request: NetworkRequest, status: String) -> Bool {
        if status == "failed" {
            return request.failure != nil
        }
        guard let code = request.status else { return false }
        if status.count == 3, status.hasSuffix("xx"), let first = Int(status.prefix(1)) {
            return code / 100 == first
        }
        return Int(status) == code
    }

    /// One request's headers and bodies.
    private static func details(_ request: NetworkRequest, in pane: Pane, _ facets: Facets) async -> String {
        let body: String = await withCheckedContinuation { done in
            facets.inspector(pane.id, send: "Network.getResponseBody", params: ["requestId": request.id]) { result in
                guard let text = result?["body"] as? String else { return done.resume(returning: "(not available)") }
                done.resume(returning: result?["base64Encoded"] as? Bool == true ? "(binary, \(text.count * 3 / 4) bytes)" : String(text.prefix(20_000)))
            }
        }
        let headers = { (headers: [String: String]) in headers.sorted { $0.key < $1.key }.map { "  \($0.key): \($0.value)" }.joined(separator: "\n") }
        return """
        \(request.method) \(request.url)
        Status: \(request.failure.map { "failed: \($0)" } ?? request.status.map { "\($0) \(request.statusText)" } ?? "–")
        Request headers:
        \(headers(request.requestHeaders))
        \(request.requestBody.map { "Request body:\n" + String($0.prefix(20_000)) } ?? "")
        Response headers:
        \(headers(request.responseHeaders))
        Response body:
        \(body)
        """
    }

    private static func storage(_ arguments: [String: Any], _ facets: Facets, _ panes: [Pane]) async -> [String: Any] {
        let action = arguments["action"] as? String ?? "get"
        let key = arguments["key"] as? String
        let value = arguments["value"] as? String
        if ["set", "remove"].contains(action), key == nil { return failure("Give the key.") }
        if action == "set", value == nil { return failure("Give the value.") }
        var parts: [String] = []
        for pane in panes {
            let heading = "\(pane.device), \(pane.browser)"
            switch arguments["area"] as? String {
            case "local", "session":
                let area: StorageItem.Area = arguments["area"] as? String == "local" ? .local : .session
                if action != "get" {
                    _ = await evaluate(StorageItem.script(writing: area, key: action == "clear" ? nil : key, value: action == "set" ? value : nil) + "; 'ok'", in: pane, facets)
                }
                let items = StorageItem.items(await evaluate(StorageItem.script(reading: area), in: pane, facets)).filter { key == nil || $0.key == key }
                parts.append("\(heading):\n" + (items.isEmpty ? (key.map { "  \($0) isn’t set" } ?? "  (empty)") : items.map { "  \($0.key) = \($0.value.prefix(500))" }.joined(separator: "\n")))
            case "cookies":
                var cookies: [SiteCookie] = await withCheckedContinuation { done in facets.cookies(in: pane.id) { done.resume(returning: $0) } }
                switch action {
                case "set":
                    _ = await evaluate("document.cookie = \(StorageItem.quoted("\(key!)=\(value!); path=/")); 'ok'", in: pane, facets)
                case "remove", "clear":
                    for cookie in cookies where action == "clear" || cookie.name == key {
                        await withCheckedContinuation { done in facets.removeCookie(cookie, in: pane.id) { done.resume() } }
                    }
                default:
                    break
                }
                if action != "get" {
                    cookies = await withCheckedContinuation { done in facets.cookies(in: pane.id) { done.resume(returning: $0) } }
                }
                cookies = cookies.filter { key == nil || $0.name == key }
                parts.append("\(heading):\n" + (cookies.isEmpty ? "  (no cookies)" : cookies.map { "  \($0.name) = \($0.value.prefix(200))  (\($0.domain)\($0.path)\($0.httpOnly ? ", HttpOnly" : "")\($0.secure ? ", Secure" : ""))" }.joined(separator: "\n")))
            default:
                return failure("The area is local, session or cookies.")
            }
        }
        return text(parts.joined(separator: "\n\n"))
    }

    /// Whether an agent's name is this pane: its device's name, or "name / browser".
    private static func isNamed(_ pane: Pane, _ name: String) -> Bool {
        let parts = name.components(separatedBy: " / ")
        return pane.device == parts[0] && (parts.count < 2 || pane.browser == parts[1])
    }

    /// A device name the tab has in more than one browser doesn't say which one to remove or change.
    private static func ambiguity(of name: String, in panes: [Pane]) -> String? {
        let browsers = Array(Set(panes.filter { isNamed($0, name) }.map(\.browser))).sorted()
        guard browsers.count > 1 else { return nil }
        return "The tab has \(name) in \(browsers.formatted(.list(type: .and))); name one as \"\(name) / \(browsers[0])\"."
    }

    private static func listTabs() -> String {
        let tabs = Tabs.shared.open.values.sorted { first, _ in first === Tabs.shared.front }
        guard !tabs.isEmpty else { return "No Facets window is open." }
        return tabs.map { facets in
            let devices = facets.panes.map { pane in
                let size = pane.screen
                let engine = switch Device.named(pane.device).map({ Identity.of($0, pane.browser).engine }) {
                case .chromium: "Chromium"
                case .firefox: "Gecko"
                case .webKit: "WebKit"
                case nil: ""
                }
                let touch = pane.usesTouch ? ", touch" : ""
                return "  \(pane.device), \(pane.browser) (\(engine)), \(Int(size.width)) × \(Int(size.height))\(pane.customScreen == nil ? "" : " (set)")\(pane.landscape ? ", landscape" : "")\(touch)"
            }
            return "Tab \(facets.id.uuidString)\(facets === Tabs.shared.front ? " (in front)" : "")\n  Page: \(facets.url?.absoluteString ?? "none")\n" + devices.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    private static func text(_ text: String) -> [String: Any] {
        ["content": [["type": "text", "text": text]]]
    }

    private static func failure(_ text: String) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": true]
    }
}
