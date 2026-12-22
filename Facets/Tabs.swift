import AppKit
import SwiftUI

/// Every tab's saved state and how the tabs were grouped into windows, as JSON under the `tabs` UserDefaults key.
/// Facets 1.0 saved its one window under `facets`; that becomes the first tab the first time this is read.
struct Session: Codable {
    var windows: [[UUID]] = []
    var tabs: [UUID: Facets.Saved] = [:]

    private static let key = "tabs"
    private static let oneWindowKey = "facets"

    static func load() -> Session {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: key), let session = try? JSONDecoder().decode(Session.self, from: data) {
            return session
        }
        guard let data = defaults.data(forKey: oneWindowKey), let saved = try? JSONDecoder().decode(Facets.Saved.self, from: data) else {
            return Session()
        }
        let id = UUID()
        let session = Session(windows: [[id]], tabs: [id: saved])
        session.store()
        defaults.removeObject(forKey: oneWindowKey)
        return session
    }

    func store() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

/// The open tabs: the one in front, which the menu bar and the History, Compare and Settings windows act on, and the
/// windows they're grouped in, saved whenever that changes so the same tabs come back at the next launch.
@Observable
final class Tabs {
    static let shared = Tabs()

    /// The tab in front; nil while no Facets window is open.
    private(set) var front: Facets?
    /// Every open tab, by its id, for the windows that belong to one (its detached developer tools).
    private(set) var open: [UUID: Facets] = [:]
    @ObservationIgnored private var windows: [UUID: NSWindow] = [:]
    @ObservationIgnored private var observers: [UUID: [NSObjectProtocol]] = [:]
    /// The last session's tabs still to open, in order; the first window takes the first.
    @ObservationIgnored private var waiting: [UUID]
    @ObservationIgnored private var launched = false
    /// For each tab still to open that goes in an open window, the tab it goes after.
    @ObservationIgnored private var joins: [UUID: UUID] = [:]
    /// The tab the next new tab goes after (New Tab); nil for a window of its own.
    @ObservationIgnored private var nextJoins: UUID?
    /// A page for the next tab that opens, from the history when no window was open.
    @ObservationIgnored private var nextURL: URL?
    @ObservationIgnored private(set) var quitting = false
    /// SwiftUI's way to open a window, kept from the first one, so an agent (MCP) can open tabs.
    @ObservationIgnored var openWindow: OpenWindowAction?

    private init() {
        let groups = Session.load().windows.filter { !$0.isEmpty }
        for group in groups {
            for (before, id) in zip(group, group.dropFirst()) {
                joins[id] = before
            }
        }
        waiting = groups.flatMap { $0 }
    }

    /// The tab a window opens with: the last session's, in order, at launch; then a new one.
    func makeTab() -> Facets {
        let id: UUID
        if waiting.isEmpty {
            id = UUID()
            joins[id] = nextJoins
            nextJoins = nil
        } else {
            id = waiting.removeFirst()
        }
        let facets = Facets(id: id)
        open[id] = facets
        return facets
    }

    /// How many more windows the first one opens at launch, for the rest of the last session's tabs; then none.
    func launchCount() -> Int {
        defer { launched = true }
        return launched ? 0 : waiting.count
    }

    /// The next window opens as a tab after the one in front (File › New Tab).
    func joinNext() {
        nextJoins = front?.id
    }

