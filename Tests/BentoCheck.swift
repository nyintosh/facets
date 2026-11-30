import CoreGraphics

// Checks the bento packer in Facets/Bento.swift. Run tools/check-bento.sh.
@main
struct BentoCheck {
    static func main() {
        // A wide window: three phones in one row, at 100%.
        let phones = Array(repeating: CGSize(width: 400, height: 800), count: 3)
        let row = Bento.layout(phones, in: CGSize(width: 2000, height: 1000), header: 50, spacing: 20, fit: true)
        check(row.zoom == 1, "phones in a wide window stay at 100%")
        check(row.origins == [CGPoint(x: 0, y: 0), CGPoint(x: 420, y: 0), CGPoint(x: 840, y: 0)], "phones sit in one row")

        // A tall pane and two wide ones: the wide ones stack beside the tall one.
        let mixed = [CGSize(width: 400, height: 1000), CGSize(width: 800, height: 500), CGSize(width: 800, height: 500)]
        let stacked = Bento.layout(mixed, in: CGSize(width: 1200, height: 1000), header: 0, spacing: 0, fit: true)
        check(stacked.zoom == 1, "the bento fits at 100%")
        check(stacked.origins == [CGPoint(x: 0, y: 0), CGPoint(x: 400, y: 0), CGPoint(x: 400, y: 500)], "wide panes stack beside the tall one")

        // Real devices in a small window: every pane inside the window, none overlapping.
        let devices = [
            CGSize(width: 402, height: 874), CGSize(width: 412, height: 924), CGSize(width: 820, height: 1180),
            CGSize(width: 1512, height: 982), CGSize(width: 1920, height: 1080), CGSize(width: 466, height: 678),
        ]
        let bounds = CGSize(width: 1400, height: 800)
        let packed = Bento.layout(devices, in: bounds, header: 66, spacing: 24, fit: true)
        let frames = zip(devices, packed.origins).map { screen, origin in
            CGRect(x: origin.x, y: origin.y, width: screen.width * packed.zoom, height: screen.height * packed.zoom + 66)
        }
        check(frames.allSatisfy { $0.maxX <= bounds.width + 0.01 && $0.maxY <= bounds.height + 0.01 }, "every pane is inside the window")
        for (index, frame) in frames.enumerated() {
            for other in frames[(index + 1)...] {
                check(!frame.intersects(other.insetBy(dx: 0.01, dy: 0.01)), "no two panes overlap")
            }
        }
        check(packed.zoom > 0.2, "the six devices pack larger than 20% (got \(packed.zoom))")

        // Arranging never makes pages smaller, and arranging an arranged order changes nothing.
        let order = Bento.bestOrder(devices, in: bounds, header: 66, spacing: 24, fit: true)
        let arranged = Bento.layout(order.map { devices[$0] }, in: bounds, header: 66, spacing: 24, fit: true)
        check(arranged.zoom >= packed.zoom, "arranging doesn't shrink the pages")
        let again = Bento.bestOrder(order.map { devices[$0] }, in: bounds, header: 66, spacing: 24, fit: true)
        check(again == Array(devices.indices), "arranging twice changes nothing")

        // Without Zoom to Fit: 100%, in one row that scrolls sideways.
        let actual = Bento.layout(devices, in: bounds, header: 66, spacing: 24, fit: false)
        check(actual.zoom == 1, "without Zoom to Fit pages are at 100%")
        check(actual.origins.allSatisfy { $0.y == 0 }, "without Zoom to Fit the panes are in one row")
        check(zip(actual.origins, actual.origins.dropFirst()).allSatisfy { $0.x < $1.x }, "the row goes left to right")
        check(actual.size.width == devices.map(\.width).reduce(0, +) + 24 * CGFloat(devices.count - 1), "the row is as wide as its panes and the gaps")
        check(actual.size.height == devices.map(\.height).max()! + 66, "the row is as tall as its tallest pane")

        print("Bento: all checks passed.")
    }

    static func check(_ condition: Bool, _ message: String) {
        if !condition {
            print("FAILED: \(message)")
            exit(1)
        }
    }
}
