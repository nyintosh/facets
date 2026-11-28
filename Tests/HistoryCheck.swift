import Foundation

// Checks the history in Facets/History.swift. Run tools/check-history.sh.
@main
struct HistoryCheck {
    static func main() {
        let history = History(file: nil)
        let a = URL(string: "https://example.com/")!
        let b = URL(string: "https://swift.org/documentation")!
        let day: TimeInterval = 86_400
        let noon = Calendar.current.startOfDay(for: .now).addingTimeInterval(day / 2)

        history.visited(a, at: noon.addingTimeInterval(-day))
        history.visited(a, at: noon.addingTimeInterval(-day + 5))
        check(history.visits.count == 1, "opening the newest page again adds nothing")
        history.visited(URL(string: "about:blank")!)
        check(history.visits.count == 1, "about pages aren't recorded")

        history.titled(a, "Example Domain")
        history.visited(b, at: noon.addingTimeInterval(-60))
        history.visited(a, at: noon)
        check(history.visits.map(\.url) == [a, b, a], "newest first")
        check(history.visits[0].title == "Example Domain", "a page seen before keeps its title")

        check(history.search("EXAMPLE domain").count == 2, "search matches every word, in title or address")
        check(history.search("swift doc").map(\.url) == [b], "search matches the address")
        check(history.search("nothing").isEmpty, "search finds nothing for other text")

        history.visited(b, at: noon.addingTimeInterval(60))
        let days = History.days(history.visits)
        check(days.count == 2, "two days")
        check(days[0].visits.map(\.url) == [b, a], "each page once per day, at its newest visit")
        check(days[1].visits.map(\.url) == [a], "yesterday's visit stays under yesterday")

        history.clear(since: noon.addingTimeInterval(-3600))
        check(history.visits.map(\.url) == [a], "clearing since a time keeps older visits")
        history.remove([history.visits[0].id])
        check(history.visits.isEmpty, "removing a visit")
        print("History checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
