import SwiftUI

/// The sites' own icons, for wherever a site is listed. Each is found in a page the panes loaded, fetched once a
/// launch, and kept in a file so it shows at once the next time.
@Observable
final class Favicons {
    /// Each site's icon, by the site's host.
    private(set) var icons: [String: NSImage] = [:]

    @ObservationIgnored private let folder: URL
    /// The hosts asked for since launch, so each is fetched once.
    @ObservationIgnored private var asked: Set<String> = []

    /// An icon larger than this is not kept.
    private static let sizeLimit = 1_000_000
    /// The side of an icon as lists show it, in points.
    static let side: CGFloat = 16

    init(folder: URL) {
        self.folder = folder
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            if let image = Self.image(try? Data(contentsOf: file)) {
                icons[file.lastPathComponent] = image
            }
        }
    }

    func icon(for url: URL?) -> NSImage? {
        url?.host().flatMap { icons[$0] }
    }

    /// Fetches a site's icon from the address its page gave, unless this launch already has.
    func fetch(_ icon: URL, for page: URL) {
        guard let host = page.host(), icon.scheme?.hasPrefix("http") == true, asked.insert(host).inserted else { return }
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: icon), data.count <= Self.sizeLimit, let image = Self.image(data) else { return }
            icons[host] = image
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appending(path: host), options: .atomic)
        }
    }

    /// Forgets every icon, with the history they illustrate.
    func removeAll() {
        icons = [:]
        asked = []
        try? FileManager.default.removeItem(at: folder)
    }

    /// The icon at the size lists show it, which menus need set on the image itself.
    private static func image(_ data: Data?) -> NSImage? {
        guard let data, let image = NSImage(data: data), image.isValid else { return nil }
        image.size = NSSize(width: side, height: side)
        return image
    }

    /// JavaScript that gives the address of a page's icon: the one it names, or the usual place for one.
    static let script = "(document.querySelector('link[rel~=\"icon\"]') || {}).href || location.origin + '/favicon.ico'"
}

/// A site's icon, or a globe until it's known.
struct SiteIcon: View {
    let favicons: Favicons
    let url: URL?

    var body: some View {
        if let icon = favicons.icon(for: url) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: Favicons.side, height: Favicons.side)
                .clipShape(.rect(cornerRadius: 3))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "globe")
                .foregroundStyle(.secondary)
                .frame(width: Favicons.side, height: Favicons.side)
                .accessibilityHidden(true)
        }
    }
}
