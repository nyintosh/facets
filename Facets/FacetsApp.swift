import Sparkle
import SwiftUI

@main
struct FacetsApp: App {
    @NSApplicationDelegateAdaptor private var appDelegate: AppDelegate
    static let windowID = "main"

    @State private var tabs = Tabs.shared

    var body: some Scene {
        // Facets brings its tabs back itself (`Tabs`), the same ones whatever the system's window restoration.
        WindowGroup("Facets", id: Self.windowID) {
            FacetsWindow()
                .frame(minWidth: 720, minHeight: 480)
        }
        .defaultSize(width: 1440, height: 900)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(after: .newItem) {
                NewTabCommand()
            }
            if let front = tabs.front {
                FacetsCommands(facets: front)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { appDelegate.updater.checkForUpdates(nil) }
            }
        }

        WindowGroup("Developer Tools", id: ToolsDock.windowID, for: UUID.self) { $id in
            if let id {
                DetachedTools(id: id)
                    .frame(minWidth: 480, minHeight: 240)
            }
        }
        .defaultSize(width: 1000, height: 420)
        .restorationBehavior(.disabled)

        Window("History", id: HistoryView.windowID) {
            HistoryView()
                .frame(minWidth: 560, minHeight: 320)
        }
        .defaultSize(width: 820, height: 560)

        Window("Compare", id: CompareView.windowID) {
            Group {
                if let front = tabs.front {
                    CompareView()
                        .environment(front)
                } else {
                    ContentUnavailableView("No Devices", systemImage: "macwindow", description: Text("Open a Facets window to compare its devices."))
                }
            }
                .frame(minWidth: 640, minHeight: 420)
        }
        .defaultSize(width: 1100, height: 760)

        Window("Simulate Route", id: RouteView.windowID) {
            Group {
                if let front = tabs.front {
                    RouteView()
                        .environment(front)
                } else {
                    ContentUnavailableView("No Devices", systemImage: "macwindow", description: Text("Open a Facets window to move its devices along a route."))
                }
            }
                .frame(minWidth: 720, minHeight: 480)
        }
        .defaultSize(width: 1080, height: 720)

        Settings {
            SettingsView()
                .environment(tabs.front)
        }
    }
}

/// Chromium starts before the window opens its panes, and the app quits only after every Chromium browser closed.
/// Sparkle checks the release feed for updates, at its own pace and from Check for Updates….
final class AppDelegate: NSObject, NSApplicationDelegate {
    let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    func applicationWillFinishLaunching(_ notification: Notification) {
        Chromium.start()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MCPTools.apply()
        // Back and Forward from a mouse or trackpad, as in Safari, go to every device of the tab they happen in; the
        // panes never see them, so none goes twice.
        NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .swipe, .keyDown]) { event in
            guard let window = event.window, let facets = Tabs.shared.tab(in: window), let back = Self.goesBack(event) else { return event }
            if back {
                facets.goBack()
            } else {
                facets.goForward()
            }
            return nil
        }
    }

    /// Whether an event means Back (true) or Forward (false), or neither (nil): a mouse's fourth or fifth button, a
    /// swipe (from a trackpad, or a mouse's own software, as Logitech's sends for its back and forward buttons), or ⌘[
    /// and ⌘], which a page with focus would otherwise take before the menu does.
    private static func goesBack(_ event: NSEvent) -> Bool? {
        switch event.type {
        case .otherMouseDown:
            return [backButton: true, forwardButton: false][event.buttonNumber]
        case .swipe:
            // WebKit's convention: a swipe to the right goes back.
            return event.deltaX > 0 ? true : event.deltaX < 0 ? false : nil
        case .keyDown:
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return nil }
            return ["[": true, "]": false][event.charactersIgnoringModifiers ?? ""]
        default:
            return nil
        }
    }

    /// The mouse buttons browsers use for Back and Forward (the fourth and fifth).
    private static let backButton = 3
    private static let forwardButton = 4

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Tabs.shared.quit()
        Firefox.shared.quit()
        Chromium.closeAllBrowsers { sender.reply(toApplicationShouldTerminate: true) }
        // A browser that never closes must not keep the app from quitting: it has been seen to happen, for a reason
        // not yet found. Past this long the app leaves anyway, without Chromium's own shutdown. The clock runs off the
        // main thread, so a main thread that is stuck can't hold it up, and `_exit` skips the exit handlers, which a
        // half-closed Chromium could hang in.
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.closeTimeout) { _exit(0) }
        return .terminateLater
    }

    /// How long quitting waits for the Chromium browsers to close.
    private static let closeTimeout: TimeInterval = 4

    func applicationWillTerminate(_ notification: Notification) {
        Chromium.stop()
    }
}

