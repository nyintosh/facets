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
    @State private var profiles: [Pane.ID: CPUProfile] = [:]
    @State private var timelines: [Pane.ID: PageTimeline] = [:]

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
                            Text(pane.device)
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
                    ForEach(panes.filter { profiles[$0.id] != nil || timelines[$0.id] != nil }) { pane in
                        VStack(alignment: .leading, spacing: 10) {
                            if let timeline = timelines[pane.id] {
                                self.timeline(timeline, of: pane)
                            }
                            if let profile = profiles[pane.id] {
                                self.profile(profile, of: pane)
                            }
                        }
                    }
                }
                .padding(ToolsDock.inset + 4)
                .frame(maxWidth: .infinity, alignment: .leading)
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
                facets.stopRecording(pane.id) { profiles[pane.id] = $0 } timeline: { timelines[pane.id] = $0 }
            }
        } else {
            profiles = [:]
            timelines = [:]
            panes.forEach { facets.startRecording($0.id) }
        }
    }

    private static let timelineWidth: CGFloat = 320

    /// A device's timeline: one bar split by where the time went, the amounts under it, and its frames.
    private func timeline(_ timeline: PageTimeline, of pane: Pane) -> some View {
        let shown = PageTimeline.Work.allCases.filter { (timeline.time[$0] ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(pane.device): \(PageTimings.text(timeline.total, .milliseconds)) of work")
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
            Text("\(pane.device): \(PageTimings.text(profile.total, .milliseconds)) of script")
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
