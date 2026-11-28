import SwiftUI

/// The Application tab: what one device's page keeps in the browser. Local and session storage can be changed, and
/// anything removed.
struct ApplicationView: View {
    @Environment(Facets.self) private var facets
    let pane: Pane
    let filter: String

    @State private var section = Section.localStorage
    @State private var items: [StorageItem] = []
    @State private var cookies: [SiteCookie] = []
    @State private var selection: Set<String> = []
    /// Counts reloads of what's shown, after a change or Refresh.
    @State private var refreshes = 0

    enum Section: String, CaseIterable, Identifiable {
        case localStorage = "Local Storage"
        case sessionStorage = "Session Storage"
        case cookies = "Cookies"

        var id: Self { self }

        var area: StorageItem.Area? {
            switch self {
            case .localStorage: .local
            case .sessionStorage: .session
            case .cookies: nil
            }
        }
    }

    private static let sidebarWidth: CGFloat = 170

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(Section.allCases, selection: Binding { section } set: { section = $0 ?? section }) { section in
                    Text(section.rawValue).tag(section)
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                Divider()
                HStack {
                    Button("Refresh", systemImage: "arrow.clockwise") { refreshes += 1 }
                        .help("Refresh")
                    Spacer()
                    Button("Remove All", systemImage: "trash", action: removeAll)
                        .help("Remove All \(section.rawValue)")
                        .disabled(section == .cookies ? cookies.isEmpty : items.isEmpty)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(.horizontal, ToolsDock.inset)
                .padding(.vertical, 6)
            }
            .frame(width: Self.sidebarWidth)
            Divider()
            Group {
                if section == .cookies {
                    cookieTable
                } else {
                    storageTable
                }
            }
            .controlSize(.small)
            .onDeleteCommand(perform: removeSelected)
        }
        // Read when the tab or the section shows, when the page changes, and after each change here.
        .task(id: "\(pane.id) \(section) \(refreshes) \(facets.url?.absoluteString ?? "") \(facets.loadProgress[pane.id] == nil)") { load() }
    }

    private var storageTable: some View {
        let shown = items.filter { filter.isEmpty || $0.key.localizedCaseInsensitiveContains(filter) || $0.value.localizedCaseInsensitiveContains(filter) }
        return Table(shown, selection: $selection) {
            TableColumn("Key") { item in
                Text(item.key)
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
            .width(min: 120, ideal: 240)
            TableColumn("Value") { item in
                StorageValue(value: item.value) { value in
                    write(key: item.key, value: value)
                }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                Button("Remove", role: .destructive) { remove(ids) }
            }
        }
        .overlay {
            if shown.isEmpty {
                empty
            }
        }
    }

    private var cookieTable: some View {
        let shown = cookies.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) || $0.value.localizedCaseInsensitiveContains(filter) || $0.domain.localizedCaseInsensitiveContains(filter) }
        return Table(shown, selection: $selection) {
            TableColumn("Name") { Text($0.name).lineLimit(1).textSelection(.enabled) }
                .width(min: 100, ideal: 160)
            TableColumn("Value") { Text($0.value).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                .width(min: 120, ideal: 260)
            TableColumn("Domain") { Text($0.domain).lineLimit(1).foregroundStyle(.secondary) }
                .width(min: 100, ideal: 150)
            TableColumn("Path") { Text($0.path).lineLimit(1).foregroundStyle(.secondary) }
                .width(60)
            TableColumn("Expires") { cookie in
                Text(cookie.expires.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Session")
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            .width(min: 110, ideal: 150)
            TableColumn("Flags") { cookie in
                Text([cookie.httpOnly ? "HttpOnly" : nil, cookie.secure ? "Secure" : nil, cookie.sameSite.isEmpty ? nil : "SameSite=\(cookie.sameSite)"].compactMap { $0 }.joined(separator: ", "))
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 190)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                Button("Remove", role: .destructive) { remove(ids) }
            }
        }
        .overlay {
            if shown.isEmpty {
                empty
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView("No \(section.rawValue)", systemImage: "tray", description: Text(facets.url == nil ? "Open a page to see what it keeps." : "\(pane.device)’s page keeps nothing here."))
    }

    private func load() {
        selection = []
        if let area = section.area {
            facets.evaluate(StorageItem.script(reading: area), in: pane.id) { items = StorageItem.items($0) }
        } else {
            facets.cookies(in: pane.id) { cookies = $0 }
        }
    }

    private func write(key: String?, value: String?) {
        guard let area = section.area else { return }
        facets.evaluate(StorageItem.script(writing: area, key: key, value: value), in: pane.id) { _ in refreshes += 1 }
    }

    private func removeSelected() {
        remove(selection)
    }

    private func remove(_ ids: Set<String>) {
        if section.area != nil {
            ids.forEach { write(key: $0, value: nil) }
        } else {
            for cookie in cookies where ids.contains(cookie.id) {
                facets.removeCookie(cookie, in: pane.id) { refreshes += 1 }
            }
        }
    }

    private func removeAll() {
        if section.area != nil {
            write(key: nil, value: nil)
        } else {
            remove(Set(cookies.map(\.id)))
        }
    }
}

/// A storage entry's value. A double-click edits it; Return saves it to the page, Esc leaves it.
private struct StorageValue: View {
    let value: String
    let save: (String) -> Void

    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        if let draft {
            TextField("Value", text: Binding { draft } set: { self.draft = $0 })
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit {
                    save(draft)
                    self.draft = nil
                }
                .onExitCommand { self.draft = nil }
                .onChange(of: focused) {
                    if !focused {
                        self.draft = nil
                    }
                }
        } else {
            Text(value)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture(count: 2) {
                    draft = value
                    focused = true
                }
                .help("Double-click to change")
        }
    }
}
