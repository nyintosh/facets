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

        // Suggestions: a (twice) and b (twice) so far; c is visited once, most recently.
        let c = URL(string: "http://localhost:3000/swift")!
        history.visited(c, at: noon.addingTimeInterval(120))
        history.visited(b, at: noon.addingTimeInterval(180))
        check(History.typedForm(a) == "example.com", "typed form drops the scheme and a lone slash")
        check(History.typedForm(b) == "swift.org/documentation", "typed form keeps the path")
        check(history.suggestions(for: "swift").map(\.url) == [b, c], "addresses that start with the text come first")
        check(history.suggestions(for: "exam").map(\.url) == [a], "each page is suggested once")
        check(history.suggestions(for: " ").isEmpty, "no suggestions for no text")
        check(history.completion(for: "Sw") == "swift.org", "completes to the site")
        check(history.completion(for: "swift.org/d") == "swift.org/documentation", "completes the path once past the site")
        check(history.completion(for: "swift.org") == nil, "the whole site typed isn't completed to a page under it")
        check(history.completion(for: "local") == "localhost:3000", "a local server completes with its port")
        check(history.completion(for: "doc") == nil, "no completion when the address doesn't start with the text")
        check(history.completion(for: "example.com") == nil, "nothing to complete when it's all typed")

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
