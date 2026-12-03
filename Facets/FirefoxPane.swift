import SwiftUI

/// A Firefox pane. Firefox can't draw inside Facets, so the device is a window of the Firefox that Facets drives
/// (`FirefoxPage`), and the pane says where it is.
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
                ContentUnavailableView {
                    Label("Opening Firefox", systemImage: "macwindow")
                } description: {
                    Text("\(pane.device) opens in a Firefox window of its own.")
                } actions: {
                    ProgressView()
                        .controlSize(.small)
                }
            case .open:
                ContentUnavailableView {
                    Label("In a Firefox Window", systemImage: "macwindow")
                } description: {
                    Text("Firefox can’t draw inside Facets, so \(pane.device) is a window of its own, kept in step with the other devices.")
                } actions: {
                    Button("Show Window") { page?.show() }
                }
            case .closed:
                ContentUnavailableView {
                    Label("Firefox Window Closed", systemImage: "macwindow")
                } description: {
                    Text("\(pane.device) has no window now.")
                } actions: {
                    Button("Open Again") { page?.reopen() }
                }
            case .unavailable:
                ContentUnavailableView {
                    Label(Firefox.app == nil ? "Firefox Isn’t Installed" : "Firefox Couldn’t Start", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(Firefox.app == nil ? "Install Firefox to use \(pane.device) in Firefox." : "Firefox didn’t answer Facets.")
                } actions: {
                    if Firefox.app == nil {
                        Link("Get Firefox", destination: Self.download)
                    }
                    Button("Try Again") { page?.reopen() }
                }
            }
        }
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
            page = nil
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
}
