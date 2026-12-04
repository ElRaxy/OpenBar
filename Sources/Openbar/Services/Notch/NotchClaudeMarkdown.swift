// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// What an agent wrote, laid out as its Markdown means it (#363): headings,
/// lists, task boxes, quotes, code blocks, tables and rules, with bold,
/// italics, code and links inside them. Accents follow Gruvbox's dark
/// palette over the island's white text. Lines broken inside a paragraph
/// stay broken, as the agent's terminal shows them, and anything that does
/// not parse shows as written.
enum NotchClaudeMarkdown {
    /// Marks code in the result, so addresses inside it stay text.
    static let codeKey = NSAttributedString.Key("OpenbarMarkdownCode")

    /// Gruvbox's bright accents, one per heading level as in Obsidian's theme.
    static let headingColors: [NSColor] = [
        rgb(0xFB4934), rgb(0xFE8019), rgb(0xFABD2F), rgb(0xB8BB26), rgb(0x83A598), rgb(0xD3869B)
    ]
    static let codeColor = rgb(0x8EC07C)
    static let codeBlockColor = rgb(0xEBDBB2)
    static let markerColor = rgb(0xFE8019)
    static let ruleColor = rgb(0x928374)

    static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// A box as wide as what holds it; with no width AppKit shrinks one
    /// to its narrowest word.
    static func fullWidth() -> NSTextBlock {
        let block = NSTextBlock()
        block.setValue(100, type: .percentageValueType, for: .width)
        return block
    }

    /// One block of the text: its runs and where it sits.
    private struct Block {
        var runs: [AttributedString.Runs.Run] = []
        var components: [PresentationIntent.IntentType]
    }

