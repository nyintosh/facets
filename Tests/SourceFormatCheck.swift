import Foundation

// Checks the script text in Facets/SourceFormat.swift. Run tools/check-source.sh.
@main
struct SourceFormatCheck {
    static func text(_ source: SourceText) -> [String] {
        source.lines.map { $0.pieces.map(\.text).joined() }
    }

    static func main() {
        // As written: lines, colours, and a comment that runs over lines.
        let written = SourceText("const a = 'x'; // note\n/* two\n lines */ return /ab+c/gi.test(s) / 2;", tidied: false)
        check(text(written) == ["const a = 'x'; // note", "/* two", " lines */ return /ab+c/gi.test(s) / 2;"], "as written, the text is unchanged")
        check(written.lines[0].pieces.first == .init(text: "const", kind: .keyword) && written.lines[0].pieces.contains(.init(text: "'x'", kind: .string)), "keywords and strings are told apart")
        check(written.lines[0].pieces.last?.kind == .comment && written.lines[1].pieces.first?.kind == .comment && written.lines[2].pieces.first?.kind == .comment, "a comment keeps its colour over lines")
        check(written.lines[2].pieces.contains(.init(text: "/ab+c/gi", kind: .regex)) && written.lines[2].pieces.filter { $0.text == "/" }.count == 1, "a pattern is one piece; a division is not a pattern")
        check(written.lines[2].line == 2 && written.lines[2].column == 0, "each line knows its place in the file")

        // Tidied: one statement to a line, blocks indented, the pieces themselves untouched.
        let minified = "function add(a,b){if(a){return a+b}else{return b}}for(let i=0;i<3;i++){add(i,'}{;')}var o={x:1,y:[1,2]};var e={};"
        let tidy = SourceText(minified, tidied: true)
        check(text(tidy) == [
            "function add(a, b) {",
            "  if(a) {",
            "    return a + b",
            "  } else {",
            "    return b",
            "  }",
            "}",
            "for(let i = 0; i < 3; i++) {",
            "  add(i, '}{;')",
            "}",
            "var o = {",
            "  x: 1,",
            "  y: [1, 2]",
            "};",
            "var e = {};",
        ], "minified code becomes one statement to a line")
        check(text(tidy).joined().filter { !$0.isWhitespace } == minified.filter { !$0.isWhitespace }, "tidying changes nothing but spaces and line breaks")

        // Each tidied line knows where it starts in the file, and a place in the file finds its tidied line.
        let returnA = tidy.lines[2]
        check(returnA.line == 0 && returnA.column == minified.distance(from: minified.startIndex, to: minified.range(of: "return a+b")!.lowerBound), "a tidied line starts at its first piece's place")
        check(tidy.shownLine(forLine: 0, column: returnA.column + 3) == 2 && tidy.shownLine(forLine: 0, column: 0) == 0, "a place in the file finds the line that holds it")

        let template = SourceText("let t=`a${b?`x${c}`:'}'}z`;let u=1;", tidied: true)
        check(text(template) == ["let t = `a${b?`x${c}`:'}'}z`;", "let u = 1;"], "a template is one piece, whatever it holds")
        let operators = SourceText("x=-1;y=a?b:c;z=a===b&&!c||d>>>2;k=i++ +-j;f=(a,b)=>a**b;o={n:a?1:2};", tidied: true)
        check(text(operators) == ["x = -1;", "y = a ? b : c;", "z = a === b && !c || d >>> 2;", "k = i++ + -j;", "f = (a, b) => a ** b;", "o = {", "  n: a ? 1 : 2", "};"], "operators between two values are set off; a sign and a choice are told from them")
        let commented = SourceText("a();// why\nb();", tidied: true)
        check(text(commented) == ["a();", "// why", "b();"], "a line comment ends its line")

        let css = SourceText("body{margin:0;font:16px/1.4 system-ui}a:hover,li>a{color:#c00}@media (max-width:600px){h1{font-size:2em}}", tidied: true, styles: true)
        check(text(css) == ["body {", "  margin: 0;", "  font: 16px/1.4 system-ui", "}", "a:hover, li>a {", "  color: #c00", "}", "@media (max-width:600px) {", "  h1 {", "    font-size: 2em", "  }", "}"], "styles keep their words and values whole, and a selector's colon")
        check(SourceText.looksMinified(String(repeating: "var a=1;", count: 200)) && !SourceText.looksMinified("function a() {\n  return 1\n}\n"), "long lines read as minified")
        print("Source format checks passed.")
    }

    static func check(_ condition: Bool, _ what: String) {
        guard condition else { fatalError("Failed: \(what)") }
    }
}
