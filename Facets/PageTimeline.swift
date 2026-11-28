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

    // MARK: - Frames

    /// Neither engine says here when frames were drawn, so a page counts its own while it's recorded: this
    /// JavaScript starts the count, on the page's animation frames.
    static let frameCounter = """
    window.__facetsFrames = { count: -1, longest: 0, last: performance.now() };
    (function \(frameCounterName)(now) {
      const frames = window.__facetsFrames;
      if (!frames) return;
      frames.count += 1;
      frames.longest = Math.max(frames.longest, now - frames.last);
      frames.last = now;
      requestAnimationFrame(\(frameCounterName));
    })(performance.now());
    0
    """
    /// The counting function's name, by which a recording of the page's script leaves it out.
    static let frameCounterName = "facetsFrameCounter"
    /// JavaScript that ends the count and gives it as JSON text: the frames, and the longest gap in milliseconds.
    static let frameCount = """
    (() => { const frames = window.__facetsFrames; window.__facetsFrames = undefined; return JSON.stringify(frames ? [frames.count, frames.longest] : [0, 0]); })()
    """

    /// Takes the frames a page counted, from `frameCount`'s JSON text.
    mutating func setFrames(json: Any?) {
        guard let text = json as? String, let counted = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Double], counted.count == 2 else { return }
        frames = Int(counted[0])
        longestFrame = counted[1]
    }

    // MARK: - WebKit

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

    /// From two results of Chromium's `Performance.getMetrics`, at the start and the end of the recording: each
    /// counts, in seconds, the page's time in one kind of work, nested work taken out of what holds it. Compiling
    /// script counts as script. Chromium keeps no count of paint, which is part of the other work, and none of the
    /// frames drawn, so the page counts its own, as a WebKit page does (`frameCounter`).
    init(chromium metrics: [String: Any]?, since start: [String: Any]?) {
        func seconds(_ result: [String: Any]?, _ name: String) -> Double {
            let metric = (result?["metrics"] as? [[String: Any]])?.first { $0["name"] as? String == name }
            return (metric?["value"] as? NSNumber)?.doubleValue ?? 0
        }
        func spent(_ names: String...) -> Double {
            names.reduce(0) { $0 + max(seconds(metrics, $1) - seconds(start, $1), 0) } * 1000
        }
        guard metrics != nil else { return }
        time = [
            .script: spent("ScriptDuration", "V8CompileDuration"),
            .style: spent("RecalcStyleDuration"),
            .layout: spent("LayoutDuration"),
            .other: spent("TaskOtherDuration"),
        ]
    }

    init() {}
}
