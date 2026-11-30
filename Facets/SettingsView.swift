import SwiftUI

/// What the window shows when Facets opens. The panes always come back; this is only the page in them.
enum StartPage: String, CaseIterable, Identifiable {
    case empty, lastPage

    static let key = "startPage"
    static var current: StartPage { UserDefaults.standard.string(forKey: key).flatMap(StartPage.init) ?? .empty }

    var id: Self { self }

    var name: String {
        switch self {
        case .empty: "Empty Page"
        case .lastPage: "Last Page"
        }
    }
}

/// Where text that isn't a website name is searched for, the default first.
enum SearchEngine: String, CaseIterable, Identifiable {
    case google, yahoo, bing, duckDuckGo, ecosia

    static let key = "searchEngine"
    static var current: SearchEngine { UserDefaults.standard.string(forKey: key).flatMap(SearchEngine.init) ?? .google }

    var id: Self { self }

    var name: String {
        switch self {
        case .google: "Google"
        case .yahoo: "Yahoo"
        case .bing: "Bing"
        case .duckDuckGo: "DuckDuckGo"
        case .ecosia: "Ecosia"
        }
    }

    /// The search address, which the query is added to.
    var searchURL: String {
        switch self {
        case .google: "https://www.google.com/search?q="
        case .yahoo: "https://search.yahoo.com/search?p="
        case .bing: "https://www.bing.com/search?q="
        case .duckDuckGo: "https://duckduckgo.com/?q="
        case .ecosia: "https://www.ecosia.org/search?q="
        }
    }
}

/// Which devices a window starts with when it has none, and which browser each kind of device opens in.
enum DeviceDefaults {
    static let devicesKey = "defaultDevices"
    static let browsersKey = "defaultBrowsers"
    static let builtInDevices = ["iPhone 18 Pro", "iPhone Duo", "iPad Air 11\" (M4)", "MacBook Pro 14\""]

    /// Devices no longer offered are left out.
    static var devices: [String] {
        let chosen = UserDefaults.standard.stringArray(forKey: devicesKey) ?? builtInDevices
        return chosen.filter { Device.named($0) != nil }
    }
}

extension Device.Platform {
    /// The kind of device, as the device list groups it.
    var name: String {
        switch self {
        case .iOS: "iPhone"
        case .iPadOS: "iPad"
        case .android: "Android"
        case .macOS: "Mac"
        case .windows: "Windows"
        }
    }

    /// The browser chosen in Settings, or the platform's own default.
    var defaultBrowser: String {
        let chosen = (UserDefaults.standard.dictionary(forKey: DeviceDefaults.browsersKey) as? [String: String])?[rawValue]
        return chosen.flatMap { browsers.contains($0) ? $0 : nil } ?? browsers[0]
    }

    static let allCases: [Device.Platform] = [.iOS, .iPadOS, .android, .macOS, .windows]
}

/// Facets › Settings (⌘,).
struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings()
            }
            Tab("Devices", systemImage: "laptopcomputer.and.iphone") {
                DeviceSettings()
            }
            Tab("Privacy", systemImage: "hand.raised") {
                PrivacySettings()
            }
            Tab("Advanced", systemImage: "gearshape.2") {
                AdvancedSettings()
            }
        }
    }
}

private struct GeneralSettings: View {
    /// The tab in front, whose Zoom to Fit this switches; nil while no window is open.
    @Environment(Facets.self) private var facets: Facets?
    @AppStorage(StartPage.key) private var startPage = StartPage.empty
    @AppStorage(SearchEngine.key) private var searchEngine = SearchEngine.google
    @AppStorage(AddressField.showsFullAddressKey) private var showsFullAddress = false
    @AppStorage(Capture.folderKey) private var screenshotFolder = URL.downloadsDirectory.path

