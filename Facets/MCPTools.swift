import AppKit

/// The tools Facets offers an agent over MCP, each a call into what the window already does. A tool acts on the tab
/// in front unless it names another (`tab`, from `list_tabs`), and on every device in it unless it names one.
enum MCPTools {
    static let listener = MCPListener(server: MCP.Server(
        name: "Facets",
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        instructions: "Facets shows one website on many devices at once (phones, tablets, laptops, desktops), each in a real browser engine: WebKit for Safari and every iOS browser, Chromium for Chrome, Edge, Opera, Brave and Samsung Internet. Open a page, then read each device's console, network, accessibility audit and load timings, run JavaScript in it, or take screenshots to compare how it looks across devices.",
        tools: definitions,
        call: { name, arguments, reply in
            Task { reply(await call(name, arguments)) }
        }
    ))

    /// Starts or stops listening as Settings says, at launch and whenever Settings changes.
    static func apply() {
        let defaults = UserDefaults.standard
        let port = defaults.object(forKey: MCPListener.portKey) as? Int ?? MCPListener.defaultPort
        listener.listen(on: defaults.bool(forKey: MCPListener.enabledKey) ? port : nil)
    }

    /// How long a tool waits for each device to take its new page, and for pages to finish loading.
    private static let pageLimit: Duration = .seconds(5)
    private static let loadLimit: Duration = .seconds(30)

    private static let tab = property("string", "A tab's id from list_tabs; the tab in front when left out.")
    private static let device = property("string", "One device by its name, as list_tabs shows it; every device in the tab when left out.")

