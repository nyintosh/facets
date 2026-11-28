import Foundation

/// What a page's main thread did while it was recorded: the time in each kind of work, and the frames it drew.
struct PageTimeline: Equatable {
    /// The kinds of work a page's time goes to, as browsers' timelines group them.
    enum Work: String, CaseIterable, Identifiable {
        case script = "Scripting"
        case style = "Style"
        case layout = "Layout"
        case paint = "Paint"
        case other = "Other"

        var id: Self { self }
    }

    /// Milliseconds in each kind of work, counting each stretch of time once, for the innermost work going on.
    var time: [Work: Double] = [:]
    var frames = 0
    /// The longest gap between two frames, in milliseconds; a long one is a stutter.
    var longestFrame = 0.0

    var total: Double {
        time.values.reduce(0, +)
    }

    // MARK: - WebKit

    /// WebKit's records don't say when frames were drawn, so a WebKit page counts its own while it's recorded: this
    /// JavaScript starts the count, on the page's animation frames.
    static let frameCounter = """
    window.__facetsFrames = { count: -1, longest: 0, last: performance.now() };
    (function frame(now) {
      const frames = window.__facetsFrames;
      if (!frames) return;
      frames.count += 1;
      frames.longest = Math.max(frames.longest, now - frames.last);
      frames.last = now;
      requestAnimationFrame(frame);
    })(performance.now());
    0
    """
    /// JavaScript that ends the count and gives it as JSON text: the frames, and the longest gap in milliseconds.
    static let frameCount = """
    (() => { const frames = window.__facetsFrames; window.__facetsFrames = undefined; return JSON.stringify(frames ? [frames.count, frames.longest] : [0, 0]); })()
    """

    /// Takes the frames a WebKit page counted, from `frameCount`'s JSON text.
    mutating func setFrames(json: Any?) {
        guard let text = json as? String, let counted = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Double], counted.count == 2 else { return }
        frames = Int(counted[0])
        longestFrame = counted[1]
    }

    /// Adds a record from WebKit's `Timeline.eventRecorded` event: a tree of records, each with its type and its
    /// start and end in seconds. Frames are counted apart (`frameCounter`).
    mutating func add(webKit record: [String: Any]) {
        guard let type = record["type"] as? String else { return }
        let children = record["children"] as? [[String: Any]] ?? []
        if let start = (record["startTime"] as? NSNumber)?.doubleValue, let end = (record["endTime"] as? NSNumber)?.doubleValue, end > start {
            // The record's own time is what its children don't account for.
            let inside = children.reduce(0.0) { sum, child in
                let from = (child["startTime"] as? NSNumber)?.doubleValue ?? 0, to = (child["endTime"] as? NSNumber)?.doubleValue ?? 0
                return sum + max(to - from, 0)
            }
            time[Self.work(webKit: type), default: 0] += max(end - start - inside, 0) * 1000
        }
        children.forEach { add(webKit: $0) }
    }

    private static func work(webKit type: String) -> Work {
        switch type {
        case "EvaluateScript", "FunctionCall", "TimerFire", "EventDispatch", "FireAnimationFrame", "ObserverCallback", "ProbeSample", "ConsoleProfile": .script
        case "RecalculateStyles": .style
        case "Layout": .layout
        case "Paint", "Composite": .paint
        default: .other
        }
    }

    // MARK: - Chromium

    /// From the trace events of Chromium's `Tracing.dataCollected`: each a named stretch of a thread's time, in
    /// microseconds, nested by when it ran. Only the page's main thread counts, the one that runs its layout.
    init(chromium events: [[String: Any]]) {
        func number(_ event: [String: Any], _ key: String) -> Double? { (event[key] as? NSNumber)?.doubleValue }
        func thread(_ event: [String: Any]) -> String { "\(event["pid"] ?? "") \(event["tid"] ?? "")" }
        // The main thread is the one with the most of the work only it does.
        var counts: [String: Int] = [:]
        for event in events where Self.work(chromium: event["name"] as? String ?? "") != .other {
            counts[thread(event), default: 0] += 1
        }
        guard let main = counts.max(by: { $0.value < $1.value })?.key else { return }
        // Frames are marked as moments, on whichever thread draws them.
        let draws = events.filter { $0["name"] as? String == "DrawFrame" }.compactMap { number($0, "ts") }.sorted()
        frames = draws.count
        longestFrame = zip(draws, draws.dropFirst()).map { ($1 - $0) / 1000 }.max() ?? 0
        // Each stretch's own time is what the stretches inside it don't account for.
        let stretches = events
            .filter { $0["ph"] as? String == "X" && thread($0) == main }
            .compactMap { event -> (start: Double, end: Double, work: Work)? in
                guard let start = number(event, "ts"), let length = number(event, "dur") else { return nil }
                return (start, start + length, Self.work(chromium: event["name"] as? String ?? ""))
            }
            .sorted { ($0.start, -$0.end) < ($1.start, -$1.end) }
        var open: [(end: Double, work: Work, inside: Double, start: Double)] = []
        func close(until time: Double) {
            while let last = open.last, last.end <= time {
                open.removeLast()
                self.time[last.work, default: 0] += max(last.end - last.start - last.inside, 0) / 1000
                if !open.isEmpty {
                    open[open.count - 1].inside += last.end - last.start
                }
            }
        }
        for stretch in stretches {
            close(until: stretch.start)
            open.append((stretch.end, stretch.work, 0, stretch.start))
        }
        close(until: .infinity)
    }

    init() {}

    private static func work(chromium name: String) -> Work {
        switch name {
        case "EvaluateScript", "FunctionCall", "TimerFire", "EventDispatch", "FireAnimationFrame", "v8.compile", "V8.GC_MC_BACKGROUND_MARKING", "MinorGC", "MajorGC", "RunMicrotasks", "XHRReadyStateChange", "XHRLoad": .script
        case "UpdateLayoutTree", "RecalculateStyles", "ParseAuthorStyleSheet": .style
        case "Layout": .layout
        case "Paint", "PrePaint", "Layerize", "Commit", "CompositeLayers", "PaintImage", "RasterTask": .paint
        default: .other
        }
    }
}
