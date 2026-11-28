import Foundation

// Checks the page timings in Facets/Performance.swift. Run tools/check-performance.sh.
@main
struct PerformanceCheck {
    static func main() {
        // WebKit's shape: no long tasks or layout shifts, so those are null.
        let timings = PageTimings(json: #"{"firstByte":42.5,"firstPaint":180,"largestPaint":null,"domReady":220.4,"load":1310,"blocking":null,"layoutShift":null,"requests":8,"transferred":51234}"#)
        check(timings?.values[.firstByte] == 42.5 && timings?.values[.load] == 1310, "measurements are read")
        check(timings?.values[.largestPaint] == nil && timings?.values[.blocking] == nil, "what the engine can't measure is missing")
        check(PageTimings(json: nil) == nil && PageTimings(json: "nope") == nil, "bad text gives nothing")
        check(PageTimings.text(42.5, .milliseconds) == "43 ms" || PageTimings.text(42.5, .milliseconds) == "42 ms", "short times in milliseconds")
        check(PageTimings.text(1310, .milliseconds) == "1.31 s", "long times in seconds")
        check(PageTimings.text(0.0421, .score) == "0.042" && PageTimings.text(8, .count) == "8", "scores and counts")
        check(Set(PageTimings.Metric.allCases.map(\.meaning)).count == PageTimings.Metric.allCases.count, "each metric explains itself")
        print("Performance checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
