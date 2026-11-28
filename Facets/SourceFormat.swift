import Foundation

/// A script's text as the Sources tab shows it: lines of coloured pieces, each line knowing where in the real file
/// it starts, so a breakpoint set on a tidied line lands in the right place and a stop shows on the right line.
nonisolated struct SourceText: Equatable, Sendable {
    /// What a piece of code is, for its colour.
    enum Kind: Equatable, Sendable {
        case plain, keyword, string, number, comment, regex
    }

    struct Piece: Equatable, Sendable {
        var text: String
        var kind: Kind
    }

    struct Line: Equatable, Sendable {
        var pieces: [Piece]
        /// Where the line's first piece is in the real file; both count from 0, as the debuggers do.
        var line: Int
        var column: Int
    }

    var lines: [Line]

    /// The shown line that holds a place in the real file: the last line starting at or before it.
    func shownLine(forLine line: Int, column: Int) -> Int? {
        lines.lastIndex { ($0.line, $0.column) <= (line, column) }
    }

    /// Whether the text reads as minified: long lines, which tidying breaks up.
    static func looksMinified(_ source: String) -> Bool {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        return source.count > 500 && source.count / max(lines.count, 1) > 200
    }

    /// The script as written, or tidied: one statement to a line, blocks indented. Tidying only moves the spaces
    /// and line breaks between pieces of code; nothing inside a string, a comment or a pattern changes.
    /// `styles` reads the text as CSS: no spaces around operators, which in CSS join words (`system-ui`) and values
    /// (`16px/1.4`), and a space after a colon only in a declaration, never in a selector (`a:hover`).
    init(_ source: String, tidied: Bool, styles: Bool = false) {
        let tokens = Self.tokens(Array(source.utf16))
        lines = tidied ? Self.tidy(tokens, styles: styles) : Self.asWritten(tokens)
    }

    // MARK: - Reading the code

    private struct Token {
        enum Shape {
            case space, newline, word, punctuation
        }

        var text: String
        var kind: Kind
        var shape: Shape
        var line: Int
        var column: Int
    }

    private static let keywords: Set<String> = [
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default", "delete", "do", "else", "export",
        "extends", "false", "finally", "for", "function", "if", "import", "in", "instanceof", "let", "new", "null", "of", "return",
        "static", "super", "switch", "this", "throw", "true", "try", "typeof", "undefined", "var", "void", "while", "with", "yield",
    ]
    /// The operators written with more than one character, the longest first, so each is read whole.
    private static let longOperators = [">>>=", "===", "!==", "**=", "<<=", ">>=", ">>>", "...", "&&=", "||=", "??=", "=>", "==", "!=", "<=", ">=", "&&", "||", "??", "?.", "++", "--", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "**", "<<", ">>"]
        .map { Array($0.utf16) }
    /// The operators that stand between two values, which tidying sets off with spaces.
    private static let betweenValues: Set<String> = [
        "=", "+=", "-=", "*=", "/=", "%=", "**=", "<<=", ">>=", ">>>=", "&=", "|=", "^=", "&&=", "||=", "??=", "=>",
        "==", "!=", "===", "!==", "<", ">", "<=", ">=", "&&", "||", "??", "+", "-", "*", "/", "%", "**", "<<", ">>", ">>>", "&", "|", "^", "?",
    ]
    /// Words after which a slash starts a pattern, not a division.
    private static let beforePattern: Set<String> = ["return", "typeof", "case", "do", "else", "in", "of", "void", "delete", "throw", "new", "yield", "await", "instanceof"]

    private static func tokens(_ code: [UInt16]) -> [Token] {
        func unit(_ character: Character) -> UInt16 { character.utf16.first! }
        let slash = unit("/"), star = unit("*"), backslash = unit("\\"), newline = unit("\n"), carriage = unit("\r")
        let quote = unit("'"), doubleQuote = unit("\""), tick = unit("`"), dollar = unit("$"), openBrace = unit("{"), closeBrace = unit("}")
        let openSquare = unit("["), closeSquare = unit("]"), dot = unit("."), underscore = unit("_"), space = unit(" "), tab = unit("\t")
        func isDigit(_ value: UInt16) -> Bool { value >= 48 && value <= 57 }
        func isWord(_ value: UInt16) -> Bool { isDigit(value) || (value >= 65 && value <= 90) || (value >= 97 && value <= 122) || value == underscore || value == dollar || value > 127 }

        /// The index just past a quoted string starting at `start`.
        func endOfString(_ start: Int) -> Int {
            var index = start + 1
            while index < code.count, code[index] != code[start], code[index] != newline {
                index += code[index] == backslash ? 2 : 1
            }
            return min(index + 1, code.count)
        }
        /// The index just past a template starting at `start`, through any code it holds in `${ }`.
        func endOfTemplate(_ start: Int) -> Int {
            var index = start + 1
            while index < code.count, code[index] != tick {
                if code[index] == backslash {
                    index += 2
                } else if code[index] == dollar, index + 1 < code.count, code[index + 1] == openBrace {
                    var depth = 1
                    index += 2
                    while index < code.count, depth > 0 {
                        if code[index] == openBrace { depth += 1 }
                        if code[index] == closeBrace { depth -= 1 }
                        if code[index] == tick { index = endOfTemplate(index) - 1 }
                        if code[index] == quote || code[index] == doubleQuote { index = endOfString(index) - 1 }
                        index += 1
                    }
                } else {
                    index += 1
                }
            }
            return min(index + 1, code.count)
        }
        /// The index just past a pattern starting at `start`, or nil when the slash there doesn't start one.
        func endOfPattern(_ start: Int) -> Int? {
            var index = start + 1
            var inSet = false
            while index < code.count, code[index] != newline {
                if code[index] == backslash {
                    index += 1
                } else if code[index] == openSquare {
                    inSet = true
                } else if code[index] == closeSquare {
                    inSet = false
                } else if code[index] == slash, !inSet {
                    index += 1
                    while index < code.count, isWord(code[index]) { index += 1 }
                    return index
                }
                index += 1
            }
            return nil
        }

        var tokens: [Token] = []
        var index = 0, line = 0, lineStart = 0
        /// The last piece that isn't space or a comment, which says whether a slash can start a pattern.
        var before: Token?
        func add(_ end: Int, _ kind: Kind, _ shape: Token.Shape) {
            let token = Token(text: String(utf16CodeUnits: Array(code[index..<end]), count: end - index), kind: kind, shape: shape, line: line, column: index - lineStart)
            tokens.append(token)
            if shape != .space, shape != .newline, kind != .comment {
                before = token
            }
            // A piece can hold line breaks: a comment, a template.
            for position in index..<end where code[position] == newline {
                line += 1
                lineStart = position + 1
            }
            index = end
        }
        while index < code.count {
            let value = code[index]
            let next = index + 1 < code.count ? code[index + 1] : 0
            if value == newline || value == carriage {
                add(index + (value == carriage && next == newline ? 2 : 1), .plain, .newline)
            } else if value == space || value == tab {
                var end = index
                while end < code.count, code[end] == space || code[end] == tab { end += 1 }
                add(end, .plain, .space)
            } else if value == slash, next == slash {
                var end = index
                while end < code.count, code[end] != newline { end += 1 }
                add(end, .comment, .word)
            } else if value == slash, next == star {
                var end = index + 2
                while end + 1 < code.count, !(code[end] == star && code[end + 1] == slash) { end += 1 }
                add(min(end + 2, code.count), .comment, .word)
            } else if value == quote || value == doubleQuote {
                add(endOfString(index), .string, .word)
            } else if value == tick {
                add(endOfTemplate(index), .string, .word)
            } else if value == slash, before.map({ $0.shape == .punctuation ? ![")", "]"].contains($0.text) : beforePattern.contains($0.text) }) ?? true, let end = endOfPattern(index) {
                add(end, .regex, .word)
            } else if isDigit(value) || (value == dot && isDigit(next)) {
                var end = index + 1
                while end < code.count, isWord(code[end]) || code[end] == dot { end += 1 }
                add(end, .number, .word)
            } else if isWord(value) {
                var end = index + 1
                while end < code.count, isWord(code[end]) { end += 1 }
                let word = String(utf16CodeUnits: Array(code[index..<end]), count: end - index)
                add(end, keywords.contains(word) ? .keyword : .plain, .word)
            } else {
                let long = longOperators.first { index + $0.count <= code.count && Array(code[index..<index + $0.count]) == $0 }
                add(index + (long?.count ?? 1), .plain, .punctuation)
            }
        }
        return tokens
    }

    // MARK: - Laying it out

    /// The lines as the file has them.
    private static func asWritten(_ tokens: [Token]) -> [Line] {
        var lines = [Line(pieces: [], line: 0, column: 0)]
        for token in tokens {
            if token.shape == .newline {
                lines.append(Line(pieces: [], line: token.line + 1, column: 0))
                continue
            }
            // A piece that holds line breaks is shown over as many lines.
            let parts = token.text.components(separatedBy: "\n")
            for (offset, part) in parts.enumerated() {
                if offset > 0 {
                    lines.append(Line(pieces: [], line: token.line + offset, column: 0))
                }
                lines[lines.count - 1].pieces.append(Piece(text: part, kind: token.kind))
            }
        }
        return lines
    }

    private static let indent = "  "
    /// Words that carry on the line of the brace that closes the block before them.
    private static let afterBlock: Set<String> = ["else", "catch", "finally", "while"]

    /// One statement to a line: a line ends after `{`, after `;` and after a block's `}`, and inside braces after
    /// each `,`; each block is one step in. Operators between two values get a space on each side.
    private static func tidy(_ tokens: [Token], styles: Bool) -> [Line] {
        let code = tokens.filter { $0.shape != .newline }
        var lines: [Line] = []
        var current: Line?
        /// The brackets open around the piece being placed, innermost last.
        var open: [String] = []
        /// For each bracket in `open`, and for the code outside them all, the `?` of a choice still waiting for its `:`.
        var choices = [0]
        var depth = 0
        /// Whether the piece before is a value, which makes a `+` or `-` after it one between two values, not a sign.
        var afterValue = false
        func end() {
            if let line = current {
                lines.append(line)
            }
            current = nil
        }
        func place(_ token: Token, _ text: String? = nil) {
            if current == nil {
                current = Line(pieces: depth > 0 ? [Piece(text: String(repeating: indent, count: depth), kind: .plain)] : [], line: token.line, column: token.column)
            }
            current?.pieces.append(Piece(text: text ?? token.text, kind: token.kind))
        }
        for (index, token) in code.enumerated() {
            let next = code[(index + 1)...].first { $0.shape != .space }
            let wasAfterValue = afterValue
            if token.shape == .word, token.kind != .comment {
                afterValue = !beforePattern.contains(token.text)
            } else if token.shape == .punctuation {
                afterValue = [")", "]", "}", "++", "--"].contains(token.text)
            }
            switch token.shape {
            case .space:
                // Space between two pieces on one line stays, as one space; at a line's start the indent stands for it.
                if let last = current?.pieces.last, !last.text.hasSuffix(" "), next != nil {
                    place(token, " ")
                }
            case .word:
                let parts = token.text.components(separatedBy: "\n")
                for (offset, part) in parts.enumerated() {
                    if offset > 0 {
                        end()
                        current = Line(pieces: [], line: token.line + offset, column: 0)
                    }
                    place(token, part)
                }
                // A comment to the end of its line ends the line here too.
                if token.kind == .comment, token.text.hasPrefix("//") {
                    end()
                }
            case .punctuation:
                switch token.text {
                case "{":
                    // A space before the brace of a block: after `)` or a word, as in `if (a) {` and `else {`.
                    if let end = current?.pieces.last?.text.last, end == ")" || end.isLetter || end.isNumber {
                        place(token, " {")
                    } else {
                        place(token)
                    }
                    open.append("{")
                    choices.append(0)
                    // An empty pair stays together.
                    if next?.text != "}" {
                        depth += 1
                        end()
                    }
                case "}":
                    let empty = current?.pieces.last?.text.hasSuffix("{") == true
                    if open.last == "{" {
                        open.removeLast()
                        choices.removeLast()
                    }
                    if !empty {
                        depth = max(depth - 1, 0)
                        end()
                    }
                    place(token)
                    if let next, next.shape != .punctuation, afterBlock.contains(next.text) {
                        place(token, " ")
                    } else if let next, ![";", ",", ")", "]", "."].contains(next.text) {
                        end()
                    }
                case "(", "[":
                    open.append(token.text)
                    choices.append(0)
                    place(token)
                case ")", "]":
                    if open.last == (token.text == ")" ? "(" : "[") {
                        open.removeLast()
                        choices.removeLast()
                    }
                    place(token)
                case ";":
                    // Between the parts of a `for (;;)` the line goes on.
                    if open.last == "(" {
                        place(token, "; ")
                    } else {
                        place(token)
                        end()
                    }
                case ":" where styles:
                    // A declaration's colon is followed by its value, then `;` or `}`; a selector's by its `{`.
                    let selector = code[(index + 1)...].first { $0.shape == .punctuation && [";", "}", "{"].contains($0.text) }?.text == "{"
                    place(token, selector || next == nil ? ":" : ": ")
                case ":":
                    // The second half of a choice stands between two values; after a name or a `case`, it only ends it.
                    if choices[choices.count - 1] > 0 {
                        choices[choices.count - 1] -= 1
                        place(token, " : ")
                    } else {
                        place(token, next == nil ? ":" : ": ")
                    }
                case _ where !styles && betweenValues.contains(token.text) && (wasAfterValue || !["+", "-"].contains(token.text)):
                    if token.text == "?" {
                        choices[choices.count - 1] += 1
                    }
                    let spaced = current?.pieces.last?.text.hasSuffix(" ") == false
                    place(token, "\(spaced ? " " : "")\(token.text) ")
                case ",":
                    place(token)
                    if open.last == "{" {
                        end()
                    } else if next != nil, index + 1 < code.count, code[index + 1].shape != .space {
                        place(token, " ")
                    }
                default:
                    place(token)
                }
            case .newline:
                break
            }
        }
        end()
        return lines
    }
}