    private static let definitions: [[String: Any]] = [
        tool("list_tabs", "Lists the open tabs, each with its id, page and devices (name, browser, engine and screen size). The tab in front is first.", [:]),
        tool("open", "Opens a page in every device of a tab, like typing it in the address field (a site, a local server such as localhost:3000, or words to search for), and waits for it to load.", [
            "url": property("string", "The address to open."),
            "tab": tab,
        ], required: ["url"]),
        tool("navigate", "Goes back, forward or reloads every device of a tab, and waits for the pages to load.", [
            "action": ["type": "string", "enum": ["back", "forward", "reload"]],
            "tab": tab,
        ], required: ["action"]),
        tool("add_device", "Adds a device to a tab, in its platform's default browser or the one named.", [
            "device": ["type": "string", "enum": Device.all.map(\.name)],
            "browser": property("string", "Safari, Chrome, Firefox, Edge, Opera, Brave or Samsung Internet, where the device's platform has it."),
            "tab": tab,
        ], required: ["device"]),
        tool("remove_device", "Removes a device from a tab.", [
            "device": property("string", "The device's name, as list_tabs shows it."),
            "tab": tab,
        ], required: ["device"]),
        tool("screenshot", "Takes a PNG screenshot of the page on each device, at the device's real pixel size: the part in view, or the whole page.", [
            "full_page": property("boolean", "The whole page rather than the part in view."),
            "device": device,
            "tab": tab,
        ]),
        tool("console", "Reads each device's console: what the page logged, its warnings and errors, each with where it came from.", [
            "level": ["type": "string", "enum": ["all", "warning", "error"], "description": "The least severe level to include; all when left out."],
            "device": device,
            "tab": tab,
        ]),
        tool("network", "Lists each device's requests since the page opened: method, status, type, size, time and address; failed ones say why.", [
            "device": device,
            "tab": tab,
        ]),
        tool("evaluate", "Runs JavaScript in the page on each device and returns what it gives, as JSON when it can be; a promise is waited for.", [
            "expression": property("string", "The JavaScript to run, as typed in a console."),
            "device": device,
            "tab": tab,
        ], required: ["expression"]),
        tool("audit", "Checks the page on each device for accessibility problems with axe-core, and lists each broken rule with the elements that break it and what to fix.", [
            "device": device,
            "tab": tab,
        ]),
        tool("performance", "Reads how the page loaded on each device: first byte, first and largest contentful paint, DOM content loaded, load, blocking time, layout shift, requests and bytes transferred.", [
            "device": device,
            "tab": tab,
        ]),
        tool("set_conditions", "Sets what every device's page is told about its surroundings, in a tab: colour scheme, reduced motion, network speed, and a place (its language, time zone and location; Chromium devices only). Only what's given changes.", [
            "appearance": ["type": "string", "enum": Conditions.Appearance.allCases.map(\.rawValue)],
            "reduced_motion": property("boolean", "Whether the page is told to reduce motion."),
            "network": ["type": "string", "enum": Conditions.Network.allCases.map(\.rawValue)],
            "place": ["type": "string", "enum": Conditions.Region.allCases.map(\.rawValue)],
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
        if tool == "list_tabs" {
            return text(listTabs())
        }
        let tabID = arguments["tab"] as? String
        guard let facets = tabID.map({ id in UUID(uuidString: id).flatMap { Tabs.shared.open[$0] } }) ?? Tabs.shared.front else {
            return failure(tabID == nil ? "No Facets window is open." : "No tab has that id; list_tabs gives the open ones.")
        }
        let deviceName = arguments["device"] as? String
        let panes = facets.panes.filter { deviceName == nil || tool == "add_device" || tool == "remove_device" || $0.device == deviceName }
        if panes.isEmpty, tool != "add_device" {
            return failure(deviceName.map { "The tab has no \($0)." } ?? "The tab has no devices.")
        }
        switch tool {
        case "open":
            guard let address = arguments["url"] as? String, !address.isEmpty else { return failure("Give the address to open.") }
            return text(await loaded(facets) { facets.open(address) })
        case "navigate":
            let action: () -> Void
            switch arguments["action"] as? String {
            case "back": action = facets.goBack
            case "forward": action = facets.goForward
            case "reload": action = facets.reload
            default: return failure("The action is back, forward or reload.")
            }
            return text(await loaded(facets, after: action))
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
            return text("Added \(deviceName) in \(browser).\n" + (await loaded(facets) { facets.panes.append(Pane(device: deviceName, browser: browser)) }))
        case "remove_device":
            guard let deviceName, let index = facets.panes.firstIndex(where: { $0.device == deviceName }) else { return failure("The tab has no device by that name.") }
            facets.panes.remove(at: index)
            return text("Removed \(deviceName).")
        case "screenshot":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            var content: [[String: Any]] = []
            for pane in panes {
                let png: Data? = await withCheckedContinuation { done in
                    facets.capture(pane, fullPage: arguments["full_page"] as? Bool ?? false) { done.resume(returning: $0) }
                }
                content.append(["type": "text", "text": "\(pane.device), \(pane.browser):" + (png == nil ? " the screenshot couldn’t be taken." : "")])
                if let png {
                    content.append(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"])
                }
            }
            return ["content": content]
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
            return text(panes.map { pane in
                let lines = (facets.networkLogs[pane.id]?.requests ?? []).map { request in
                    let time = request.end.map { "\(Int((($0 - request.start) * 1000).rounded())) ms" } ?? "pending"
                    let outcome = request.failure.map { "failed: \($0)" } ?? request.status.map(String.init) ?? "–"
                    let size = request.fromCache ? "cache" : request.size.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "–"
                    return "  \(request.method) \(outcome) \(request.kind.rawValue) \(size) \(time) \(request.url)"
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
            var lines: [String] = []
            for pane in panes {
                let value: String = await withCheckedContinuation { done in
                    facets.evaluateAsync(script, in: pane.id) { done.resume(returning: $0 as? String ?? "(no value)") }
                }
                lines.append("\(pane.device), \(pane.browser): \(value)")
            }
            return text(lines.joined(separator: "\n"))
        case "audit":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            var parts: [String] = []
            for pane in panes {
                let issues: [AuditIssue]? = await withCheckedContinuation { done in
                    facets.audit(pane.id) { done.resume(returning: $0) }
                }
                guard let issues else {
                    parts.append("\(pane.device), \(pane.browser): the audit couldn’t run.")
                    continue
                }
                let found = issues.sorted { $0.impact < $1.impact }.map { issue in
                    "  \(issue.impact.rawValue): \(issue.id): \(issue.help) (\(issue.helpURL))\n" + issue.elements.prefix(10).map { "    \($0.target): \($0.summary.split(whereSeparator: \.isWhitespace).joined(separator: " "))" }.joined(separator: "\n")
                }
                parts.append("\(pane.device), \(pane.browser): " + (found.isEmpty ? "no problems found." : "\(found.count) rules broken\n" + found.joined(separator: "\n")))
            }
            return text(parts.joined(separator: "\n\n"))
        case "performance":
            guard facets.url != nil else { return failure("No page is open; open one first.") }
            var parts: [String] = []
            for pane in panes {
                let json: String? = await withCheckedContinuation { done in
                    facets.evaluateAsync(PageTimings.script, in: pane.id) { done.resume(returning: $0 as? String) }
                }
                let values = PageTimings(json: json)?.values ?? [:]
                let lines = PageTimings.Metric.allCases.map { metric in
                    "  \(metric.rawValue): " + (values[metric].map { PageTimings.text($0, metric.unit) } ?? "not measured")
                }
                parts.append("\(pane.device), \(pane.browser):\n" + lines.joined(separator: "\n"))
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
            facets.conditions = conditions
            return text("Appearance: \(conditions.appearance.rawValue). Reduce Motion: \(conditions.reducedMotion ? "on" : "off"). Network: \(conditions.network.rawValue). Place: \(conditions.region.rawValue)." + (facets.notice.map { " \($0)." } ?? ""))
        default:
            return nil
        }
    }

    /// Does what loads pages, then waits for every device to finish, and says how each one did. Safari devices'
    /// inspectors connect first, as when the developer tools open, so their requests are recorded too.
    private static func loaded(_ facets: Facets, after action: () -> Void) async -> String {
        facets.webKitInspectors.values.forEach { $0.connect() }
        let pagesBefore = facets.pageCounts
        let start = ContinuousClock.now
        action()
        // First each device takes its new page, if one comes: a single-page app's move, or a page already open,
        // brings none.
        while facets.panes.contains(where: { facets.pageCounts[$0.id] == pagesBefore[$0.id] && facets.loadErrors[$0.id] == nil }),
              ContinuousClock.now - start < pageLimit {
            try? await Task.sleep(for: .milliseconds(50))
        }
        while !facets.loadProgress.isEmpty, ContinuousClock.now - start < loadLimit {
            try? await Task.sleep(for: .milliseconds(200))
        }
        let lines = facets.panes.map { pane in
            "\(pane.device), \(pane.browser): " + (facets.loadErrors[pane.id].map { "\($0.title). \($0.detail)" } ?? (facets.loadProgress[pane.id] == nil ? "loaded" : "still loading"))
        }
        return "\(facets.url?.absoluteString ?? "No page")\n" + lines.joined(separator: "\n")
    }

    private static func listTabs() -> String {
        let tabs = Tabs.shared.open.values.sorted { first, _ in first === Tabs.shared.front }
        guard !tabs.isEmpty else { return "No Facets window is open." }
        return tabs.map { facets in
            let devices = facets.panes.map { pane in
                let size = pane.screen
                let engine = Device.named(pane.device).map { Identity.of($0, pane.browser).engine == .chromium ? "Chromium" : "WebKit" } ?? ""
                return "  \(pane.device), \(pane.browser) (\(engine)), \(Int(size.width)) × \(Int(size.height))"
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
