import Foundation

/// A cookie a page's site has set, as the engine's inspector reports it.
struct SiteCookie: Identifiable, Equatable {
    var name: String
    var value: String
    var domain: String
    var path: String
    /// Nil for a cookie that goes when the browser closes.
    var expires: Date?
    var httpOnly: Bool
    var secure: Bool
    var sameSite: String

    var id: String { "\(domain) \(path) \(name)" }

    /// From the result of Chromium's `Network.getCookies` or WebKit's `Page.getCookies`. The two differ in the expiry:
    /// Chromium counts seconds and marks a session cookie with -1; WebKit counts milliseconds and has a session flag.
    static func cookies(_ result: [String: Any]?, milliseconds: Bool) -> [SiteCookie] {
        (result?["cookies"] as? [[String: Any]] ?? []).compactMap { cookie in
            guard let name = cookie["name"] as? String else { return nil }
            let stamp = cookie["expires"] as? Double ?? -1
            let session = cookie["session"] as? Bool == true || stamp <= 0
            return SiteCookie(
                name: name,
                value: cookie["value"] as? String ?? "",
                domain: cookie["domain"] as? String ?? "",
                path: cookie["path"] as? String ?? "/",
                expires: session ? nil : Date(timeIntervalSince1970: milliseconds ? stamp / 1000 : stamp),
                httpOnly: cookie["httpOnly"] as? Bool ?? false,
                secure: cookie["secure"] as? Bool ?? false,
                sameSite: cookie["sameSite"] as? String ?? ""
            )
        }
        .sorted { ($0.domain, $0.name) < ($1.domain, $1.name) }
    }
}

/// One entry of a page's local or session storage.
struct StorageItem: Identifiable, Equatable {
    var key: String
    var value: String
    /// The value was too long to read whole, so what's here can't be saved back over it.
    var cut = false

    var id: String { key }

    /// The page's two storage areas.
    enum Area: String {
        case local = "localStorage"
        case session = "sessionStorage"
    }

    /// JavaScript that gives an area's entries as JSON text: a list of key and value pairs.
    static func script(reading area: Area) -> String {
        "JSON.stringify(Object.entries(\(area.rawValue)))"
    }

    /// From that JSON text.
    static func items(_ json: Any?) -> [StorageItem] {
        guard let text = json as? String, let pairs = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String]] else { return [] }
        return pairs.filter { $0.count == 2 }.map { StorageItem(key: $0[0], value: $0[1]) }.sorted { $0.key < $1.key }
    }

    /// JavaScript that sets an entry, removes one (a nil value), or empties the area (a nil key).
    static func script(writing area: Area, key: String?, value: String?) -> String {
        guard let key else { return "\(area.rawValue).clear()" }
        guard let value else { return "\(area.rawValue).removeItem(\(quoted(key)))" }
        return "\(area.rawValue).setItem(\(quoted(key)), \(quoted(value)))"
    }

    /// Text as a JavaScript string, safe to put in a script.
    static func quoted(_ text: String) -> String {
        (try? JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}

/// One object store of a page's IndexedDB databases, with its first entries.
struct IndexedStore: Identifiable, Equatable {
    var database: String
    var name: String
    /// How many entries the store holds; `items` has the first of them.
    var count: Int
    /// Each entry's key and value as JSON text, the value cut where it runs long.
    var items: [StorageItem]

    var id: String { "\(database) \(name)" }

    /// How many entries of a store are read, and how much of each value.
    static let limit = 200
    static let valueLimit = 2_000

    /// JavaScript, an expression for a promise of JSON text: every store of every database, read without changing any.
    static let script = """
    (async () => {
      const wait = request => new Promise((done, fail) => { request.onsuccess = () => done(request.result); request.onerror = () => fail(request.error); });
      const stores = [];
      for (const info of indexedDB.databases ? await indexedDB.databases() : []) {
        const database = await wait(indexedDB.open(info.name));
        for (const name of database.objectStoreNames) {
          const store = database.transaction(name, 'readonly').objectStore(name);
          const count = await wait(store.count());
          const rows = await new Promise(done => {
            const rows = [];
            const cursor = store.openCursor();
            cursor.onerror = () => done(rows);
            cursor.onsuccess = () => {
              const at = cursor.result;
              if (!at || rows.length >= \(limit)) return done(rows);
              let value;
              try { value = JSON.stringify(at.value); } catch (error) { value = String(at.value); }
              value = value || String(at.value);
              rows.push([JSON.stringify(at.key), value.slice(0, \(valueLimit)), value.length > \(valueLimit)]);
              at.continue();
            };
          });
          stores.push({ database: info.name, name, count, rows });
        }
        database.close();
      }
      return JSON.stringify(stores);
    })()
    """

    /// What a change to this store does: sets an entry, removes one, or empties the store.
    enum Change {
        /// The key and the value as JSON text, as the entries are read. A store that takes its keys from its values
        /// ignores the key.
        case put(key: String, value: String)
        case remove(key: String)
        case clear
    }

    /// JavaScript, an expression for a promise of "" when the change was made, or of why it wasn't.
    func script(_ change: Change) -> String {
        let request: String
        switch change {
        case .put(let key, let value):
            request = "store.keyPath === null && !store.autoIncrement ? store.put(JSON.parse(\(StorageItem.quoted(value))), JSON.parse(\(StorageItem.quoted(key)))) : store.put(JSON.parse(\(StorageItem.quoted(value))))"
        case .remove(let key):
            request = "store.delete(JSON.parse(\(StorageItem.quoted(key))))"
        case .clear:
            request = "store.clear()"
        }
        return """
        (async () => {
          try {
            const wait = request => new Promise((done, fail) => { request.onsuccess = () => done(request.result); request.onerror = () => fail(request.error); });
            const database = await wait(indexedDB.open(\(StorageItem.quoted(database))));
            const store = database.transaction(\(StorageItem.quoted(name)), 'readwrite').objectStore(\(StorageItem.quoted(name)));
            await wait(\(request));
            database.close();
            return '';
          } catch (error) { return String(error && error.message || error); }
        })()
        """
    }

    /// From that JSON text.
    static func stores(json: Any?) -> [IndexedStore] {
        guard let text = json as? String, let stores = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]] else { return [] }
        return stores.compactMap { store in
            guard let database = store["database"] as? String, let name = store["name"] as? String else { return nil }
            let rows = (store["rows"] as? [[Any]] ?? []).compactMap { row -> StorageItem? in
                guard row.count == 3, let key = row[0] as? String, let value = row[1] as? String else { return nil }
                return StorageItem(key: key, value: value, cut: row[2] as? Bool ?? false)
            }
            return IndexedStore(database: database, name: name, count: (store["count"] as? NSNumber)?.intValue ?? rows.count, items: rows)
        }
    }
}
