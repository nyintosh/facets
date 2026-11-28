import Foundation
import Observation

/// One page opened at one time.
struct Visit: Identifiable, Codable, Hashable {
    var id = UUID()
    var url: URL
    var title: String?
    var date: Date

    /// What lists show for the page: its title, or its address until the title is known.
    var name: String {
        title ?? url.absoluteString
    }
}

/// The pages the window has shown, newest first, kept in a file so they come back on the next launch.
@Observable
final class History {
    private(set) var visits: [Visit]

    /// The oldest visits are forgotten past this many.
    static let limit = 10_000

    @ObservationIgnored private let file: URL?

    /// Without a file, the history lives only as long as this object (the checks use that).
    init(file: URL?) {
        self.file = file
        let saved = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Visit].self, from: $0) }
        visits = saved ?? []
    }

    /// Records a page; opening the page that's already the newest again (a reload, say) changes nothing.
    func visited(_ url: URL, at date: Date = .now) {
        guard url.scheme != "about", visits.first?.url != url else { return }
        // A page seen before is known by its title straight away.
        let title = visits.first { $0.url == url }?.title
        visits.insert(Visit(url: url, title: title, date: date), at: 0)
        if visits.count > Self.limit {
            visits.removeLast(visits.count - Self.limit)
        }
        save()
    }

    /// A page reported its title: every visit to it takes the title.
    func titled(_ url: URL, _ title: String) {
        guard !title.isEmpty, visits.contains(where: { $0.url == url && $0.title != title }) else { return }
        for index in visits.indices where visits[index].url == url {
            visits[index].title = title
        }
        save()
    }

    func remove(_ ids: Set<Visit.ID>) {
        visits.removeAll { ids.contains($0.id) }
        save()
    }

    /// Forgets the visits since a time; all of them when it's nil.
    func clear(since date: Date?) {
        visits.removeAll { visit in date.map { visit.date >= $0 } ?? true }
        save()
    }

    /// The visits whose title or address has every word of the text, newest first; all of them for empty text.
    func search(_ text: String) -> [Visit] {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return visits }
        return visits.filter { visit in
            let hay = "\(visit.title ?? "") \(visit.url.absoluteString)".lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    /// Visits grouped by day, newest day first, each page once per day at its newest visit.
    static func days(_ visits: [Visit], calendar: Calendar = .current) -> [(day: Date, visits: [Visit])] {
        var days: [(day: Date, visits: [Visit])] = []
        var seen: Set<URL> = []
        for visit in visits {
            let day = calendar.startOfDay(for: visit.date)
            if days.last?.day != day {
                days.append((day, []))
                seen = []
            }
            if seen.insert(visit.url).inserted {
                days[days.count - 1].visits.append(visit)
            }
        }
        return days
    }

    // ponytail: the whole file is rewritten on each change; move to SQLite if the limit grows past what that suits.
    private func save() {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(visits).write(to: file, options: .atomic)
    }
}
