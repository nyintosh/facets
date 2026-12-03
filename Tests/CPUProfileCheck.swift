import Foundation

// Checks the script profiles in Facets/CPUProfile.swift. Run tools/check-profile.sh.
@main
struct CPUProfileCheck {
    static func main() {
        // Chromium: samples name a node of the call tree; deltas are microseconds.
        let chromium = CPUProfile(chromium: ["profile": [
            "nodes": [
                ["id": 1, "callFrame": ["functionName": "(root)", "url": "", "lineNumber": -1]],
                ["id": 2, "callFrame": ["functionName": "(idle)", "url": "", "lineNumber": -1]],
                ["id": 3, "callFrame": ["functionName": "sortRows", "url": "https://shop.test/js/table.js", "lineNumber": 41]],
                ["id": 4, "callFrame": ["functionName": "", "url": "https://shop.test/js/app.js", "lineNumber": 9]],
                ["id": 5, "callFrame": ["functionName": "counter", "url": "facets:frame-counter", "lineNumber": 1], "children": [6, 7]],
                ["id": 6, "callFrame": ["functionName": "requestAnimationFrame", "url": "", "lineNumber": -1]],
                ["id": 7, "callFrame": ["functionName": "onTap", "url": "https://shop.test/js/app.js", "lineNumber": 3]],
            ],
            "samples": [2, 3, 3, 4, 3, 2, 5, 6, 7],
            "timeDeltas": [5000, 1000, 2000, 500, 1500, 9000, 700, 800, 400],
        ]], leavingOut: ["user-script:", "facets:"])
        check(chromium.entries.map(\.function) == ["sortRows", "(anonymous)", "onTap"], "the function that took most comes first; waiting isn't listed, nor the app's code and the built-ins it calls")
        check(abs((chromium.entries.first { $0.function == "onTap" }?.time ?? 0) - 0.4) < 0.001, "the page's code that the app's code calls is the page's")
        check(chromium.entries[0].time == 4.5 && chromium.entries[0].file == "table.js" && chromium.entries[0].line == 42, "its own time in milliseconds, its file and line")
        check(abs(chromium.total - 5.4) < 0.001, "the total is the script's time, without the idle time")

        // WebKit: a stack trace per sample, the innermost call first.
        func trace(_ time: Double, _ name: String) -> [String: Any] {
            ["timestamp": time, "stackFrames": [["name": name, "url": "https://shop.test/js/table.js", "line": 42], ["name": "render", "url": "", "line": 1]]]
        }
        let touched: [String: Any] = ["timestamp": 1.6, "stackFrames": [["name": "getComputedStyle", "url": "", "line": 0], ["name": "scrollerOf", "url": "user-script:3", "line": 37]]]
        let counted: [String: Any] = ["timestamp": 1.7, "stackFrames": [["name": "requestAnimationFrame", "url": "", "line": -1]]]
        let webKit = CPUProfile(webKit: ["samples": ["stackTraces": [trace(1.000, "sortRows"), trace(1.001, "sortRows"), trace(1.002, "compare"), trace(1.5, "sortRows"), touched, counted]]], leavingOut: ["user-script:", "facets:"])
        check(webKit.entries.map(\.function) == ["sortRows", "compare"], "the innermost call of each sample gets the time; a sample in the app's user script, a built-in it called, or built-in code alone gets none")
        check(abs(webKit.entries[0].time - 3) < 0.001 && abs(webKit.total - 4) < 0.001, "each sample counts for the pace samples are taken at")
        let untimed = CPUProfile(webKit: ["samples": ["stackTraces": [trace(0, "sortRows"), trace(0, "sortRows"), trace(0, "compare"), trace(9.000, "compare"), trace(9.002, "sortRows")]]], leavingOut: ["user-script:", "facets:"])
        check(abs(untimed.total - 10) < 0.001 && abs(untimed.duration - 10) < 0.001, "samples WebKit left at time 0 follow one another, each as long as the pace two timed samples in a row give (2 ms)")
        check(untimed.spans.map { "\($0.entry.function) \(Int($0.start.rounded()))-\(Int($0.end.rounded()))" } == ["render 0-10", "sortRows 0-4", "compare 4-8", "sortRows 8-10"], "untimed samples are laid end to end")
        let sparse = CPUProfile(webKit: ["samples": ["stackTraces": [trace(0, "sortRows"), trace(0, "sortRows"), trace(3.0, "compare"), trace(3.5, "compare")]]], leavingOut: ["user-script:", "facets:"])
        check(abs(sparse.total - 4) < 0.001 && abs(sparse.duration - 503) < 0.001, "timed samples far apart don't give the pace (1 ms then), only waiting between them")
        check(CPUProfile(chromium: nil, leavingOut: ["user-script:", "facets:"]).entries.isEmpty && CPUProfile(webKit: nil, leavingOut: ["user-script:", "facets:"]).total == 0, "no result, an empty profile")
        // The flame chart's calls.
        check(chromium.spans.map { "\($0.entry.function)@\($0.depth) \($0.start)-\($0.end)" } == ["sortRows@0 5.0-8.0", "(anonymous)@0 8.0-8.5", "sortRows@0 8.5-10.0", "onTap@0 20.5-20.9"], "samples of the same call join; another call, or waiting, ends it; the app's calls are left out of a stack")
        check(abs(chromium.duration - 20.9) < 0.001, "the chart runs from the first sample to the last")
        check(webKit.spans.map { "\($0.entry.function)@\($0.depth)" } == ["render@0", "sortRows@1", "compare@1", "render@0", "sortRows@1"], "the outermost call is at the top; a gap between samples ends a call")
        let nested = CPUProfile.spans([(0, 1, [entry("a"), entry("b")]), (1, 1, [entry("a"), entry("c")]), (2, 1, [entry("a")])])
        check(nested.map { "\($0.entry.function) \($0.start)-\($0.end)" } == ["a 0.0-3.0", "b 0.0-1.0", "c 1.0-2.0"], "an outer call goes on while what it calls changes")
        print("CPU profile checks passed.")
    }

    static func entry(_ name: String) -> CPUProfile.Entry {
        CPUProfile.Entry(function: name, url: "", line: 0, time: 0)
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
