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

    /// The pages to offer for text typed in the address field, each once: those whose address starts with the text
    /// first, then the most visited, then the newest.
    func suggestions(for text: String, limit: Int = 6) -> [Visit] {
        let typed = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !typed.isEmpty else { return [] }
        var pages: [URL: (visit: Visit, count: Int)] = [:]
        for visit in search(typed) {
            // Newest first, so the first visit seen for a page is the one kept.
            pages[visit.url] = (pages[visit.url]?.visit ?? visit, (pages[visit.url]?.count ?? 0) + 1)
        }
        let ranked = pages.values.sorted { a, b in
            let aStarts = Self.typedForm(a.visit.url).lowercased().hasPrefix(typed)
            let bStarts = Self.typedForm(b.visit.url).lowercased().hasPrefix(typed)
            if aStarts != bStarts { return aStarts }
            if a.count != b.count { return a.count > b.count }
            return a.visit.date > b.visit.date
        }
        return ranked.prefix(limit).map(\.visit)
    }

    /// What the address field completes the typed text to: the top suggestion's site when its address starts with the
    /// text, or its whole address once the text is past the site's name.
    func completion(for text: String) -> String? {
        guard !text.isEmpty, !text.contains(where: \.isWhitespace), let top = suggestions(for: text, limit: 1).first else { return nil }
        let form = Self.typedForm(top.url)
        guard form.lowercased().hasPrefix(text.lowercased()), form.count > text.count else { return nil }
        let site = String(form.prefix { $0 != "/" })
        // The whole site typed is what was meant; a page under it completes only once the text goes past it.
        guard text.count != site.count else { return nil }
        return text.count < site.count ? site : form
    }

    /// An address as it's typed: without its scheme, a leading "www." or a lone trailing slash.
    static func typedForm(_ url: URL) -> String {
        var form = url.absoluteString
        if let scheme = url.scheme, form.hasPrefix("\(scheme)://") {
            form.removeFirst(scheme.count + 3)
        }
        if form.hasPrefix("www.") {
            form.removeFirst(4)
        }
        if form.hasSuffix("/"), form.firstIndex(of: "/") == form.index(before: form.endIndex) {
            form.removeLast()
        }
        return form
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
