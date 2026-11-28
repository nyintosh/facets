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

    /// The functions that took time, the most first.
    var entries: [Entry]
    /// Milliseconds of script time in all, without the time the page sat idle.
    var total: Double

    /// How many functions a profile lists.
    static let limit = 15

    /// From the result of Chromium's `Profiler.stop`: a tree of calls, and which call each sample was in with the
    /// microseconds since the sample before.
    init(chromium result: [String: Any]?) {
        let profile = result?["profile"] as? [String: Any]
        var frames: [Int: Entry] = [:]
        for node in profile?["nodes"] as? [[String: Any]] ?? [] {
            guard let id = (node["id"] as? NSNumber)?.intValue, let frame = node["callFrame"] as? [String: Any] else { continue }
            let name = frame["functionName"] as? String ?? ""
            frames[id] = Entry(function: name.isEmpty ? "(anonymous)" : name, url: frame["url"] as? String ?? "", line: ((frame["lineNumber"] as? NSNumber)?.intValue ?? -1) + 1, time: 0)
        }
        let samples = (profile?["samples"] as? [NSNumber] ?? []).map(\.intValue)
        let deltas = (profile?["timeDeltas"] as? [NSNumber] ?? []).map(\.doubleValue)
        var times: [String: Entry] = [:]
        for (sample, delta) in zip(samples, deltas) {
            // Chromium's own rows for waiting are not the page's work.
            guard var entry = frames[sample], !["(idle)", "(program)", "(root)"].contains(entry.function) else { continue }
            entry.time = (times[entry.id]?.time ?? 0) + delta / 1000
            times[entry.id] = entry
        }
        self.init(times)
    }

    /// From WebKit's `ScriptProfiler.trackingComplete` event: stack traces taken at a steady pace while script ran,
    /// each with its innermost call first.
    init(webKit params: [String: Any]?) {
        let traces = (params?["samples"] as? [String: Any])?["stackTraces"] as? [[String: Any]] ?? []
        let stamps = traces.compactMap { ($0["timestamp"] as? NSNumber)?.doubleValue }
        // Seconds between samples, from the closest pair: gaps where no script ran are longer.
        let pace = zip(stamps, stamps.dropFirst()).map { $1 - $0 }.filter { $0 > 0 }.min() ?? 0.001
        var times: [String: Entry] = [:]
        for trace in traces {
            guard let frame = (trace["stackFrames"] as? [[String: Any]])?.first else { continue }
            let name = frame["name"] as? String ?? ""
            var entry = Entry(function: name.isEmpty ? "(anonymous)" : name, url: frame["url"] as? String ?? "", line: (frame["line"] as? NSNumber)?.intValue ?? 0, time: 0)
            entry.time = (times[entry.id]?.time ?? 0) + pace * 1000
            times[entry.id] = entry
        }
        self.init(times)
    }

    private init(_ times: [String: Entry]) {
        total = times.values.reduce(0) { $0 + $1.time }
        entries = Array(times.values.sorted { ($0.time, $1.id) > ($1.time, $0.id) }.prefix(Self.limit))
    }
}