    static func attributed(_ markdown: String, size: CGFloat, color: NSColor, lineSpacing: CGFloat = 0) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible,
            appliesSourcePositionAttributes: true)
        guard !markdown.isEmpty, let parsed = try? AttributedString(markdown: markdown, options: options),
              !parsed.characters.isEmpty else {
            return plain(markdown, size: size, color: color, lineSpacing: lineSpacing)
        }

        var blocks: [Block] = []
        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            if let last = blocks.last, last.components.first?.identity == components.first?.identity {
                blocks[blocks.count - 1].runs.append(run)
            } else {
                blocks.append(Block(runs: [run], components: components))
            }
        }

        var writer = Writer(text: parsed, size: size, color: color, lineSpacing: lineSpacing)
        for block in blocks { writer.write(block) }
        linkAddresses(in: writer.result)
        return writer.result
    }

    /// The text as a view shows it: without its boxes when a line limit
    /// cuts it, as `unboxed` says why.
    static func attributed(_ markdown: String, size: CGFloat, color: NSColor, lineSpacing: CGFloat,
                           maxLines: Int) -> NSAttributedString {
        let text = attributed(markdown, size: size, color: color, lineSpacing: lineSpacing)
        return maxLines > 0 ? unboxed(text) : text
    }

    /// The text with its boxes taken off, so code, quotes, tables and rules
    /// read as plain paragraphs in their own fonts and colors. A line limit
    /// over boxed text can send TextKit 1 into a layout that never ends and
    /// freezes the app, so text cut to a few lines is shown this way. The
    /// empty lines that made room around the boxes, and the rules' own, go
    /// too, so the lines shown are all words; their room stays as space
    /// above the paragraph after them.
    static func unboxed(_ text: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, range, _ in
            guard let style = value as? NSParagraphStyle, !style.textBlocks.isEmpty,
                  let flat = style.mutableCopy() as? NSMutableParagraphStyle else { return }
            flat.textBlocks = []
            result.addAttribute(.paragraphStyle, value: flat, range: range)
        }

        var spacers: [(range: NSRange, room: CGFloat)] = []
        let string = result.string as NSString
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: .byParagraphs) { words, range, whole, _ in
            guard words == "\u{200B}" else { return }
            let style = result.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            spacers.append((whole, style?.minimumLineHeight ?? 0))
        }
        for spacer in spacers.reversed() {
            var range = spacer.range
            // The last line has no break of its own; the one before it goes.
            if NSMaxRange(range) == result.length, range.length == 1, range.location > 0 {
                range = NSRange(location: range.location - 1, length: 2)
            }
            result.deleteCharacters(in: range)
            guard spacer.room > 0, range.location < result.length else { continue }
            let next = (result.string as NSString).paragraphRange(for: NSRange(location: range.location, length: 0))
            result.enumerateAttribute(.paragraphStyle, in: next) { value, run, _ in
                guard let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
                style.paragraphSpacingBefore = max(style.paragraphSpacingBefore, spacer.room)
                result.addAttribute(.paragraphStyle, value: style, range: run)
            }
        }
        return result
    }

    /// The text as written, when there is no Markdown to read.
    static func plain(_ text: String, size: CGFloat, color: NSColor, lineSpacing: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size), .foregroundColor: color, .paragraphStyle: paragraph
        ])
        linkAddresses(in: result)
        return result
    }

    /// Addresses written out, which Markdown leaves as text, become links;
    /// code keeps them as written.
    static func linkAddresses(in text: NSMutableAttributedString) {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        for match in detector.matches(in: text.string, range: NSRange(location: 0, length: text.length)) {
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { continue }
            var taken = false
            text.enumerateAttributes(in: match.range) { attributes, _, stop in
                if attributes[.link] != nil || attributes[codeKey] != nil { taken = true; stop.pointee = true }
            }
            if !taken { text.addAttribute(.link, value: url, range: match.range) }
        }
    }

    private struct Writer {
        let text: AttributedString
        let size: CGFloat
        let color: NSColor
        let lineSpacing: CGFloat
        let result = NSMutableAttributedString()
        /// List items whose marker is drawn; a second paragraph of one has none.
        private var marked: Set<Int> = []
        /// One box per quote, code block and table, shared by all their
        /// paragraphs so each draws as one.
        private var quotes: [Int: NSTextBlock] = [:]
        private var tables: [Int: NSTextTable] = [:]
        private var previous: [PresentationIntent.IntentType]?
        /// The boxes the last paragraph sat in, outermost first.
        private var openBoxes: [NSTextBlock] = []

        init(text: AttributedString, size: CGFloat, color: NSColor, lineSpacing: CGFloat) {
            self.text = text
            self.size = size
            self.color = color
            self.lineSpacing = lineSpacing
        }

        private var gap: CGFloat { round(size * 0.6) }

        mutating func write(_ block: Block) {
            let components = block.components
            let innermost = components.first?.kind
            let lists = components.filter { if case .orderedList = $0.kind { return true }; if case .unorderedList = $0.kind { return true }; return false }
            let item = components.first { if case .listItem = $0.kind { return true }; return false }
            let above = spacingBefore(components)
            let quoteBlocks = components.reversed().filter { if case .blockQuote = $0.kind { return true }; return false }
                .enumerated().map { quoteBox($0.element.identity, nested: $0.offset > 0) }

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = lineSpacing
            paragraph.textBlocks = quoteBlocks
            // A box's width already fills what holds it, so room inside one
            // is made by indents rather than its padding, which would add
            // to that width: past the quote's bar, and around code.
            var lead: CGFloat = quoteBlocks.isEmpty ? 0 : round(size * 0.7)
            var tail: CGFloat = 3 * CGFloat(quoteBlocks.count)
            paragraph.paragraphSpacingBefore = above
            var font = NSFont.systemFont(ofSize: size)
            var textColor = quoteBlocks.isEmpty ? color : color.withAlphaComponent(color.alphaComponent * 0.75)
            var prefix = NSAttributedString()
            var codeBlock = false

            switch innermost {
            case .header(let level)?:
                font = .systemFont(ofSize: size + [6, 4, 2, 1, 0, 0][min(max(level, 1), 6) - 1], weight: .semibold)
                textColor = NotchClaudeMarkdown.headingColors[min(max(level, 1), 6) - 1]
            case .codeBlock?:
                codeBlock = true
                font = .monospacedSystemFont(ofSize: size - 1, weight: .regular)
                textColor = NotchClaudeMarkdown.codeBlockColor
                let box = NotchClaudeMarkdown.fullWidth()
                box.backgroundColor = NSColor.white.withAlphaComponent(0.07)
                let pad = round(size * 0.6)
                lead += pad
                tail += pad
                paragraph.textBlocks.append(box)
            case .thematicBreak?:
                let rule = NotchClaudeMarkdown.fullWidth()
                rule.setWidth(1, type: .absoluteValueType, for: .border, edge: .maxY)
                rule.setBorderColor(NotchClaudeMarkdown.ruleColor.withAlphaComponent(0.6), for: .maxY)
                paragraph.textBlocks.append(rule)
                paragraph.lineSpacing = 0
                settle(paragraph, above: above)
                append("\u{200B}", font: .systemFont(ofSize: 2), color: .clear, paragraph: paragraph)
                previous = components
                return
            case .tableCell(let column)?:
                if let cell = tableCell(components, column: column) {
                    paragraph.textBlocks.append(cell.block)
                    paragraph.alignment = cell.alignment
                    if cell.header { font = .systemFont(ofSize: size - 1, weight: .semibold) } else { font = .systemFont(ofSize: size - 1) }
                }
            default:
                break
            }

            paragraph.firstLineHeadIndent = lead
            paragraph.headIndent = lead
            paragraph.tailIndent = -tail

            if let item, !lists.isEmpty {
                // The marker sits in its column and the text, wrapped lines
                // too, in the next, a step further for each list it is in.
                let depth = lists.count
                let step = round(size * 1.5)
                paragraph.firstLineHeadIndent = lead + step * CGFloat(depth - 1)
                paragraph.headIndent = lead + step * CGFloat(depth)
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
                if !marked.contains(item.identity) {
                    marked.insert(item.identity)
                    var marker: String
                    if case .listItem(let ordinal) = item.kind, case .orderedList? = lists.first?.kind {
                        marker = "\(ordinal)."
                    } else {
                        marker = ["•", "◦", "▪"][(depth - 1) % 3]
                    }
                    let box = taskBox(block.runs)
                    if let box {
                        marker = box ? "☑" : "☐"
                        if box { textColor = textColor.withAlphaComponent(textColor.alphaComponent * 0.6) }
                    }
                    settle(paragraph, above: above)
                    prefix = NSAttributedString(string: marker + "\t", attributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium),
                        .foregroundColor: NotchClaudeMarkdown.markerColor, .paragraphStyle: paragraph
                    ])
                    writeRuns(block.runs, prefix: prefix, font: font, color: textColor, paragraph: paragraph,
                              code: codeBlock, struck: box == true, task: box != nil)
                    previous = components
                    return
                }
                paragraph.firstLineHeadIndent = paragraph.headIndent
            }

            settle(paragraph, above: above)
            if codeBlock {
                // Room inside the box above and below its lines, which the
                // box's background covers.
                paragraph.paragraphSpacingBefore = round(size * 0.6)
                paragraph.paragraphSpacing = round(size * 0.6)
            }
            writeRuns(block.runs, prefix: prefix, font: font, color: textColor, paragraph: paragraph,
                      code: codeBlock, struck: false, task: false)
            previous = components
        }

        /// A `[ ]` or `[x]` opening a list item as plain text: whether it is checked.
        private func taskBox(_ runs: [AttributedString.Runs.Run]) -> Bool? {
            guard let first = runs.first, first.inlinePresentationIntent == nil, first.link == nil else { return nil }
            let words = String(text[first.range].characters)
            if words.hasPrefix("[ ] ") || words == "[ ]" { return false }
            if words.hasPrefix("[x] ") || words.hasPrefix("[X] ") || words == "[x]" || words == "[X]" { return true }
            return nil
        }

        private mutating func writeRuns(_ runs: [AttributedString.Runs.Run], prefix: NSAttributedString, font: NSFont,
                                        color textColor: NSColor, paragraph: NSParagraphStyle, code: Bool, struck: Bool,
                                        task: Bool) {
            if !result.string.isEmpty { result.append(NSAttributedString(string: "\n")) }
            let start = result.length
            result.append(prefix)
            // A task's box is drawn as its marker, so it leaves the text.
            var skipTask = task
            for (index, run) in runs.enumerated() {
                var words = String(text[run.range].characters)
                if skipTask {
                    words = String(words.dropFirst(min(words.count, 4)))
                    skipTask = false
                }
                // A soft break is a lone space the parser made, with no
                // place in the source; it stays a line break here.
                if !code, words == " ", run.markdownSourcePosition == nil { words = "\u{2028}" }
                if code, index == runs.count - 1 {
                    while words.hasSuffix("\n") { words.removeLast() }
                }
                guard !words.isEmpty else { continue }
                var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor, .paragraphStyle: paragraph]
                if code { attributes[NotchClaudeMarkdown.codeKey] = true }
                let intent = run.inlinePresentationIntent ?? []
                if intent.contains(.code) {
                    attributes[.font] = NSFont.monospacedSystemFont(ofSize: max(9, font.pointSize - 1), weight: .regular)
                    attributes[.foregroundColor] = NotchClaudeMarkdown.codeColor
                    attributes[.backgroundColor] = NSColor.white.withAlphaComponent(0.08)
                    attributes[NotchClaudeMarkdown.codeKey] = true
                } else {
                    var traits: NSFontDescriptor.SymbolicTraits = []
                    if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
                    if intent.contains(.emphasized) { traits.insert(.italic) }
                    if !traits.isEmpty {
                        let current = (attributes[.font] as? NSFont) ?? font
                        attributes[.font] = NSFont(descriptor: current.fontDescriptor.withSymbolicTraits(
                            current.fontDescriptor.symbolicTraits.union(traits)), size: current.pointSize) ?? current
                    }
                }
                if intent.contains(.strikethrough) || struck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if let link = run.link { attributes[.link] = link }
                else if let image = run.imageURL { attributes[.link] = image }
                result.append(NSAttributedString(string: words, attributes: attributes))
            }
            // A code block's lines are paragraphs of their own; only its
            // first keeps the room above them and its last the room below.
            if code, result.length > start {
                let string = result.string as NSString
                var lines: [NSRange] = []
                string.enumerateSubstrings(in: NSRange(location: start, length: result.length - start),
                                           options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
                    lines.append(enclosing)
                }
                for (index, line) in lines.enumerated() where lines.count > 1 {
                    let style = (paragraph.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                    if index > 0 { style.paragraphSpacingBefore = 0 }
                    if index < lines.count - 1 { style.paragraphSpacing = 0 }
                    result.addAttribute(.paragraphStyle, value: style, range: line)
                }
            }
        }

        private mutating func append(_ string: String, font: NSFont, color: NSColor, paragraph: NSParagraphStyle) {
            if !result.string.isEmpty { result.append(NSAttributedString(string: "\n")) }
            result.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]))
        }

        /// The room above a block: little between the items of one list or
        /// the paragraphs of one quote, more above a heading.
        private func spacingBefore(_ components: [PresentationIntent.IntentType]) -> CGFloat {
            guard let previous else { return 0 }
            if case .header? = components.first?.kind { return round(size * 0.9) }
            func outermostList(_ list: [PresentationIntent.IntentType]) -> Int? {
                list.last { if case .orderedList = $0.kind { return true }; if case .unorderedList = $0.kind { return true }; return false }?.identity
            }
            if let list = outermostList(components), list == outermostList(previous) { return round(size * 0.3) }
            return gap
        }

        /// The room between boxes and what is around them. A paragraph's room
        /// above it would fall inside a box it opens, and so under its
        /// background, so where the boxes change the room is an empty line of
        /// its own, in only the boxes both sides share. The cells of a table
        /// sit side by side and take none.
        private mutating func settle(_ paragraph: NSMutableParagraphStyle, above: CGFloat) {
            let boxes = paragraph.textBlocks
            let keys = boxes.map { ($0 as? NSTextTableBlock)?.table ?? $0 }
            defer { openBoxes = keys }
            if paragraph.textBlocks.last is NSTextTableBlock, let last = keys.last, openBoxes.last === last {
                paragraph.paragraphSpacingBefore = 0
                return
            }
            guard keys.count != openBoxes.count || zip(keys, openBoxes).contains(where: { $0 !== $1 }) else { return }
            paragraph.paragraphSpacingBefore = 0
            guard above > 0 else { return }
            var shared = 0
            while shared < min(keys.count, openBoxes.count), keys[shared] === openBoxes[shared] { shared += 1 }
            let room = NSMutableParagraphStyle()
            room.textBlocks = Array(boxes.prefix(shared))
            room.minimumLineHeight = above
            room.maximumLineHeight = above
            append("\u{200B}", font: .systemFont(ofSize: 1), color: .clear, paragraph: room)
        }

        private mutating func quoteBox(_ identity: Int, nested: Bool) -> NSTextBlock {
            if let box = quotes[identity] { return box }
            let box = NotchClaudeMarkdown.fullWidth()
            // A quote in a quote starts past its holder's bar, as its text does.
            if nested { box.setWidth(round(size * 0.7), type: .absoluteValueType, for: .margin, edge: .minX) }
            box.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
            box.setBorderColor(NotchClaudeMarkdown.ruleColor, for: .minX)
            quotes[identity] = box
            return box
        }

        private mutating func tableCell(_ components: [PresentationIntent.IntentType], column: Int)
            -> (block: NSTextTableBlock, alignment: NSTextAlignment, header: Bool)? {
            guard let table = components.first(where: { if case .table = $0.kind { return true }; return false }),
                  case .table(let columns) = table.kind else { return nil }
            var row = 0
            var header = false
            for component in components {
                if case .tableRow(let index) = component.kind { row = index }
                if case .tableHeaderRow = component.kind { header = true }
            }
            let grid: NSTextTable
            if let known = tables[table.identity] { grid = known } else {
                grid = NSTextTable()
                grid.numberOfColumns = max(1, columns.count)
                grid.collapsesBorders = true
                tables[table.identity] = grid
            }
            let cell = NSTextTableBlock(table: grid, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
            cell.setWidth(1, type: .absoluteValueType, for: .border)
            cell.setBorderColor(NSColor.white.withAlphaComponent(0.16))
            cell.setWidth(round(size * 0.4), type: .absoluteValueType, for: .padding)
            if header { cell.backgroundColor = NSColor.white.withAlphaComponent(0.06) }
            let alignment: NSTextAlignment
            switch column < columns.count ? columns[column].alignment : .left {
            case .center: alignment = .center
            case .right: alignment = .right
            default: alignment = .left
            }
            return (cell, alignment, header)
        }
    }
}
