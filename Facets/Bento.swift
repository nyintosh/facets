import CoreGraphics

/// Lays panes out like a bento box: every page at one shared zoom, and each pane placed as high, then as far left, as
/// it fits beside the ones before it (a skyline packer), so smaller panes fill the space next to bigger ones.
enum Bento {
    struct Layout: Equatable {
        var zoom: CGFloat
        /// Each pane's top-left corner, in the order the screens were given.
        var origins: [CGPoint]
        var size: CGSize
    }

    /// With `fit`, the zoom is the largest, up to 100%, at which every pane fits in `bounds`; without it, pages are at
    /// 100% in one row, left to right, that scrolls sideways. `header` is the height each pane's bar adds above its
    /// page.
    static func layout(_ screens: [CGSize], in bounds: CGSize, header: CGFloat, spacing: CGFloat, fit: Bool) -> Layout {
        guard fit else { return row(screens, header: header, spacing: spacing) }
        let full = pack(screens, zoom: 1, width: bounds.width, header: header, spacing: spacing)
        guard !screens.isEmpty, !fits(full, in: bounds) else { return full }
        // Packing isn't strictly monotonic in the zoom, so the search keeps the last zoom that really fit.
        var fitting = pack(screens, zoom: minimumZoom, width: bounds.width, header: header, spacing: spacing)
        var low = minimumZoom
        var high: CGFloat = 1
        for _ in 0..<24 {
            let zoom = (low + high) / 2
            let layout = pack(screens, zoom: zoom, width: bounds.width, header: header, spacing: spacing)
            if fits(layout, in: bounds) {
                fitting = layout
                low = zoom
            } else {
                high = zoom
            }
        }
        return fitting
    }

    /// Every pane at 100%, side by side from the left, their tops lined up.
    private static func row(_ screens: [CGSize], header: CGFloat, spacing: CGFloat) -> Layout {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        for screen in screens {
            origins.append(CGPoint(x: x, y: 0))
            x += screen.width + spacing
        }
        let height = screens.map { $0.height + header }.max() ?? 0
        return Layout(zoom: 1, origins: origins, size: CGSize(width: max(x - spacing, 0), height: height))
    }

    /// The order, as indices into `screens`, that packs best: the largest zoom, then the shortest layout. The current
    /// order wins ties, so arranging twice changes nothing.
    static func bestOrder(_ screens: [CGSize], in bounds: CGSize, header: CGFloat, spacing: CGFloat, fit: Bool) -> [Int] {
        let current = Array(screens.indices)
        let candidates = [
            current,
            current.sorted { screens[$0].width > screens[$1].width },
            current.sorted { screens[$0].height > screens[$1].height },
            current.sorted { screens[$0].width * screens[$0].height > screens[$1].width * screens[$1].height },
        ]
        func score(_ order: [Int]) -> (CGFloat, CGFloat) {
            let layout = layout(order.map { screens[$0] }, in: bounds, header: header, spacing: spacing, fit: fit)
            return (layout.zoom, -layout.size.height)
        }
        var best = current
        var bestScore = score(current)
        for order in candidates.dropFirst() {
            let orderScore = score(order)
            if orderScore > bestScore {
                best = order
                bestScore = orderScore
            }
        }
        return best
    }

    /// Below this a page is too small to read; the window scrolls instead.
    private static let minimumZoom: CGFloat = 0.05

    private struct Segment {
        var x: CGFloat
        var width: CGFloat
        var y: CGFloat
    }

    private static func fits(_ layout: Layout, in bounds: CGSize) -> Bool {
        layout.size.width <= bounds.width && layout.size.height <= bounds.height
    }

    static func pack(_ screens: [CGSize], zoom: CGFloat, width: CGFloat, header: CGFloat, spacing: CGFloat) -> Layout {
        // Each pane takes its gap to its right and below it, so the room gains one gap.
        let room = width + spacing
        var skyline = [Segment(x: 0, width: room, y: 0)]
        var origins: [CGPoint] = []
        var size = CGSize.zero
        for screen in screens {
            let paneWidth = screen.width * zoom + spacing
            let paneHeight = screen.height * zoom + header + spacing
            var spot: CGPoint?
            // The skyline runs left to right, so the first lowest spot is also the leftmost.
            for segment in skyline where segment.x + paneWidth <= room + 0.001 {
                let y = skyline.filter { $0.x < segment.x + paneWidth && $0.x + $0.width > segment.x }.map(\.y).max() ?? 0
                if spot == nil || y < spot!.y {
                    spot = CGPoint(x: segment.x, y: y)
                }
            }
            // A pane wider than the room goes below everything, at the left.
            let origin = spot ?? CGPoint(x: 0, y: skyline.map(\.y).max() ?? 0)
            origins.append(origin)
            raise(&skyline, from: origin.x, width: paneWidth, to: origin.y + paneHeight)
            size.width = max(size.width, origin.x + paneWidth - spacing)
            size.height = max(size.height, origin.y + paneHeight - spacing)
        }
        return Layout(zoom: zoom, origins: origins, size: size)
    }

    private static func raise(_ skyline: inout [Segment], from x: CGFloat, width: CGFloat, to y: CGFloat) {
        let end = x + width
        var raised: [Segment] = []
        for segment in skyline {
            let segmentEnd = segment.x + segment.width
            if segmentEnd <= x || segment.x >= end {
                raised.append(segment)
                continue
            }
            if segment.x < x {
                raised.append(Segment(x: segment.x, width: x - segment.x, y: segment.y))
            }
            if segmentEnd > end {
                raised.append(Segment(x: end, width: segmentEnd - end, y: segment.y))
            }
        }
        raised.append(Segment(x: x, width: width, y: y))
        skyline = raised.sorted { $0.x < $1.x }
    }
}
