import Foundation

// Checks the page timelines in Facets/PageTimeline.swift. Run tools/check-timeline.sh.
@main
struct PageTimelineCheck {
    static func near(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 0.000_1 } ?? false
    }

    static func main() {
        // WebKit: a frame of 20 ms holding 6 ms of script, which itself holds 2 ms of layout, and 3 ms of paint.
        var webKit = PageTimeline()
        webKit.add(webKit: ["type": "RenderingFrame", "startTime": 1.000, "endTime": 1.020, "children": [
            ["type": "FunctionCall", "startTime": 1.001, "endTime": 1.007, "children": [["type": "Layout", "startTime": 1.003, "endTime": 1.005]]],
            ["type": "Paint", "startTime": 1.010, "endTime": 1.013],
        ]])
        webKit.add(webKit: ["type": "RecalculateStyles", "startTime": 1.030, "endTime": 1.031])
        check(near(webKit.time[.script], 4) && near(webKit.time[.layout], 2) && near(webKit.time[.paint], 3) && near(webKit.time[.style], 1), "each stretch counts once, for the innermost work")
        check(near(webKit.time[.other], 11) && near(webKit.total, 21), "what's left of a frame is other work")
        check(webKit.frames == 0, "WebKit's records don't count frames")
        webKit.setFrames(json: "[58,41.5]")
        check(webKit.frames == 58 && near(webKit.longestFrame, 41.5), "the page's own count of frames is taken")
        webKit.setFrames(json: nil)
        check(webKit.frames == 58, "a count that didn't come back changes nothing")

        // Chromium: the same shape as trace events in microseconds, with another thread's work to leave out.
        func event(_ name: String, _ start: Double, _ length: Double, thread: Int = 1) -> [String: Any] {
            ["name": name, "ph": "X", "ts": start, "dur": length, "pid": 7, "tid": thread]
        }
        let chromium = PageTimeline(chromium: [
            event("RunTask", 0, 20_000),
            event("FunctionCall", 1_000, 6_000), event("Layout", 3_000, 2_000),
            event("Paint", 10_000, 3_000),
            event("UpdateLayoutTree", 30_000, 1_000),
            event("RasterTask", 5_000, 50_000, thread: 2),
            ["name": "DrawFrame", "ph": "I", "ts": 16_000.0, "pid": 7, "tid": 3],
            ["name": "DrawFrame", "ph": "I", "ts": 49_000.0, "pid": 7, "tid": 3],
            ["name": "DrawFrame", "ph": "I", "ts": 33_000.0, "pid": 7, "tid": 3],
        ])
        check(near(chromium.time[.script], 4) && near(chromium.time[.layout], 2) && near(chromium.time[.paint], 3) && near(chromium.time[.style], 1) && near(chromium.time[.other], 11), "trace events nest by time on the page's main thread; other threads are left out")
        check(chromium.frames == 3 && near(chromium.longestFrame, 17), "frames come from their draw marks, in time order")
        check(PageTimeline(chromium: []).total == 0, "no events, an empty timeline")
        print("Page timeline checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
