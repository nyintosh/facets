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
    @State private var stores: [IndexedStore] = []
    @State private var selection: Set<String> = []
    /// Counts reloads of what's shown, after a change or Refresh.
    @State private var refreshes = 0

    enum Section: Hashable {
        case localStorage, sessionStorage, cookies
        /// An IndexedDB object store, by its id.
        case store(String)

        var area: StorageItem.Area? {
            switch self {
            case .localStorage: .local
            case .sessionStorage: .session
            case .cookies, .store: nil
            }
        }
    }

    private static let fixed: [(Section, String)] = [(.localStorage, "Local Storage"), (.sessionStorage, "Session Storage"), (.cookies, "Cookies")]

    @AppStorage("applicationListWidth") private var listWidth = 170.0
    private static let listWidths = 120.0...480.0

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: Binding { section } set: { section = $0 ?? section }) {
                    ForEach(Self.fixed, id: \.0) { section, name in
                        Text(name).tag(section)
                    }
                    if !stores.isEmpty {
                        SwiftUI.Section("IndexedDB") {
                            ForEach(stores) { store in
                                Text("\(store.database) › \(store.name)")
                                    .lineLimit(1)
                                    .tag(Section.store(store.id))
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                Divider()
                HStack {
                    Button("Refresh", systemImage: "arrow.clockwise") { refreshes += 1 }
                        .help("Refresh")
                    Spacer()
                    // IndexedDB is read here, not changed.
                    if !isStore {
                        Button("Remove All", systemImage: "trash", action: removeAll)
                            .help("Remove All \(title)")
                            .disabled(section == .cookies ? cookies.isEmpty : items.isEmpty)
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(.horizontal, ToolsDock.inset)
                .padding(.vertical, 6)
            }
            .frame(width: listWidth)
            SideDivider(width: $listWidth, range: Self.listWidths, sideLeads: true) {
                SideDivider.width(fitting: Self.fixed.map(\.1) + stores.map { "\($0.database) › \($0.name)" })
            }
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
        let store = shownStore
        return Table(shown, selection: $selection) {
            TableColumn(store.map { $0.count > $0.items.count ? "Key (first \($0.items.count) of \($0.count))" : "Key" } ?? "Key") { item in
                Text(item.key)
                    .lineLimit(1)
                    .textSelection(.enabled)
            }
            .width(min: 120, ideal: 240)
            TableColumn("Value") { item in
                if store == nil {
                    StorageValue(value: item.value) { value in
                        write(key: item.key, value: value)
                    }
                } else {
                    Text(item.value)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty, store == nil {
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
        ContentUnavailableView("No \(title)", systemImage: "tray", description: Text(facets.url == nil ? "Open a page to see what it keeps." : "\(pane.device)’s page keeps nothing here."))
    }

    private var isStore: Bool {
        if case .store = section { return true }
        return false
    }

    private var shownStore: IndexedStore? {
        guard case .store(let id) = section else { return nil }
        return stores.first { $0.id == id }
    }

    private var title: String {
        Self.fixed.first { $0.0 == section }?.1 ?? shownStore.map { "Entries in \($0.name)" } ?? "Entries"
    }

    private func load() {
        selection = []
        // The stores are read each time, for the list at the side.
        facets.evaluateAsync(IndexedStore.script, in: pane.id) { result in
            stores = IndexedStore.stores(json: result)
            if case .store(let id) = section {
                if let store = stores.first(where: { $0.id == id }) {
                    items = store.items
                } else {
                    section = .localStorage
                }
            }
        }
        if let area = section.area {
            facets.evaluate(StorageItem.script(reading: area), in: pane.id) { items = StorageItem.items($0) }
        } else if section == .cookies {
            facets.cookies(in: pane.id) { cookies = $0 }
        } else {
            items = shownStore?.items ?? []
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
        guard !isStore else { return }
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
