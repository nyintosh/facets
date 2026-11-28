import Foundation

// Checks the debugger's data in Facets/Debugger.swift. Run tools/check-debugger.sh.
@main
struct DebuggerCheck {
    static func main() {
        let script = SourceScript(["scriptId": "12", "url": "https://shop.test/js/cart.js?v=2"])
        check(script?.name == "cart.js" && script?.host == "shop.test", "a script is named by its file")
        check(SourceScript(["scriptId": "13", "url": ""]) == nil && SourceScript(["scriptId": "14", "url": "user-script:1"]) == nil, "code with no file isn't listed")

        let pause = Pause([
            "reason": "breakpoint",
            "callFrames": [
                ["callFrameId": "f0", "functionName": "addItem", "location": ["scriptId": "12", "lineNumber": 41.0, "columnNumber": 4.0], "scopeChain": [
                    ["type": "local", "object": ["objectId": "o1"]], ["type": "global", "object": ["objectId": "o2"]],
                ]],
                ["callFrameId": "f1", "functionName": "", "location": ["scriptId": "12", "lineNumber": 90.0], "scopeChain": []],
            ],
        ])
        check(pause?.reason == "breakpoint" && pause?.frames.map(\.function) == ["addItem", "(anonymous)"], "the call stack, innermost first; a nameless function says so")
        check(pause?.frames[0].line == 41 && pause?.frames[0].column == 4 && pause?.frames[1].column == 0 && pause?.frames[0].scopes == [.init(kind: "local", objectID: "o1"), .init(kind: "global", objectID: "o2")], "a frame has its line and scopes")
        check(Pause(["reason": "other", "callFrames": []]) == nil, "a pause needs a call stack")
        func cause(_ reason: String, chromium: Bool) -> Pause.Cause? {
            var stop = pause
            stop?.reason = reason
            return stop?.cause(chromium: chromium)
        }
        check(cause("other", chromium: true) == .breakpoint && cause("step", chromium: true) == .step && cause("ambiguous", chromium: true) == .breakpoint, "Chromium says \"other\" for a breakpoint and \"step\" for a step")
        check(cause("Breakpoint", chromium: false) == .breakpoint && cause("other", chromium: false) == .step, "WebKit says \"Breakpoint\" for a breakpoint and \"other\" for a step")
        check(cause("exception", chromium: true) == .error && cause("exception", chromium: false) == .error && cause("promiseRejection", chromium: true) == .error, "an error stops both alike")
        check(cause("debugCommand", chromium: true) == .debuggerStatement && cause("DebuggerStatement", chromium: false) == .debuggerStatement && cause("PauseOnNextStatement", chromium: false) == .other, "a debugger statement has its own words; other stops have none")

        // Chromium names the list `result`; WebKit names it `properties`.
        let chromium = ScopeVariable.variables(["result": [
            ["name": "count", "value": ["type": "number", "value": 3.0, "description": "3"]],
            ["name": "label", "value": ["type": "string", "value": "Cart"]],
            ["name": "item", "value": ["type": "object", "className": "Object", "description": "Object"]],
            ["name": "nothing", "value": ["type": "undefined"]],
            ["name": "getter"],
        ]])
        check(chromium.map { "\($0.name)=\($0.value)" } == ["count=3", "label=\"Cart\"", "item=Object", "nothing=undefined"], "variables show as one line each")
        check(ScopeVariable.variables(["properties": [["name": "ok", "value": ["type": "boolean", "value": true]]]]).first?.value == "true", "WebKit's list is read too")
        // The outline: sites, their folders, the files; folders before files, each by name.
        let outline = SourceNode.outline([
            ["scriptId": "1", "url": "https://shop.test/js/vendor/zepto.js"],
            ["scriptId": "2", "url": "https://shop.test/js/app.js?v=3"],
            ["scriptId": "3", "url": "https://shop.test/main.js"],
            ["scriptId": "4", "url": "http://localhost:5173/src/App.tsx"],
            ["scriptId": "5", "url": "https://shop.test/js/app.js?v=3"],
            ["scriptId": "6", "url": "https://shop.test/"],
        ].compactMap(SourceScript.init))
        check(outline.map(\.name) == ["localhost:5173", "shop.test"], "one row for each site, a local server with its port")
        let shop = outline[1]
        check(shop.children.map(\.name) == ["js", "(index)", "main.js"] && shop.children[0].script == nil, "folders come before files; the page's own scripts are its index")
        check(shop.children[0].children.map(\.name) == ["vendor", "app.js", "app.js"], "a folder holds its folders, then its files; a file loaded twice shows twice")
        check(shop.children[0].children[0].children.first?.script?.id == "1" && outline[0].children[0].children[0].name == "App.tsx", "files sit in their folders")
        check(Set(shop.children[0].children.map(\.id)).count == 3, "every row has its own id")
        check(outline[0].children.map(\.name) == ["src"], "a site keeps its own row, whatever it holds")
        let deep = SourceNode.outline([["scriptId": "7", "url": "https://cdn.test/a/b/c/x.js"], ["scriptId": "8", "url": "https://cdn.test/a/b/c/d/y.js"]].compactMap(SourceScript.init))
        check(deep[0].children.map(\.name) == ["a/b/c"] && deep[0].children[0].children.map(\.name) == ["d", "x.js"], "folders that hold only one folder show as one row")
        check(Breakpoint(url: "a.js", line: 3) != Breakpoint(url: "a.js", line: 3, condition: "i > 5"), "a condition makes a different breakpoint")
        check(ScopeVariable.text(of: ["type": "number", "value": 7.0, "description": "7"]) == "7" && ScopeVariable.text(of: ["type": "string", "value": "hi"]) == "\"hi\"", "a value reads as one line")
        print("Debugger checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
