import SwiftUI

/// The Performance tab: how the page loaded on each device, side by side, from the browsers' own measurements. For
/// each measurement the slowest device's bar is full and the others are drawn against it. Record then shows, for
/// what was done on the page meanwhile, where each device's time went (script, style, layout, paint), the frames it
/// drew, and the functions it spent its script time in.
struct PerformanceView: View {
    @Environment(Facets.self) private var facets
    /// The device shown; every device when nil.
    let shown: Pane?

    @State private var timings: [Pane.ID: PageTimings] = [:]
    /// Counts readings asked for with Measure Again.
    @State private var readings = 0

    private static let nameWidth: CGFloat = 190
    private static let barHeight: CGFloat = 5

    var body: some View {
        let panes = facets.panes.filter { shown == nil || $0.id == shown?.id }
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 0) {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                    GridRow {
                        HStack(spacing: 6) {
                            Button("Measure Again", systemImage: "arrow.clockwise") { readings += 1 }
                            Button(recording ? "Stop" : "Record", systemImage: recording ? "stop.fill" : "record.circle") { record(panes) }
                                .foregroundStyle(recording ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                                .help(recording ? "Stop Recording" : "Record Where Script Time Goes While You Use the Page")
                        }
                        .controlSize(.small)
                        // As wide as the two buttons need; the names under them share the column.
                        .fixedSize()
                        ForEach(panes) { pane in
                            Text(facets.name(of: pane))
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                        }
                    }
                    Divider()
                    ForEach(PageTimings.Metric.allCases) { metric in
                        let worst = panes.compactMap { timings[$0.id]?.values[metric] }.max() ?? 0
                        GridRow {
                            Text(metric.rawValue)
                                .font(.system(size: 12))
                                .frame(width: Self.nameWidth, alignment: .leading)
                                .help(metric.meaning)
                            ForEach(panes) { pane in
                                cell(timings[pane.id]?.values[metric], metric, worst: worst)
                            }
                        }
                    }
                }
                .padding(ToolsDock.inset + 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                if recording {
                    Text("Recording. Use the page, then press Stop.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, ToolsDock.inset + 4)
                }
                // What the last recording found, a list for each device.
                HStack(alignment: .top, spacing: 24) {
                    ForEach(panes.filter { facets.recordedProfiles[$0.id] != nil || facets.recordedTimelines[$0.id] != nil }) { pane in
                        VStack(alignment: .leading, spacing: 10) {
                            if let timeline = facets.recordedTimelines[pane.id] {
                                self.timeline(timeline, of: pane)
                            }
                            if let profile = facets.recordedProfiles[pane.id] {
                                self.profile(profile, of: pane)
                            }
                        }
                    }
                }
                .padding(ToolsDock.inset + 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Each device's calls over time, as Chrome DevTools' flame chart draws them.
                ForEach(panes.filter { facets.recordedProfiles[$0.id]?.spans.isEmpty == false }) { pane in
                    if let profile = facets.recordedProfiles[pane.id] {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(facets.name(of: pane)): calls over time")
                                .font(.system(size: 11, weight: .semibold))
                            FlameChart(profile: profile) { entry in
                                if !entry.url.isEmpty {
                                    facets.revealSource(entry.url, line: max(entry.line - 1, 0), in: pane.id)
                                }
                            }
                        }
                        .padding(.horizontal, ToolsDock.inset + 4)
                        .padding(.bottom, 12)
                        .containerRelativeFrame(.horizontal, alignment: .leading)
                    }
                }
            }
        }
        .overlay {
            if facets.url == nil {
                ContentUnavailableView("No Page", systemImage: "gauge.with.dots.needle.33percent", description: Text("Open a page to see how it loads on each device."))
                    .background(.background)
            }
        }
        // Measured when the tab shows, when a page finishes loading, and on Measure Again.
        .task(id: "\(facets.url?.absoluteString ?? "") \(facets.loadProgress.isEmpty) \(readings) \(panes.map(\.id))") {
            guard facets.url != nil, facets.loadProgress.isEmpty else { return }
            // A moment after the load, so the load's own end is measured too.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            for pane in panes {
                facets.evaluateAsync(PageTimings.script, in: pane.id) { timings[pane.id] = PageTimings(json: $0) }
            }
        }
    }

    private var recording: Bool {
        !facets.profiling.isEmpty
    }

    private func record(_ panes: [Pane]) {
        if recording {
            for pane in panes where facets.profiling.contains(pane.id) {
                facets.stopRecording(pane.id) { facets.recordedProfiles[pane.id] = $0 } timeline: { facets.recordedTimelines[pane.id] = $0 }
            }
        } else {
            facets.recordedProfiles = [:]
            facets.recordedTimelines = [:]
            panes.forEach { facets.startRecording($0.id) }
        }
    }

    private static let timelineWidth: CGFloat = 320

    /// A device's timeline: one bar split by where the time went, the amounts under it, and its frames.
    private func timeline(_ timeline: PageTimeline, of pane: Pane) -> some View {
        let shown = PageTimeline.Work.allCases.filter { (timeline.time[$0] ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(facets.name(of: pane)): \(PageTimings.text(timeline.total, .milliseconds)) of work")
                .font(.system(size: 11, weight: .semibold))
            HStack(spacing: 1) {
                ForEach(shown) { work in
                    Rectangle()
                        .fill(Self.color(work))
                        .frame(width: max(Self.timelineWidth * (timeline.time[work] ?? 0) / max(timeline.total, 0.001), 1), height: 8)
                        .help("\(work.rawValue): \(PageTimings.text(timeline.time[work] ?? 0, .milliseconds))")
                }
            }
            .clipShape(.capsule)
            HStack(spacing: 10) {
                ForEach(shown) { work in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Self.color(work))
                            .frame(width: 6, height: 6)
                        Text("\(work.rawValue) \(PageTimings.text(timeline.time[work] ?? 0, .milliseconds))")
                    }
                }
            }
            .foregroundStyle(.secondary)
            Text(timeline.frames == 0 ? "No frames drawn while recording." : "\(timeline.frames) frames, the longest \(PageTimings.text(timeline.longestFrame, .milliseconds))")
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .fixedSize()
    }

    /// The colours browsers' timelines give each kind of work.
    private static func color(_ work: PageTimeline.Work) -> Color {
        switch work {
        case .script: Color(nsColor: .systemYellow)
        case .style: Color(nsColor: .systemPurple)
        case .layout: Color(nsColor: .systemIndigo)
        case .paint: Color(nsColor: .systemGreen)
        case .other: Color(nsColor: .systemGray)
        }
    }

    /// A device's recording: its script time, then each function with the time in its own code, most first.
    private func profile(_ profile: CPUProfile, of pane: Pane) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(facets.name(of: pane)): \(PageTimings.text(profile.total, .milliseconds)) of script")
                .font(.system(size: 11, weight: .semibold))
            if profile.entries.isEmpty {
                Text("No script ran while recording.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            ForEach(profile.entries) { entry in
                HStack(spacing: 8) {
                    Text(PageTimings.text(entry.time, .milliseconds))
                        .monospacedDigit()
                        .frame(width: 56, alignment: .trailing)
                    Capsule()
                        .fill(.tint)
                        .frame(width: max(60 * entry.time / max(profile.entries.first?.time ?? 1, 0.001), 2), height: Self.barHeight)
                        .frame(width: 60, alignment: .leading)
                    Text(entry.function)
                        .font(.system(size: 11, design: .monospaced))
                    Text(entry.file.isEmpty ? "" : "\(entry.file):\(entry.line)")
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 11))
                .lineLimit(1)
                .help(entry.url)
            }
        }
        .fixedSize()
    }

    private func cell(_ value: Double?, _ metric: PageTimings.Metric, worst: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value.map { PageTimings.text($0, metric.unit) } ?? "–")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(value == nil ? .tertiary : .primary)
                .help(value == nil ? "This device's browser doesn't measure this." : metric.meaning)
            Capsule()
                .fill(.quaternary)
                .frame(width: 140, height: Self.barHeight)
                .overlay(alignment: .leading) {
                    if let value, worst > 0 {
                        Capsule()
                            .fill(.tint)
                            .frame(width: max(140 * value / worst, Self.barHeight), height: Self.barHeight)
                    }
                }
        }
    }
}