    var body: some View {
        Form {
            Section {
                Picker("Facets opens with", selection: $startPage) {
                    ForEach(StartPage.allCases) { Text($0.name).tag($0) }
                }
                Picker("Search engine", selection: $searchEngine) {
                    ForEach(SearchEngine.allCases) { Text($0.name).tag($0) }
                }
                Toggle("Show full website address", isOn: $showsFullAddress)
            } footer: {
                Text("Your devices and their order always come back. Text that isn't a website name is searched for.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Save screenshots to") {
                    HStack {
                        Text(URL(fileURLWithPath: screenshotFolder).lastPathComponent)
                            .foregroundStyle(.secondary)
                            .help(screenshotFolder)
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.canCreateDirectories = true
                            panel.directoryURL = URL(fileURLWithPath: screenshotFolder)
                            if panel.runModal() == .OK, let folder = panel.url {
                                screenshotFolder = folder.path
                            }
                        }
                    }
                }
            } footer: {
                Text("A screenshot is the page only, at the device’s real pixel size. Copy puts it on the clipboard; Save puts it here, named by site, device and time.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Zoom to Fit", isOn: Binding { facets?.zoomToFit ?? true } set: { facets?.zoomToFit = $0 })
                    .disabled(facets == nil)
            } footer: {
                Text("Every page at one shared size, so all of them fit in the window at once. Turned off, pages are at actual size and the window scrolls.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct DeviceSettings: View {
    /// The tab in front, whose devices can become the defaults; nil while no window is open.
    @Environment(Facets.self) private var facets: Facets?
    @State private var devices = DeviceDefaults.devices
    @State private var browsers: [String: String] = [:]

    var body: some View {
        Form {
            Section {
                ForEach(Array(devices.enumerated()), id: \.offset) { index, name in
                    LabeledContent(name) {
                        Button("Remove \(name)", systemImage: "minus.circle") { save(devices: devices.enumerated().filter { $0.offset != index }.map(\.element)) }
                            .labelStyle(.iconTarget(20))
                            .buttonStyle(.borderless)
                            .help("Remove")
                    }
                }
                HStack {
                    Menu("Add Device") {
                        DeviceMenuItems { save(devices: devices + [$0]) }
                    }
                    .fixedSize()
                    Spacer()
                    Button("Use Current Devices") { save(devices: facets?.panes.map(\.device) ?? []) }
                        .disabled(facets?.panes.isEmpty ?? true)
                }
            } header: {
                Text("Default Devices")
            } footer: {
                Text("A window with no devices offers to add these, in this order.")
                    .foregroundStyle(.secondary)
            }
            Section {
                ForEach(Device.Platform.allCases, id: \.self) { platform in
                    Picker(platform.name, selection: browserBinding(platform)) {
                        ForEach(platform.browsers, id: \.self) { Text($0).tag($0) }
                    }
                }
            } header: {
                Text("Default Browsers")
            } footer: {
                Text("New devices open in these browsers, and so does a device switched to one that doesn't offer the browser it had.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            browsers = Dictionary(uniqueKeysWithValues: Device.Platform.allCases.map { ($0.rawValue, $0.defaultBrowser) })
        }
    }

    private func save(devices: [String]) {
        self.devices = devices
        UserDefaults.standard.set(devices, forKey: DeviceDefaults.devicesKey)
    }

    private func browserBinding(_ platform: Device.Platform) -> Binding<String> {
        Binding {
            browsers[platform.rawValue] ?? platform.defaultBrowser
        } set: { browser in
            browsers[platform.rawValue] = browser
            UserDefaults.standard.set(browsers, forKey: DeviceDefaults.browsersKey)
        }
    }
}

private struct PrivacySettings: View {
    @State private var confirming = false
    @State private var status: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Cookies and caches") {
                    Button("Remove Cookies and Caches…") { confirming = true }
                }
                .confirmationDialog("Remove all cookies and caches?", isPresented: $confirming) {
                    Button("Remove", role: .destructive) {
                        status = "Removing…"
                        Facets.removeCookiesAndCaches { status = "Cookies and caches removed." }
                    }
                } message: {
                    Text("Every site in every pane forgets you, and you'll need to sign in again. You can't undo this.")
                }
            } footer: {
                Text(status ?? "For the Safari (WebKit) and Chromium panes alike.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AdvancedSettings: View {
    @AppStorage(MCPListener.enabledKey) private var enabled = false
    @AppStorage(MCPListener.portKey) private var port = MCPListener.defaultPort
    @State private var state = MCPTools.listener.state

    private var address: String {
        "http://127.0.0.1:\(port)\(MCP.path)"
    }

    var body: some View {
        Form {
            Section {
                Toggle("Let agents control Facets", isOn: $enabled)
                TextField("Port", value: $port, format: .number.grouping(.never))
                LabeledContent {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(address, forType: .string)
                    }
                } label: {
                    Text(verbatim: address)
                        .textSelection(.enabled)
                }
            } header: {
                Text("Model Context Protocol")
            } footer: {
                Text((state.map { $0 + ". " } ?? "") + "An agent that speaks MCP over HTTP can open pages, read every device’s console and network, run JavaScript, audit, and take screenshots. Only apps on this Mac can reach it, and any of them can while it’s on.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { MCPTools.listener.stateChanged = { state = MCPTools.listener.state } }
        .onChange(of: enabled) { MCPTools.apply() }
        .onChange(of: port) { MCPTools.apply() }
    }
}