    /// A tab's window is shown: it joins the tab it goes after, and the tabs' grouping is saved.
    func register(_ facets: Facets, in window: NSWindow) {
        guard windows[facets.id] !== window else { return }
        windows[facets.id] = window
        // Facets reopens its tabs itself. Window state AppKit kept, after a crash say, would make SwiftUI skip the
        // first window at launch while restoring none.
        window.isRestorable = false
        if let before = joins.removeValue(forKey: facets.id), let beforeWindow = windows[before], beforeWindow !== window {
            beforeWindow.addTabbedWindow(window, ordered: .above)
            window.makeKeyAndOrderFront(nil)
        }
        if let url = nextURL {
            nextURL = nil
            facets.url = url
        }
        if window.isKeyWindow || front == nil {
            front = facets
        }
        let center = NotificationCenter.default
        observers[facets.id] = [
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self, weak facets] _ in
                MainActor.assumeIsolated {
                    self?.front = facets
                    self?.saveWindows()
                }
            },
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, id = facets.id] _ in
                MainActor.assumeIsolated { self?.closed(id) }
            },
        ]
        saveWindows()
    }

    /// The tab a window shows.
    func tab(in window: NSWindow) -> Facets? {
        windows.first { $0.value === window }.flatMap { open[$0.key] }
    }

    /// Opens a tab after the one in front, for an agent (MCP), and gives it once its window is up.
    func newTab() async -> Facets? {
        guard let openWindow else { return nil }
        let before = Set(open.keys)
        joinNext()
        openWindow(id: FacetsApp.windowID)
        for _ in 0..<Self.newTabChecks {
            if let tab = open.first(where: { !before.contains($0.key) })?.value {
                return tab
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    /// How many times, 100 ms apart, `newTab` looks for the new tab.
    private static let newTabChecks = 50

    /// Closes a tab, as its close button does.
    func close(_ facets: Facets) {
        windows[facets.id]?.close()
    }

    /// Brings a tab's window to the front.
    func show(_ facets: Facets) {
        windows[facets.id]?.makeKeyAndOrderFront(nil)
    }

    /// The window a tab is in.
    func window(of facets: Facets) -> NSWindow? {
        windows[facets.id]
    }

    /// Opens a page from the history in the tab in front, or in a new window (`newWindow`) when none is open.
    func open(_ url: URL, newWindow: () -> Void) {
        if let front {
            front.url = url
            show(front)
        } else {
            nextURL = url
            newWindow()
        }
    }

    /// Facets is quitting: the tabs as they are now come back at the next launch, whatever closes on the way out.
    func quit() {
        saveWindows()
        quitting = true
    }

    private func closed(_ id: UUID) {
        windows[id] = nil
        open[id] = nil
        observers.removeValue(forKey: id)?.forEach(NotificationCenter.default.removeObserver)
        if front?.id == id {
            front = nil
        }
        if !quitting {
            saveWindows()
        }
    }

    /// Saves the open tabs, grouped by window from the front one back, each group in its tab order; a closed tab's
    /// saved state goes with it. Not while the last session's tabs are still opening, so they aren't lost.
    private func saveWindows() {
        guard waiting.isEmpty else { return }
        let ids = Dictionary(windows.map { (ObjectIdentifier($0.value), $0.key) }) { first, _ in first }
        var seen: Set<ObjectIdentifier> = []
        var groups: [[UUID]] = []
        // The front window first; a window that isn't on screen (minimized, say) after the others.
        for window in NSApp.orderedWindows + Array(windows.values) where ids[ObjectIdentifier(window)] != nil && !seen.contains(ObjectIdentifier(window)) {
            let group = window.tabbedWindows ?? [window]
            group.forEach { seen.insert(ObjectIdentifier($0)) }
            groups.append(group.compactMap { ids[ObjectIdentifier($0)] })
        }
        var session = Session.load()
        session.windows = groups
        let saved = Set(groups.joined())
        session.tabs = session.tabs.filter { saved.contains($0.key) }
        session.store()
    }
}

/// A Facets window, or one tab of one: its own site, devices and tools.
struct FacetsWindow: View {
    @State private var facets: Facets?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let facets {
            ContentView()
                .environment(facets)
                .background(WindowReader { Tabs.shared.register(facets, in: $0) })
        } else {
            Color.clear
                .onAppear {
                    Tabs.shared.openWindow = openWindow
                    facets = Tabs.shared.makeTab()
                    for _ in 0..<Tabs.shared.launchCount() {
                        openWindow(id: FacetsApp.windowID)
                    }
                }
        }
    }
}

/// Tells `found` the window it's in, once it's in one.
private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView { ReaderView(found: found) }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        let found: (NSWindow) -> Void

        init(found: @escaping (NSWindow) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                found(window)
            }
        }
    }
}

/// A tab's developer tools in a window of their own (Detach into Separate Window). Closing the window hides the tools;
/// the window closes with its tab.
struct DetachedTools: View {
    let id: UUID
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(ToolsDock.placementKey) private var placement = ToolsDock.Placement.bottom

    var body: some View {
        if let facets = Tabs.shared.open[id] {
            ToolsDock()
                .environment(facets)
                .navigationTitle(facets.siteName.map { "Developer Tools — \($0)" } ?? "Developer Tools")
                // As for tabs: no AppKit window state, which would keep SwiftUI from opening a window at launch.
                .background(WindowReader { $0.isRestorable = false })
                .onDisappear {
                    // Closed by the person, not by Facets hiding them, moving them back or quitting.
                    if !Tabs.shared.quitting, Tabs.shared.open[id] != nil, facets.showsTools, placement == .detached {
                        facets.showsTools = false
                    }
                }
        } else {
            Color.clear
                .onAppear { dismissWindow() }
        }
    }
}
