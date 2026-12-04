import SwiftUI
import WebKit

/// Screenshots of the panes' pages: the page only, at the device's real pixel size, the part in view or all of it.
enum Capture {
    static let folderKey = "screenshotFolder"

    /// Where Save puts screenshots: the folder chosen in Settings, or Downloads until one is.
    static var folder: URL {
        UserDefaults.standard.string(forKey: folderKey).map { URL(fileURLWithPath: $0) } ?? URL.downloadsDirectory
    }

    /// A screenshot's file name: the site, the device and the time, with nothing a file name can't hold.
    static func fileName(site: String, device: String, date: Date, fullPage: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "\(site) \(device)\(fullPage ? " full page" : "") \(formatter.string(from: date))"
        return name.map { "/:\\\"".contains($0) ? "-" : String($0) }.joined() + ".png"
    }
}

/// The four screenshot commands for some panes: copy or save, the part in view or the full page.
struct CaptureMenuItems: View {
    let facets: Facets
    let panes: [Pane]

    var body: some View {
        Button("Copy Screenshot", systemImage: "doc.on.doc") { facets.screenshot(panes, fullPage: false, save: false) }
        Button("Copy Full Page", systemImage: "doc.on.doc") { facets.screenshot(panes, fullPage: true, save: false) }
        Divider()
        Button("Save Screenshot", systemImage: "square.and.arrow.down") { facets.screenshot(panes, fullPage: false, save: true) }
        Button("Save Full Page", systemImage: "square.and.arrow.down") { facets.screenshot(panes, fullPage: true, save: true) }
    }
}

extension Facets {
    /// Takes the panes' screenshots and copies them, or saves them in the screenshot folder; then says what it did.
    func screenshot(_ panes: [Pane], fullPage: Bool, save: Bool) {
        guard url != nil, !panes.isEmpty else { return }
        var shots: [Pane.ID: Data] = [:]
        var waiting = panes.count
        for pane in panes {
            capture(pane, fullPage: fullPage) { [weak self] data in
                shots[pane.id] = data
                waiting -= 1
                if waiting == 0 {
                    self?.finish(panes.compactMap { pane in shots[pane.id].map { (pane, $0) } }, fullPage: fullPage, save: save)
                }
            }
        }
    }

    /// Keeps every device's page as it is now, for the Compare window's Before.
    func takeBefore() {
        guard url != nil else { return }
        var shots: [Pane.ID: Data] = [:]
        var waiting = panes.count
        for pane in panes {
            capture(pane, fullPage: false) { [weak self] data in
                shots[pane.id] = data
                waiting -= 1
                if waiting == 0 {
                    self?.befores = shots
                    self?.beforeTaken = Date()
                    self?.notice = "Kept every device’s page as Before"
                }
            }
        }
    }

    private func finish(_ shots: [(pane: Pane, data: Data)], fullPage: Bool, save: Bool) {
        guard !shots.isEmpty else {
            notice = "Couldn’t take the screenshot."
            return
        }
        let count = shots.count == 1 ? "screenshot" : "\(shots.count) screenshots"
        if save {
            let folder = Capture.folder
            let date = Date()
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for shot in shots {
                    try shot.data.write(to: folder.appending(path: Capture.fileName(site: siteName ?? "page", device: shot.pane.device, date: date, fullPage: fullPage)))
                }
                notice = "Saved \(count) to \(folder.lastPathComponent)"
            } catch {
                notice = "Couldn’t save to \(folder.lastPathComponent): \(error.localizedDescription)"
            }
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(shots.compactMap { NSImage(data: $0.data) })
            notice = "Copied \(count)"
        }
    }

    /// Takes a screenshot of a pane's page as PNG data; nil if the engine couldn't.
    func capture(_ pane: Pane, fullPage: Bool, reply: @escaping (Data?) -> Void) {
        guard let device = Device.named(pane.device) else {
            reply(nil)
            return
        }
        if fullPage {
            // The whole page's size, in the page's own points.
            evaluate("JSON.stringify([document.documentElement.scrollWidth, document.documentElement.scrollHeight])", in: pane.id) { [weak self] value in
                let size = (value as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [Double] } ?? []
                guard size.count == 2 else {
                    reply(nil)
                    return
                }
                self?.capture(pane, device, CGRect(x: 0, y: 0, width: size[0], height: size[1]), reply)
            }
        } else {
            capture(pane, device, nil, reply)
        }
    }

    /// `page` is the whole page's rectangle for a full-page screenshot, nil for the part in view.
    private func capture(_ pane: Pane, _ device: Device, _ page: CGRect?, _ reply: @escaping (Data?) -> Void) {
        if let firefox = firefoxPages[pane.id] {
            // Firefox draws the whole page itself, at the pixel ratio its window was given.
            firefox.capture(fullPage: page != nil, reply: reply)
        } else if chromiumViews[pane.id] != nil {
            var params: [String: Any] = ["format": "png"]
            if let page {
                params["captureBeyondViewport"] = true
                params["clip"] = ["x": 0, "y": 0, "width": page.width, "height": page.height, "scale": 1]
            }
            inspector(pane.id, send: "Page.captureScreenshot", params: params) { result in
                reply((result?["data"] as? String).flatMap { Data(base64Encoded: $0) })
            }
        } else if let webView = webViews[pane.id] {
            if let page {
                // WebKit's snapshot takes only what's in view; as a PDF it draws the whole page, which then becomes
                // an image at the device's pixels.
                let configuration = WKPDFConfiguration()
                configuration.rect = page
                webView.createPDF(configuration: configuration) { result in
                    MainActor.assumeIsolated {
                        reply((try? result.get()).flatMap { Self.image(ofPDF: $0, scale: device.scale) })
                    }
                }
            } else {
                // The snapshot's width is in points of the Mac's screen; this many give the device's pixels.
                let configuration = WKSnapshotConfiguration()
                let scale = webView.window?.backingScaleFactor ?? 2
                configuration.snapshotWidth = NSNumber(value: pane.screen.width * device.scale / scale)
                webView.takeSnapshot(with: configuration) { image, _ in
                    MainActor.assumeIsolated {
                        reply(image?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:]))
                    }
                }
            }
        } else {
            reply(nil)
        }
    }

    /// A one-page PDF as PNG data, each of its points drawn as `scale` pixels.
    private static func image(ofPDF data: Data, scale: CGFloat) -> Data? {
        guard let pdf = NSPDFImageRep(data: data), pdf.bounds.width > 0, pdf.bounds.height > 0 else { return nil }
        let size = pdf.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        pdf.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }
}
