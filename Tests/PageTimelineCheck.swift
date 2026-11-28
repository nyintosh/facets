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
        check(webKit.frames == 0, "the records don't count frames")
        webKit.setFrames(json: "[58,41.5]")
        check(webKit.frames == 58 && near(webKit.longestFrame, 41.5), "the page's own count of frames is taken")
        webKit.setFrames(json: nil)
        check(webKit.frames == 58, "a count that didn't come back changes nothing")

        // Chromium: the page's counts in seconds at the start and the end; what counts is what was added between.
        func metrics(_ values: [String: Double]) -> [String: Any] {
            ["metrics": values.map { ["name": $0.key, "value": $0.value] }]
        }
        let start = metrics(["ScriptDuration": 1.000, "V8CompileDuration": 0.100, "RecalcStyleDuration": 0.200, "LayoutDuration": 0.300, "TaskOtherDuration": 0.400, "TaskDuration": 2.000])
        let end = metrics(["ScriptDuration": 1.003, "V8CompileDuration": 0.101, "RecalcStyleDuration": 0.201, "LayoutDuration": 0.302, "TaskOtherDuration": 0.411, "TaskDuration": 2.018])
        let chromium = PageTimeline(chromium: end, since: start)
        check(near(chromium.time[.script], 4) && near(chromium.time[.layout], 2) && near(chromium.time[.style], 1) && near(chromium.time[.other], 11) && near(chromium.total, 18), "each kind of work is what its count grew by; compiling is script")
        check(chromium.time[.paint] == nil, "Chromium keeps no count of paint")
        check(near(PageTimeline(chromium: end, since: nil).time[.layout], 302), "with no counts from the start, the counts are taken as they are")
        check(near(PageTimeline(chromium: start, since: end).total, 0), "a count that went back counts as nothing")
        check(PageTimeline(chromium: nil, since: start).time.isEmpty, "no counts, an empty timeline")
        print("Page timeline checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
