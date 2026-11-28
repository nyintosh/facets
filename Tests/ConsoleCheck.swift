import Foundation

// Checks the console entries in Facets/Console.swift. Run tools/check-console.sh.
@main
struct ConsoleCheck {
    static func main() {
        let error = ConsoleEntry(level: .error, text: "boom", url: "https://shop.test/js/app.js?v=2", line: 11)
        check(error.source == "app.js:12", "a source names the file and the line counting from 1")
        check(ConsoleEntry(level: .log, text: "hi").source == nil, "no address, no source")

        var entries = ConsoleEntry.appending(error, to: [])
        entries = ConsoleEntry.appending(ConsoleEntry(level: .error, text: "boom", url: "https://shop.test/js/app.js?v=2", line: 11), to: entries)
        entries = ConsoleEntry.appending(ConsoleEntry(level: .error, text: "boom", url: "https://shop.test/js/app.js?v=2", line: 40), to: entries)
        check(entries.map(\.repeats) == [2, 1], "the same message from the same place is counted; from another line it's new")
        entries = ConsoleEntry.appending(ConsoleEntry(level: .input, text: "1+1"), to: entries)
        entries = ConsoleEntry.appending(ConsoleEntry(level: .input, text: "1+1"), to: entries)
        check(entries.count == 4, "what the person runs is never folded")

        var many: [ConsoleEntry] = []
        for index in 0..<(ConsoleEntry.limit + 5) {
            many = ConsoleEntry.appending(ConsoleEntry(level: .log, text: "\(index)"), to: many)
        }
        check(many.count == ConsoleEntry.limit && many.first?.text == "5", "the oldest go past the limit")
        check(ConsoleEntry.Level.filters.filter(\.shownAtFirst).flatMap(\.levels).count == 4, "Verbose starts hidden, the rest shown")
        print("Console checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
