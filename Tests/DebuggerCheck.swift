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
        print("Debugger checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