/// File › New Tab (⌘T, Safari's): a new tab after the one in front, or a new window when none is open.
struct NewTabCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("New Tab") {
            Tabs.shared.joinNext()
            openWindow(id: FacetsApp.windowID)
        }
            .keyboardShortcut("t")
    }
}

/// Every toolbar action is also a menu bar command (HIG, Toolbars › macOS), with the usual browser shortcuts.
struct FacetsCommands: Commands {
    @Bindable var facets: Facets
    @AppStorage(ToolsDock.placementKey) private var toolsPlacement = ToolsDock.Placement.bottom

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open Location…") { facets.addressRequests += 1 }
                .keyboardShortcut("l")
            Button("Close Page") { facets.url = nil }
                .disabled(facets.url == nil)
            Menu("Add Device") {
                DeviceMenuItems { facets.addPane($0) }
            }
            Menu("Screenshot All Devices") {
                CaptureMenuItems(facets: facets, panes: facets.panes)
            }
            .disabled(facets.url == nil || facets.panes.isEmpty)
        }
        CommandGroup(before: .toolbar) {
            Button("Stop", action: facets.stopLoading)
                .keyboardShortcut(".")
                .disabled(facets.loadProgress.isEmpty)
            Button("Reload All Panes", action: facets.reload)
                .keyboardShortcut("r")
            Button("Reload All Panes From Origin", action: facets.reloadFromOrigin)
                .keyboardShortcut("r", modifiers: [.command, .option])
            Divider()
            // Preview's shortcuts for the same two sizes.
            Button("Actual Size") { facets.zoomToFit = false }
                .keyboardShortcut("0")
                .disabled(!facets.zoomToFit)
            Toggle("Zoom to Fit", isOn: $facets.zoomToFit)
                .keyboardShortcut("9")
            Toggle("Sync Scrolling", isOn: $facets.syncScrolling)
            Toggle("Sync Clicks and Typing", isOn: $facets.syncInteractions)
            // Safari's shortcuts for its Web Inspector and its console.
            Button(facets.showsTools ? "Hide Developer Tools" : "Show Developer Tools") {
                withAnimation(Motion.layout) { facets.showsTools.toggle() }
            }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Picker("Dock Side", selection: $toolsPlacement.animation(Motion.layout)) {
                ForEach(ToolsDock.Placement.allCases) { Text($0.title).tag($0) }
            }
            Button("Show Console") {
                withAnimation(Motion.layout) { facets.showTools(.console, for: facets.toolsDevice) }
            }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Button("Arrange Panes") { facets.arrangeRequests += 1 }
                .disabled(facets.panes.count < 2)
            Menu("Conditions") {
                ConditionsMenuItems(facets: facets)
            }
            CompareCommand()
            Divider()
        }
        CommandMenu("History") {
            Button("Back", action: facets.goBack)
                .keyboardShortcut("[")
                .disabled(!facets.canGoBack)
            Button("Forward", action: facets.goForward)
                .keyboardShortcut("]")
                .disabled(!facets.canGoForward)
            Divider()
            HistoryMenuItems(facets: facets)
        }
    }
}
