import Foundation

/// Where a page's script time went while it was recorded: each function with the time spent in its own code.
struct CPUProfile: Equatable {
    struct Entry: Identifiable, Equatable {
        var function: String
        /// The script's address, empty for code with no file.
        var url: String
        /// The function's line, counting from 1; 0 when unknown.
        var line: Int
        /// Milliseconds in the function's own code, not in what it called.
        var time: Double

        var id: String { "\(function) \(url) \(line)" }

        var file: String {
            URLComponents(string: url)?.path.split(separator: "/").last.map(String.init) ?? ""
        }
    }

    /// One call as the flame chart draws it: a function, how deep in the stack, and when it ran, in milliseconds
    /// from the recording's first sample.
    struct Span: Equatable {
        var entry: Entry
        var depth: Int
        var start: Double
        var end: Double
    }

    /// The functions that took time, the most first.
    var entries: [Entry]
    /// Milliseconds of script time in all, without the time the page sat idle.
    var total: Double
    /// Every call in time order, for the flame chart.
    var spans: [Span] = []
    /// Milliseconds from the first sample to the last one's end.
    var duration: Double = 0

    /// How many functions a profile lists.
    static let limit = 15

    /// From the result of Chromium's `Profiler.stop`: a tree of calls, and which call each sample was in with the
    /// microseconds since the sample before. A sample in code whose address starts with one of `appSources`, or in
    /// built-in code that code called, isn't the page's: it's the app's own code in the page.
    init(chromium result: [String: Any]?, leavingOut appSources: [String]) {
        func isApps(_ url: String) -> Bool { appSources.contains { url.hasPrefix($0) } }
        let profile = result?["profile"] as? [String: Any]
        var frames: [Int: Entry] = [:]
        var callers: [Int: Int] = [:]
        for node in profile?["nodes"] as? [[String: Any]] ?? [] {
            guard let id = (node["id"] as? NSNumber)?.intValue, let frame = node["callFrame"] as? [String: Any] else { continue }
            for called in node["children"] as? [NSNumber] ?? [] {
                callers[called.intValue] = id
            }
            let name = frame["functionName"] as? String ?? ""
            frames[id] = Entry(function: name.isEmpty ? "(anonymous)" : name, url: frame["url"] as? String ?? "", line: ((frame["lineNumber"] as? NSNumber)?.intValue ?? -1) + 1, time: 0)
        }
        let samples = (profile?["samples"] as? [NSNumber] ?? []).map(\.intValue)
        let deltas = (profile?["timeDeltas"] as? [NSNumber] ?? []).map(\.doubleValue)
        // Built-in code has no address and counts for the code that called it.
        func isLeftOut(_ call: Int) -> Bool {
            var call: Int? = call
            while let at = call, let frame = frames[at] {
                if !frame.url.isEmpty { return isApps(frame.url) }
                call = callers[at]
            }
            return false
        }
        // Each sample covers the time since the one before it; its stack runs from the outermost call in.
        var timed: [(start: Double, length: Double, stack: [Entry])] = []
        var clock = 0.0
        for (sample, delta) in zip(samples, deltas) {
            var stack: [Entry] = []
            var call: Int? = sample
            while let at = call, let frame = frames[at], frame.function != "(root)" {
                // The app's own calls on the way to the page's are left out of the stack.
                if !isApps(frame.url) {
                    stack.insert(frame, at: 0)
                }
                call = callers[at]
            }
            let waiting = ["(idle)", "(program)"].contains(stack.last?.function ?? "(idle)")
            timed.append((clock, delta / 1000, waiting || isLeftOut(sample) ? [] : stack))
            clock += delta / 1000
        }
        var times: [String: Entry] = [:]
        for (sample, delta) in zip(samples, deltas) {
            // Chromium's own rows for waiting are not the page's work.
            guard var entry = frames[sample], !["(idle)", "(program)", "(root)"].contains(entry.function), !isLeftOut(sample) else { continue }
            entry.time = (times[entry.id]?.time ?? 0) + delta / 1000
            times[entry.id] = entry
        }
        self.init(times)
        spans = Self.spans(timed)
        duration = clock
    }

