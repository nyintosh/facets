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
                ["id": 5, "callFrame": ["functionName": "counter", "url": "", "lineNumber": 1], "children": [6]],
                ["id": 6, "callFrame": ["functionName": "requestAnimationFrame", "url": "", "lineNumber": -1]],
            ],
            "samples": [2, 3, 3, 4, 3, 2, 5, 6],
            "timeDeltas": [5000, 1000, 2000, 500, 1500, 9000, 700, 800],
        ]], leavingOut: "counter")
        check(chromium.entries.map(\.function) == ["sortRows", "(anonymous)"], "the function that took most comes first; waiting isn't listed, nor the function left out and what it calls")
        check(chromium.entries[0].time == 4.5 && chromium.entries[0].file == "table.js" && chromium.entries[0].line == 42, "its own time in milliseconds, its file and line")
        check(chromium.total == 5, "the total is the script's time, without the idle time")

        // WebKit: a stack trace per sample, the innermost call first.
        func trace(_ time: Double, _ name: String) -> [String: Any] {
            ["timestamp": time, "stackFrames": [["name": name, "url": "https://shop.test/js/table.js", "line": 42], ["name": "render", "url": "", "line": 1]]]
        }
        let counted: [String: Any] = ["timestamp": 1.6, "stackFrames": [["name": "requestAnimationFrame", "url": "", "line": 0], ["name": "counter", "url": "", "line": 2]]]
        let webKit = CPUProfile(webKit: ["samples": ["stackTraces": [trace(1.000, "sortRows"), trace(1.001, "sortRows"), trace(1.002, "compare"), trace(1.5, "sortRows"), counted]]], leavingOut: "counter")
        check(webKit.entries.map(\.function) == ["sortRows", "compare"], "the innermost call of each sample gets the time; a sample that passes through the function left out gets none")
        check(abs(webKit.entries[0].time - 3) < 0.001 && abs(webKit.total - 4) < 0.001, "each sample counts for the pace samples are taken at")
        check(CPUProfile(chromium: nil, leavingOut: "counter").entries.isEmpty && CPUProfile(webKit: nil, leavingOut: "counter").total == 0, "no result, an empty profile")
        print("CPU profile checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
