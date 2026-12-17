// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// VoiceOver reads a button by its label. One whose only content is a glyph
/// reaches it with no name, or with the symbol's ("xmark"), unless it carries
/// an accessibilityLabel. These checks read every island view and keep a new
/// glyph-only Button, Menu or Link from coming without one. A control grown to
/// the pointer's 24 pt (NotchHitArea) gives the margin back in its layout, or
/// everything beside it moves.
enum NotchButtonNameContract {
    static let root = "Sources/Openbar/UI/Notch"

    static func run(_ suite: TestSuite) {
        var controls = 0
        var unnamed: [String] = []
        var unbalanced: [String] = []
        for path in swiftFiles(under: root) {
            let source = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            let found = glyphOnlyControls(in: source)
            controls += found.controls
            unnamed += found.unnamed.map { "\(path):\($0)" }
            if occurrences(".notchHitMargin(", in: source) != occurrences(".notchHitMarginGivenBack(", in: source) {
                unbalanced.append(path)
            }
        }
        suite.expect(controls > 200, "the island's buttons, menus and links are all read (\(controls))")
        suite.expect(unnamed.isEmpty, "every glyph-only button has an accessibilityLabel: \(unnamed.joined(separator: ", "))")
        suite.expect(unbalanced.isEmpty, "every NotchHitArea margin is given back: \(unbalanced.joined(separator: ", "))")

        // The reader itself, on the shapes it has to tell apart.
        let glyph = "Button { close() } label: {\n    Image(systemName: \"xmark\")\n}\n.buttonStyle(.plain)\n"
        suite.expect(glyphOnlyControls(in: glyph).unnamed == [1], "a glyph-only button without a name is found")
        suite.expect(glyphOnlyControls(in: glyph + ".accessibilityLabel(text.close)\n").unnamed.isEmpty,
                     "an accessibilityLabel after the button names it")
        suite.expect(glyphOnlyControls(in: "Button(action: close) { SymbolImage(\"xmark\").help(text.close) }").unnamed == [1],
                     "help alone does not name a button")
        suite.expect(glyphOnlyControls(in: "Button(text.close) { close() }").unnamed.isEmpty
                     && glyphOnlyControls(in: "Button { close() } label: { Label(text.close, systemImage: \"xmark\") }").unnamed.isEmpty,
                     "a title or a Label names a button")
        suite.expect(glyphOnlyControls(in: "// Button { } label: { Image(systemName: \"x\") }\nlet s = \"Button { Image(systemName: x) }\"").controls == 0,
                     "comments and strings are not read as code")
    }

    /// How many buttons, menus and links the source has, and the lines of
    /// those whose label draws a glyph, no text, and no accessibilityLabel.
    static func glyphOnlyControls(in source: String) -> (controls: Int, unnamed: [Int]) {
        let code = masked(Array(source.utf8))
        var controls = 0
        var unnamed: [Int] = []
        var index = 0
        while let start = nextControl(in: code, from: index) {
            controls += 1
            var cursor = start.opener
            var arguments: Range<Int>?
            var closures: [Range<Int>] = []
            if code[cursor] == UInt8(ascii: "(") {
                guard let close = closing(code, cursor) else { break }
                arguments = cursor + 1..<close
                cursor = close + 1
                let next = skipSpaces(code, cursor)
                if next < code.count, code[next] == UInt8(ascii: "{"), !code[cursor..<next].contains(10),
                   let end = closing(code, next) {
                    closures.append(next..<end + 1)
                    cursor = end + 1
                }
            } else {
                guard let end = closing(code, cursor) else { break }
                closures.append(cursor..<end + 1)
                cursor = end + 1
            }
            let label = skipSpaces(code, cursor)
            if starts(code, at: label, with: "label:") {
                let open = skipSpaces(code, label + 6)
                if open < code.count, code[open] == UInt8(ascii: "{"), let end = closing(code, open) {
                    closures.append(open..<end + 1)
                    cursor = end + 1
                }
            }
            let chain = code[cursor..<modifierChainEnd(code, from: cursor)]
            let argumentText = arguments.map { String(decoding: code[$0], as: UTF8.self) } ?? ""
            let first = argumentText.trimmingCharacters(in: .whitespacesAndNewlines)
            let titled = !first.isEmpty && !argumentText.contains("label:")
                && !["action:", "role:", "intent:", "destination:", "primaryAction:"].contains { first.hasPrefix($0) }
            let labelCode = closures.last.map { Array(code[$0]) } ?? []
            let named = titled || hasCall(["Text", "Label", "TextField"], in: labelCode)
                || contains("accessibilityLabel(", in: labelCode) || contains("accessibilityLabel(", in: Array(chain))
            let drawsGlyph = hasCall(["Image", "SymbolImage"], in: labelCode) || contains("systemName:", in: labelCode)
            if !named, drawsGlyph { unnamed.append(code[..<start.token].filter { $0 == 10 }.count + 1) }
            index = start.opener + 1
        }
        return (controls, unnamed)
    }

