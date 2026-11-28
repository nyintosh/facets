import SwiftUI

/// The History window (⌘Y), like Safari's: every page by day, with search. Return or a double-click opens a page in
/// the panes; Delete forgets the selected ones.
struct HistoryView: View {
    static let windowID = "history"

    @Environment(Facets.self) private var facets
    @Environment(\.openWindow) private var openWindow
    @State private var selection: Set<Visit.ID> = []
    @State private var search = ""
    @State private var clearing = false

    var body: some View {
        let history = facets.history
        let days = History.days(history.search(search))
        Table(of: Visit.self, selection: $selection) {
            TableColumn("Website") { visit in
                HStack(spacing: 6) {
                    SiteIcon(favicons: facets.favicons, url: visit.url)
                    Text(visit.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            TableColumn("Address") { visit in
                Text(visit.url.absoluteString)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
            }
            TableColumn("Time") { visit in
                Text(visit.date, format: .dateTime.hour().minute())
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(72)
        } rows: {
            ForEach(days, id: \.day) { day in
                Section(Self.name(of: day.day)) {
                    ForEach(day.visits) { TableRow($0) }
                }
            }
        }
        .contextMenu(forSelectionType: Visit.ID.self) { ids in
            if let visit = history.visits.first(where: { ids.contains($0.id) }), ids.count == 1 {
                Button("Open") { open(visit) }
                Button("Copy Address") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(visit.url.absoluteString, forType: .string)
                }
                Divider()
            }
            if !ids.isEmpty {
                Button("Delete", role: .destructive) { history.remove(ids) }
            }
        } primaryAction: { ids in
            if let visit = history.visits.first(where: { ids.contains($0.id) }) {
                open(visit)
            }
        }
        .onDeleteCommand {
            history.remove(selection)
            selection = []
        }
        .overlay {
            if days.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView("No History", systemImage: "clock", description: Text("Pages you open show here."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .searchable(text: $search, prompt: "Search History")
        .toolbar {
            Button("Clear History…") { clearing = true }
                .disabled(history.visits.isEmpty)
        }
        .sheet(isPresented: $clearing) { ClearHistorySheet() }
    }

    private func open(_ visit: Visit) {
        facets.url = visit.url
        openWindow(id: FacetsApp.windowID)
    }

    /// Today, Yesterday, then the day in full.
    static func name(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

/// The History menu's pages, like Safari's: today's, then a submenu for each of the days before, and Clear History.
struct HistoryMenuItems: View {
    let facets: Facets
    @Environment(\.openWindow) private var openWindow

    private static let todayLimit = 20
    private static let earlierDays = 6
    private static let nameLimit = 60

    var body: some View {
        let days = History.days(facets.history.visits)
        Button("Show All History") { openWindow(id: HistoryView.windowID) }
            .keyboardShortcut("y")
        Divider()
        if let today = days.first, Calendar.current.isDateInToday(today.day) {
            ForEach(today.visits.prefix(Self.todayLimit)) { item($0) }
        }
        ForEach(days.filter { !Calendar.current.isDateInToday($0.day) }.prefix(Self.earlierDays), id: \.day) { day in
            Menu(HistoryView.name(of: day.day)) {
                ForEach(day.visits) { item($0) }
            }
        }
        Divider()
        Button("Clear History…") {
            openWindow(id: FacetsApp.windowID)
            facets.clearHistoryRequests += 1
        }
            .disabled(facets.history.visits.isEmpty)
    }

    private func item(_ visit: Visit) -> some View {
        Button {
            facets.url = visit.url
            openWindow(id: FacetsApp.windowID)
        } label: {
            let name = visit.name.count > Self.nameLimit ? visit.name.prefix(Self.nameLimit) + "…" : visit.name
            if let icon = facets.favicons.icon(for: visit.url) {
                Label { Text(name) } icon: { Image(nsImage: icon) }
            } else {
                Label(name, systemImage: "globe")
            }
        }
    }
}

/// Asks how much history to clear, like Safari's Clear History.
struct ClearHistorySheet: View {
    @Environment(Facets.self) private var facets
    @Environment(\.dismiss) private var dismiss
    @State private var range = Range.lastHour

    enum Range: String, CaseIterable, Identifiable {
        case lastHour = "the last hour"
        case today = "today"
        case todayAndYesterday = "today and yesterday"
        case all = "all history"

        var id: Self { self }

        /// The time to clear from; nil clears everything.
        var start: Date? {
            let today = Calendar.current.startOfDay(for: .now)
            switch self {
            case .lastHour: return Date.now.addingTimeInterval(-3600)
            case .today: return today
            case .todayAndYesterday: return Calendar.current.date(byAdding: .day, value: -1, to: today)
            case .all: return nil
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Clear History")
                    .font(.headline)
                Text("The pages you opened in that time leave the History menu and the History window. Cookies and caches stay; Settings › Privacy removes those.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker("Clear", selection: $range) {
                ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Clear History") {
                    facets.history.clear(since: range.start)
                    // With all of the history gone, so are the icons kept for it.
                    if range == .all {
                        facets.favicons.removeAll()
                    }
                    dismiss()
                }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
