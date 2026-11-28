import Foundation

// Checks the Application tab's data in Facets/Application.swift. Run tools/check-application.sh.
@main
struct ApplicationCheck {
    static func main() {
        // Chromium: seconds, -1 for a session cookie.
        let chromium = SiteCookie.cookies(["cookies": [
            ["name": "sid", "value": "abc", "domain": ".shop.test", "path": "/", "expires": -1.0, "httpOnly": true, "secure": true, "session": true, "sameSite": "Lax"],
            ["name": "theme", "value": "dark", "domain": "shop.test", "path": "/", "expires": 1_800_000_000.0, "httpOnly": false, "secure": false, "session": false],
        ]], milliseconds: false)
        check(chromium.map(\.name) == ["sid", "theme"], "cookies sort by domain, then name")
        check(chromium[0].expires == nil && chromium[0].httpOnly && chromium[0].sameSite == "Lax", "a session cookie has no expiry")
        check(chromium[1].expires == Date(timeIntervalSince1970: 1_800_000_000), "Chromium's expiry is in seconds")
        // WebKit: milliseconds.
        let webKit = SiteCookie.cookies(["cookies": [["name": "theme", "value": "dark", "domain": "shop.test", "path": "/", "expires": 1_800_000_000_000.0, "session": false, "httpOnly": false, "secure": false]]], milliseconds: true)
        check(webKit[0].expires == Date(timeIntervalSince1970: 1_800_000_000), "WebKit's expiry is in milliseconds")
        check(SiteCookie.cookies(nil, milliseconds: true).isEmpty, "no result, no cookies")

        check(StorageItem.items(#"[["b","2"],["a","{\"x\":1}"]]"#) == [StorageItem(key: "a", value: #"{"x":1}"#), StorageItem(key: "b", value: "2")], "storage entries sort by key")
        check(StorageItem.items(nil).isEmpty && StorageItem.items("not json").isEmpty, "bad text gives no entries")
        check(StorageItem.script(writing: .local, key: "a\"b", value: "1\n2") == #"localStorage.setItem("a\"b", "1\n2")"#, "keys and values are quoted for the script")
        check(StorageItem.script(writing: .session, key: "a", value: nil) == #"sessionStorage.removeItem("a")"# && StorageItem.script(writing: .session, key: nil, value: nil) == "sessionStorage.clear()", "remove and clear")
        let stores = IndexedStore.stores(json: #"[{"database":"shop","name":"cart","count":250,"rows":[["1","{\"sku\":\"A\"}",false],["2","{\"sku\":\"B\"}",true]]},{"database":"shop","name":"empty","count":0,"rows":[]}]"#)
        check(stores.map(\.id) == ["shop cart", "shop empty"] && stores[0].count == 250 && stores[0].items.count == 2, "stores come with their count and first entries")
        check(stores[0].items[0] == StorageItem(key: "1", value: #"{"sku":"A"}"#), "an entry's key and value are JSON text")
        check(IndexedStore.stores(json: nil).isEmpty, "no result, no stores")
        check(!stores[0].items[0].cut && stores[0].items[1].cut, "a value too long to read whole is marked")
        let put = stores[0].script(.put(key: "3", value: #"{"sku":"it's \"C\""}"#))
        check(put.contains(#"indexedDB.open("shop")"#) && put.contains(#"objectStore("cart")"#) && put.contains(#"JSON.parse("{\"sku\":\"it's \\\"C\\\"\"}")"#), "a change names its database and store, with the value quoted for the script")
        check(stores[0].script(.remove(key: "3")).contains(#"store.delete(JSON.parse("3"))"#) && stores[0].script(.clear).contains("store.clear()"), "remove and clear")
        print("Application checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
