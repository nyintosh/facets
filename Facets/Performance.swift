import Foundation

/// How one device's page loaded, from the browser's own measurements (the Performance API in the page).
struct PageTimings: Equatable {
    /// One measurement the Performance tab compares across devices.
    enum Metric: String, CaseIterable, Identifiable {
        case firstByte = "First Byte"
        case firstPaint = "First Contentful Paint"
        case largestPaint = "Largest Contentful Paint"
        case domReady = "DOM Content Loaded"
        case load = "Load"
        case blocking = "Blocking Time"
        case layoutShift = "Layout Shift"
        case requests = "Requests"
        case transferred = "Transferred"

        var id: Self { self }

        /// What the numbers are, for showing them.
        enum Unit {
            case milliseconds, score, count, bytes
        }

        var unit: Unit {
            switch self {
            case .layoutShift: .score
            case .requests: .count
            case .transferred: .bytes
            default: .milliseconds
            }
        }

        /// What the metric says, for its help.
        var meaning: String {
            switch self {
            case .firstByte: "When the first byte of the page arrived."
            case .firstPaint: "When the first text or image was drawn."
            case .largestPaint: "When the largest text block or image in view was drawn."
            case .domReady: "When the document was parsed and its scripts had run."
            case .load: "When the page and everything it loads had finished."
            case .blocking: "How long tasks over 50 ms kept the page from responding, in total."
            case .layoutShift: "How much content moved after it was drawn; under 0.1 is good."
            case .requests: "How many files the page asked for."
            case .transferred: "How much came over the network."
            }
        }
    }

    /// The values the engine could measure; a metric its engine doesn't have is missing.
    var values: [Metric: Double]

    /// JavaScript, an expression for a promise of JSON text with the measurements. Entries the page has already
    /// passed (its largest paint, layout shifts, long tasks) come from observers asked for their buffered entries.
    static let script = """
    (async () => {
      const nav = performance.getEntriesByType('navigation')[0];
      const paint = Object.fromEntries(performance.getEntriesByType('paint').map(entry => [entry.name, entry.startTime]));
      const past = type => new Promise(done => {
        try {
          const seen = [];
          const observer = new PerformanceObserver(list => seen.push(...list.getEntries()));
          observer.observe({ type, buffered: true });
          setTimeout(() => { observer.disconnect(); done(seen); }, 60);
        } catch (error) { done(null); }
      });
      const supports = type => (PerformanceObserver.supportedEntryTypes || []).includes(type);
      const largest = supports('largest-contentful-paint') ? await past('largest-contentful-paint') : null;
      const shifts = supports('layout-shift') ? await past('layout-shift') : null;
      const tasks = supports('longtask') ? await past('longtask') : null;
      const resources = performance.getEntriesByType('resource');
      return JSON.stringify({
        firstByte: nav ? nav.responseStart : null,
        firstPaint: paint['first-contentful-paint'] ?? null,
        largestPaint: largest && largest.length ? largest[largest.length - 1].startTime : null,
        domReady: nav && nav.domContentLoadedEventEnd ? nav.domContentLoadedEventEnd : null,
        load: nav && nav.loadEventEnd ? nav.loadEventEnd : null,
        blocking: tasks ? tasks.reduce((sum, task) => sum + Math.max(0, task.duration - 50), 0) : null,
        layoutShift: shifts ? shifts.filter(shift => !shift.hadRecentInput).reduce((sum, shift) => sum + shift.value, 0) : null,
        requests: resources.length + (nav ? 1 : 0),
        // Another site's file without Timing-Allow-Origin reports no size and no timings; with any, the total is unknown.
        transferred: resources.some(resource => resource.transferSize === 0 && resource.responseStart === 0) ? null
          : resources.reduce((sum, resource) => sum + (resource.transferSize || 0), nav ? nav.transferSize || 0 : 0),
      });
    })()
    """

    /// From that JSON text; nil when it isn't one.
    init?(json: Any?) {
        guard let text = json as? String, let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return nil }
        let keys: [Metric: String] = [.firstByte: "firstByte", .firstPaint: "firstPaint", .largestPaint: "largestPaint", .domReady: "domReady", .load: "load", .blocking: "blocking", .layoutShift: "layoutShift", .requests: "requests", .transferred: "transferred"]
        values = keys.compactMapValues { object[$0] as? Double }
    }

    /// A value as the tab shows it.
    static func text(_ value: Double, _ unit: Metric.Unit) -> String {
        switch unit {
        case .milliseconds: value < 1000 ? "\(Int(value.rounded())) ms" : (value / 1000).formatted(.number.precision(.fractionLength(2))) + " s"
        case .score: value.formatted(.number.precision(.fractionLength(3)))
        case .count: "\(Int(value))"
        case .bytes: Int64(value).formatted(.byteCount(style: .file))
        }
    }
}