/// A recording's calls over time: the outermost on top, what each called under it, as wide as it ran. Pinch or the
/// buttons zoom in, a drag moves along; a click names a call and a double-click opens it in Sources.
private struct FlameChart: View {
    let profile: CPUProfile
    let open: (CPUProfile.Entry) -> Void

    /// How many times closer than the whole recording, and where the view starts, in milliseconds.
    @State private var zoom = 1.0
    @State private var start = 0.0
    @State private var pinchedFrom: Double?
    @State private var draggedFrom: Double?
    @State private var selected: CPUProfile.Span?

    private static let rowHeight: CGFloat = 16
    /// Deeper calls than this aren't drawn.
    private static let depthLimit = 30
    private static let zooms = 1.0...2_000.0
    private static let colors: [NSColor] = [.systemBlue, .systemGreen, .systemOrange, .systemPurple, .systemTeal, .systemPink, .systemIndigo, .systemBrown]

    var body: some View {
        let depth = min((profile.spans.map(\.depth).max() ?? 0) + 1, Self.depthLimit)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button("Zoom Out", systemImage: "minus.magnifyingglass") { zoom(by: 0.5) }
                    .disabled(zoom <= Self.zooms.lowerBound)
                Button("Zoom In", systemImage: "plus.magnifyingglass") { zoom(by: 2) }
                    .disabled(zoom >= Self.zooms.upperBound)
                Button("Zoom to Fit", action: fit)
                Spacer()
                if let selected {
                    Text("\(selected.entry.function)  \(PageTimings.text(selected.end - selected.start, .milliseconds))  \(selected.entry.file.isEmpty ? "" : "\(selected.entry.file):\(selected.entry.line)")")
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .textSelection(.enabled)
                }
            }
            .labelStyle(.iconOnly)
            .controlSize(.small)
            GeometryReader { geometry in
                let width = geometry.size.width
                let visible = profile.duration / zoom
                Canvas { context, size in
                    for span in profile.spans where span.depth < Self.depthLimit && span.end > start && span.start < start + visible {
                        let x = (span.start - start) / visible * width
                        let rect = CGRect(x: x, y: CGFloat(span.depth) * Self.rowHeight, width: max((span.end - span.start) / visible * width - 1, 1), height: Self.rowHeight - 1)
                        let color = Color(nsColor: Self.color(for: span.entry.url))
                        context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(span == selected ? color : color.opacity(0.75)))
                        // The name starts where the call shows, so a call that began before the view keeps its name.
                        let shown = rect.intersection(CGRect(origin: .zero, size: size))
                        if shown.width > 30 {
                            var label = context
                            label.clip(to: Path(shown.insetBy(dx: 3, dy: 0)))
                            label.draw(Text(span.entry.function).font(.system(size: 10)).foregroundStyle(.white), at: CGPoint(x: shown.minX + 3, y: shown.midY), anchor: .leading)
                        }
                    }
                }
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { drag in
                            let from = draggedFrom ?? start
                            draggedFrom = from
                            start = clamped(from - drag.translation.width / width * visible, visible: visible)
                        }
                        .onEnded { _ in draggedFrom = nil }
                )
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { pinch in
                            let from = pinchedFrom ?? zoom
                            pinchedFrom = from
                            setZoom(from * pinch.magnification, about: pinch.startAnchor.x)
                        }
                        .onEnded { _ in pinchedFrom = nil }
                )
                .onTapGesture(count: 2) { point in
                    if let span = span(at: point, width: width) {
                        open(span.entry)
                    }
                }
                .onTapGesture { point in
                    selected = span(at: point, width: width)
                }
            }
            .frame(height: CGFloat(depth) * Self.rowHeight)
            HStack {
                Text(PageTimings.text(start, .milliseconds))
                Spacer()
                Text(PageTimings.text(start + profile.duration / zoom, .milliseconds))
            }
            .font(.system(size: 10))
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
        .onAppear(perform: fit)
    }

    /// Shows the stretch where script ran, with a little room either side, as a recording is mostly waiting.
    private func fit() {
        guard let first = profile.spans.map(\.start).min(), let last = profile.spans.map(\.end).max(), profile.duration > 0 else { return }
        let room = (last - first) * 0.05
        zoom = min(max(profile.duration / max(last - first + room * 2, 0.001), Self.zooms.lowerBound), Self.zooms.upperBound)
        start = clamped(first - room, visible: profile.duration / zoom)
    }

    private func span(at point: CGPoint, width: CGFloat) -> CPUProfile.Span? {
        let visible = profile.duration / zoom
        let time = start + point.x / width * visible
        let depth = Int(point.y / Self.rowHeight)
        return profile.spans.first { $0.depth == depth && $0.start <= time && time <= $0.end }
    }

    /// Zooms about the middle of what shows.
    private func zoom(by factor: Double) {
        setZoom(zoom * factor)
    }

    /// Zooms keeping the moment at `anchor` (a share of the chart's width) where it is: the middle for the buttons,
    /// where the pinch began for a pinch.
    private func setZoom(_ new: Double, about anchor: Double = 0.5) {
        let held = start + profile.duration / zoom * anchor
        zoom = min(max(new, Self.zooms.lowerBound), Self.zooms.upperBound)
        let visible = profile.duration / zoom
        start = clamped(held - visible * anchor, visible: visible)
    }

    private func clamped(_ value: Double, visible: Double) -> Double {
        min(max(value, 0), max(profile.duration - visible, 0))
    }

    /// The same colour for every call from the same script, as browsers' flame charts give.
    private static func color(for url: String) -> NSColor {
        colors[url.unicodeScalars.reduce(0) { ($0 &+ Int($1.value)) % colors.count }]
    }
}