    /// From WebKit's `ScriptProfiler.trackingComplete` event: stack traces taken at a steady pace while script ran,
    /// each with its innermost call first. WebKit leaves many samples' times at 0 (seen on macOS 27.2), so the
    /// samples follow one another, each as long as the pace, with time for waiting only where two samples in a row
    /// both have their time and it shows a gap. A trace in code whose address starts with one of `appSources`, or in
    /// built-in code that code called, isn't the page's; nor is one of built-in code alone, as the app's frame counter
    /// gives (`requestAnimationFrame` with nothing of the page's above it).
    init(webKit params: [String: Any]?, leavingOut appSources: [String]) {
        func isApps(_ url: String) -> Bool { appSources.contains { url.hasPrefix($0) } }
        let traces = (params?["samples"] as? [String: Any])?["stackTraces"] as? [[String: Any]] ?? []
        let stamps = traces.map { ($0["timestamp"] as? NSNumber)?.doubleValue ?? 0 }
        // Seconds between samples, from the closest pair that both have their time; a gap longer than `longestPace` is
        // waiting, not the pace.
        let pace = zip(stamps, stamps.dropFirst()).filter { $0 > 0 && $1 > 0 }.map { $1 - $0 }.filter { $0 > 0 && $0 <= Self.longestPace }.min() ?? Self.webKitPace
        // Built-in code has no address and counts for the code that called it.
        func isLeftOut(_ calls: [[String: Any]]) -> Bool {
            guard let url = calls.lazy.compactMap({ $0["url"] as? String }).first(where: { !$0.isEmpty }) else { return true }
            return isApps(url)
        }
        var clock = 0.0
        let timed = traces.enumerated().map { index, trace in
            if index > 0, stamps[index - 1] > 0, stamps[index] > 0 {
                clock += max(stamps[index] - stamps[index - 1] - pace, 0) * 1000
            }
            defer { clock += pace * 1000 }
            let calls = trace["stackFrames"] as? [[String: Any]] ?? []
            let stack: [Entry] = isLeftOut(calls) ? [] : calls.reversed().filter { !isApps($0["url"] as? String ?? "") }.map { frame in
                let name = frame["name"] as? String ?? ""
                return Entry(function: name.isEmpty ? "(anonymous)" : name, url: frame["url"] as? String ?? "", line: (frame["line"] as? NSNumber)?.intValue ?? 0, time: 0)
            }
            return (start: clock, length: pace * 1000, stack: stack)
        }
        var times: [String: Entry] = [:]
        for trace in traces {
            let calls = trace["stackFrames"] as? [[String: Any]] ?? []
            guard let frame = calls.first, !isLeftOut(calls) else { continue }
            let name = frame["name"] as? String ?? ""
            var entry = Entry(function: name.isEmpty ? "(anonymous)" : name, url: frame["url"] as? String ?? "", line: (frame["line"] as? NSNumber)?.intValue ?? 0, time: 0)
            entry.time = (times[entry.id]?.time ?? 0) + pace * 1000
            times[entry.id] = entry
        }
        self.init(times)
        spans = Self.spans(timed)
        duration = timed.last.map { $0.start + $0.length } ?? 0
    }

    /// JavaScriptCore's sampling interval, in seconds, for a recording with no two timed samples in a row close
    /// enough to give it; it samples about every millisecond while script runs, so `longestPace` is far beyond it.
    private static let webKitPace = 0.001
    private static let longestPace = 0.01

    /// Each sample's stack joined into calls: a call goes on while the samples after it keep the same function at
    /// the same depth, under the same calls, with no gap between them; a sample with no stack, the page waiting,
    /// ends every call.
    static func spans(_ samples: [(start: Double, length: Double, stack: [Entry])]) -> [Span] {
        var spans: [Span] = []
        var open: [Int] = []
        for sample in samples {
            var kept = 0
            while kept < open.count, kept < sample.stack.count, spans[open[kept]].entry.id == sample.stack[kept].id, spans[open[kept]].end >= sample.start - sample.length / 2 {
                kept += 1
            }
            open.removeLast(open.count - kept)
            for depth in 0..<kept {
                spans[open[depth]].end = sample.start + sample.length
            }
            for depth in kept..<sample.stack.count {
                spans.append(Span(entry: sample.stack[depth], depth: depth, start: sample.start, end: sample.start + sample.length))
                open.append(spans.count - 1)
            }
        }
        return spans
    }

    private init(_ times: [String: Entry]) {
        total = times.values.reduce(0) { $0 + $1.time }
        entries = Array(times.values.sorted { ($0.time, $1.id) > ($1.time, $0.id) }.prefix(Self.limit))
    }
}