    /// Comments become spaces and the inside of string literals becomes "x",
    /// keeping every offset and line.
    static func masked(_ bytes: [UInt8]) -> [UInt8] {
        var out = bytes
        var i = 0
        let quote = UInt8(ascii: "\""), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*"), backslash = UInt8(ascii: "\\")
        func blank(_ range: Range<Int>, with byte: UInt8) {
            for k in range where out[k] != 10 { out[k] = byte }
        }
        while i < bytes.count {
            if bytes[i] == slash, i + 1 < bytes.count, bytes[i + 1] == slash {
                let end = bytes[i...].firstIndex(of: 10) ?? bytes.count
                blank(i..<end, with: 32)
                i = end
            } else if bytes[i] == slash, i + 1 < bytes.count, bytes[i + 1] == star {
                var end = i + 2
                while end + 1 < bytes.count, !(bytes[end] == star && bytes[end + 1] == slash) { end += 1 }
                end = min(bytes.count, end + 2)
                blank(i..<end, with: 32)
                i = end
            } else if bytes[i] == quote {
                let triple = i + 2 < bytes.count && bytes[i + 1] == quote && bytes[i + 2] == quote
                var end = i + (triple ? 3 : 1)
                var depth = 0
                while end < bytes.count {
                    let byte = bytes[end]
                    if byte == backslash, end + 1 < bytes.count {
                        if bytes[end + 1] == UInt8(ascii: "(") { depth += 1 }
                        end += 2
                        continue
                    }
                    if depth > 0 {
                        if byte == UInt8(ascii: "(") { depth += 1 } else if byte == UInt8(ascii: ")") { depth -= 1 }
                    } else if triple {
                        if byte == quote, end + 2 < bytes.count, bytes[end + 1] == quote, bytes[end + 2] == quote { break }
                    } else if byte == quote || byte == 10 {
                        break
                    }
                    end += 1
                }
                blank(i + (triple ? 3 : 1)..<min(end, bytes.count), with: UInt8(ascii: "x"))
                i = min(bytes.count, end + (triple ? 3 : 1))
            } else {
                i += 1
            }
        }
        return out
    }

    private static func isIdentifier(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 95
    }

    /// The next `Button`, `Menu` or `Link` called with `(` or `{`.
    private static func nextControl(in code: [UInt8], from index: Int) -> (token: Int, opener: Int)? {
        var i = index
        while i < code.count {
            for name in ["Button", "Menu", "Link"] where starts(code, at: i, with: name) {
                let before = i > 0 ? code[i - 1] : 32
                let after = i + name.utf8.count
                guard !isIdentifier(before), before != UInt8(ascii: "."), after < code.count, !isIdentifier(code[after]) else { continue }
                let opener = skipSpaces(code, after)
                if opener < code.count, code[opener] == UInt8(ascii: "(") || code[opener] == UInt8(ascii: "{") {
                    return (i, opener)
                }
            }
            i += 1
        }
        return nil
    }

    private static func closing(_ code: [UInt8], _ open: Int) -> Int? {
        var stack: [UInt8] = []
        let pairs: [UInt8: UInt8] = [40: 41, 123: 125, 91: 93]
        for i in open..<code.count {
            let byte = code[i]
            if let close = pairs[byte] {
                stack.append(close)
            } else if byte == 41 || byte == 125 || byte == 93 {
                guard stack.popLast() == byte else { return nil }
                if stack.isEmpty { return i }
            }
        }
        return nil
    }

    private static func skipSpaces(_ code: [UInt8], _ index: Int) -> Int {
        var i = index
        while i < code.count, code[i] == 32 || code[i] == 9 || code[i] == 10 { i += 1 }
        return i
    }

    /// Past `.modifier(…)`, `.modifier { … }` and `.modifier` after the control.
    private static func modifierChainEnd(_ code: [UInt8], from index: Int) -> Int {
        var end = index
        while true {
            let dot = skipSpaces(code, end)
            guard dot < code.count, code[dot] == UInt8(ascii: ".") else { return end }
            var i = dot + 1
            while i < code.count, isIdentifier(code[i]) { i += 1 }
            let next = skipSpaces(code, i)
            if next < code.count, code[next] == UInt8(ascii: "("), let close = closing(code, next) {
                i = close + 1
            }
            let brace = skipSpaces(code, i)
            if brace < code.count, code[brace] == UInt8(ascii: "{"), !code[i..<brace].contains(10),
               let close = closing(code, brace) {
                i = close + 1
            }
            end = i
        }
    }

    private static func starts(_ code: [UInt8], at index: Int, with text: String) -> Bool {
        var i = index
        for byte in text.utf8 {
            guard i < code.count, code[i] == byte else { return false }
            i += 1
        }
        return true
    }

    private static func contains(_ text: String, in code: [UInt8]) -> Bool {
        code.indices.contains { starts(code, at: $0, with: text) }
    }

    /// A call to one of `names`, not a longer name that ends the same.
    private static func hasCall(_ names: [String], in code: [UInt8]) -> Bool {
        for name in names {
            let bytes = Array(name.utf8)
            guard bytes.count < code.count else { continue }
            for i in 0...code.count - bytes.count where starts(code, at: i, with: name) {
                if i > 0, isIdentifier(code[i - 1]) || code[i - 1] == UInt8(ascii: ".") { continue }
                let open = skipSpaces(code, i + bytes.count)
                if open < code.count, code[open] == UInt8(ascii: "(") { return true }
            }
        }
        return false
    }

    private static func occurrences(_ text: String, in source: String) -> Int {
        source.components(separatedBy: text).count - 1
    }

    private static func swiftFiles(under root: String) -> [String] {
        guard let walker = FileManager.default.enumerator(atPath: root) else { return [] }
        return walker.compactMap { $0 as? String }
            .filter { $0.hasSuffix(".swift") }
            .map { "\(root)/\($0)" }
            .sorted()
    }
}
