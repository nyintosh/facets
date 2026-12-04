import SwiftUI

/// The Compare window: two devices' pages, or one device's page now and as it was before a change, one over the
/// other with a divider to drag, side by side, or as their difference.
struct CompareView: View {
    static let windowID = "compare"

    @Environment(Facets.self) private var facets
    @State private var first: Pane.ID?
    @State private var second = Second.before
    @State private var mode = Mode.swipe
    @State private var firstImage: NSImage?
    @State private var secondImage: NSImage?
    @State private var difference: NSImage?
    @State private var share: Double?
    /// Where the divider is, from 0 at the left to 1 at the right.
    @State private var divider = 0.5
    /// Counts fresh screenshots asked for.
    @State private var readings = 0

    /// What the first device is compared with.
    enum Second: Hashable {
        /// The first device itself, as it was when Take Before was last pressed.
        case before
        case device(Pane.ID)
    }

    enum Mode: String, CaseIterable, Identifiable {
        case swipe = "Swipe"
        case sideBySide = "Side by Side"
        case difference = "Difference"

        var id: Self { self }
    }

    /// The pictures are compared no wider than this many pixels, which keeps the comparison quick.
    static let comparedWidth = 1_200

    var body: some View {
        let pane = facets.panes.first { $0.id == first } ?? facets.panes.first
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Device", selection: Binding { pane?.id } set: { first = $0 }) {
                    ForEach(facets.panes) { Text($0.device).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .fixedSize()
                Text("with")
                    .foregroundStyle(.secondary)
                Picker("Compared With", selection: $second) {
                    Text(facets.beforeTaken.map { "Before (\($0.formatted(date: .omitted, time: .shortened)))" } ?? "Before").tag(Second.before)
                    Divider()
                    ForEach(facets.panes.filter { $0.id != pane?.id }) { Text($0.device).tag(Second.device($0.id)) }
                }
                .labelsHidden()
                .fixedSize()
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if mode == .difference, let share {
                    Text(share == 0 ? "No difference" : "\(share.formatted(.percent.precision(.fractionLength(share < 0.01 ? 2 : 1)))) differs")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Button("Take Before") { facets.takeBefore() }
                    .help("Keep every device’s page as it is now, to compare with after a change")
                Button("Refresh", systemImage: "arrow.clockwise") { readings += 1 }
                    .labelStyle(.iconOnly)
                    .help("Take the Screenshots Again")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            GeometryReader { geometry in
                ScrollView {
                    pictures(width: geometry.size.width)
                        .frame(maxWidth: .infinity)
                }
            }
            .overlay {
                if facets.url == nil {
                    ContentUnavailableView("No Page", systemImage: "square.split.2x1", description: Text("Open a page to compare it across devices."))
                } else if second == .before, facets.beforeTaken == nil {
                    ContentUnavailableView("Nothing to Compare With Yet", systemImage: "square.split.2x1", description: Text("Press Take Before, change the site, then come back here."))
                        .background(.background)
                }
            }
        }
        .task(id: "\(pane?.id.uuidString ?? "") \(second) \(readings) \(facets.beforeTaken?.timeIntervalSince1970 ?? 0) \(facets.url?.absoluteString ?? "")") {
            await load(pane)
        }
        .onChange(of: mode) { compare() }
    }

    @ViewBuilder private func pictures(width: CGFloat) -> some View {
        if let firstImage, let secondImage {
            switch mode {
            case .swipe:
                // Both at one width from the top: the first shows left of the divider, the second right of it.
                let shown = min(width, firstImage.size.width)
                ZStack(alignment: .topLeading) {
                    Image(nsImage: secondImage).resizable().aspectRatio(contentMode: .fit).frame(width: shown)
                    Image(nsImage: firstImage).resizable().aspectRatio(contentMode: .fit).frame(width: shown)
                        .mask(alignment: .leading) { Rectangle().frame(width: shown * divider) }
                    Rectangle()
                        .fill(.tint)
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                        .offset(x: shown * divider - 1)
                }
                .frame(width: shown, alignment: .topLeading)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { divider = min(max($0.location.x / shown, 0), 1) })
                .pointerStyle(.columnResize)
            case .sideBySide:
                HStack(alignment: .top, spacing: 12) {
                    Image(nsImage: firstImage).resizable().aspectRatio(contentMode: .fit)
                    Image(nsImage: secondImage).resizable().aspectRatio(contentMode: .fit)
                }
                .frame(maxWidth: min(width - 24, firstImage.size.width + secondImage.size.width + 12))
                .padding(12)
            case .difference:
                if let difference {
                    Image(nsImage: difference).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: min(width, difference.size.width))
                } else {
                    ProgressView().padding(40)
                }
            }
        }
    }

    private func load(_ pane: Pane?) async {
        firstImage = nil
        secondImage = nil
        difference = nil
        share = nil
        guard let pane, facets.url != nil else { return }
        facets.capture(pane, fullPage: false) { data in
            firstImage = data.flatMap(NSImage.init(data:))
            compare()
        }
        switch second {
        case .before:
            secondImage = facets.befores[pane.id].flatMap(NSImage.init(data:))
            compare()
        case .device(let id):
            guard let other = facets.panes.first(where: { $0.id == id }) else { return }
            facets.capture(other, fullPage: false) { data in
                secondImage = data.flatMap(NSImage.init(data:))
                compare()
            }
        }
    }

    /// Works out the difference once both pictures are in and the difference is what's shown.
    private func compare() {
        guard mode == .difference, difference == nil, let firstImage, let secondImage,
              let first = firstImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let second = secondImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        // The second picture is drawn at the first's width from the top, so two devices line up by their top edge.
        let width = min(first.width, Self.comparedWidth)
        let height = first.height * width / first.width
        let secondHeight = second.height * width / second.width
        Task.detached {
            guard let one = Self.pixels(of: first, width: width, height: height, drawnHeight: height),
                  let two = Self.pixels(of: second, width: width, height: height, drawnHeight: secondHeight) else { return }
            let result = ImageDifference(one, two)
            let image = Self.image(from: result.pixels, width: width, height: height)
            await MainActor.run {
                difference = image
                share = result.share
            }
        }
    }

    /// A picture's pixels as RGBA, drawn `width` wide and `drawnHeight` high from the top of a `height`-high canvas.
    nonisolated static func pixels(of image: CGImage, width: Int, height: Int, drawnHeight: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: height - drawnHeight, width: width, height: drawnHeight))
            return true
        }
        return drawn ? pixels : nil
    }

    nonisolated static func image(from pixels: [UInt8], width: Int, height: Int) -> NSImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: width, height: height))
    }
}

/// View › Compare Devices, which opens the Compare window.
struct CompareCommand: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Compare Devices…", systemImage: "square.split.2x1") { openWindow(id: CompareView.windowID) }
            .keyboardShortcut("k", modifiers: [.command, .option])
    }
}
