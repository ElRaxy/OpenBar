// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

// Telegram's Bot API in Discord's words (#497), with no network: what a call
// of the phone bridge becomes (a verb, an address and a body), what
// Discord's events become (the updates the bridge reads), its markdown, its
// buttons and its errors. The bridge stays as it is for Telegram; this is
// what it takes to speak to Discord. Kept in step with
// `windows/src-tauri/src/phone/discord/dialect.rs`, both checked against
// `windows/src-tauri/src/phone/discord_cases.json`.
//
// Discord's ids (snowflakes) are strings in its JSON and numbers on the
// Telegram side, as the bridge reads them (NSNumber, from JSONSerialization).

enum DiscordDialect {
    /// The longest message, in characters (counted as UTF-16, as Telegram's are).
    static let contentLimit = 2000
    /// The longest embed description: a longer message goes there whole.
    static let embedLimit = 4096
    /// The longest thread name.
    static let nameLimit = 100
    /// The longest button label, and a menu option's.
    static let labelLimit = 80
    static let optionLimit = 100
    /// Message flags.
    static let suppressEmbeds = 4
    static let ephemeral = 64
    /// Discord's @silent: delivered without a push.
    static let silent = 4096
    static let voiceMessage = 8192
    /// A private thread, seen by its members only; a public one when that can't be made.
    static let privateThread = 12
    static let publicThread = 11
    /// A week without messages before a thread is archived (it opens again with the next one).
    static let archiveAfter = 10080
    /// Discord's epoch, in milliseconds since 1970.
    static let epoch: Int64 = 1_420_070_400_000

    // MARK: What the bridge is told when Discord refuses
    //
    // Fixed words the bridge already acts on, never Discord's own: a lost
    // thread is told by "thread" or "topic", a blocked bot by "blocked" or
    // "chat not found".

    static let threadGone = "Bad Request: message thread not found"
    static let chatGone = "Bad Request: chat not found"
    static let blocked = "Forbidden: bot was blocked by the user"
    static let messageGone = "Bad Request: message not found"
    /// The thread was archived: opened again and the call tried once more.
    static let archived = "Bad Request: thread is archived"
    static let locked = "Bad Request: thread is locked"
    static let tooBig = "Bad Request: file is too big"
    static let empty = "Bad Request: message text is empty"
    static let notForum = "Bad Request: not a forum"
    static let queryOld = "Bad Request: query is too old"
    static let invalid = "Bad Request: invalid form body"
    static let refused = "Bad Request: refused"

    /// A Discord 429 with a longer wait than this isn't waited on: the bridge
    /// tries again on its next round instead of holding up what it sends.
    static let longestWait: Double = 5

    /// A snowflake, from Discord's string or the bridge's number.
    static func snow(_ value: Any?) -> Int64? {
        var number: Int64?
        if let text = value as? String {
            number = Int64(text)
        } else if let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() {
            number = value.int64Value
        }
        return number.flatMap { $0 > 0 ? $0 : nil }
    }

    /// When a snowflake was made, in seconds since 1970.
    static func madeAt(_ id: Int64) -> Int64 {
        ((id >> 22) + epoch) / 1000
    }

    /// Whether the bridge's flag is set: a boolean in JSON, "true" in a form.
    private static func flag(_ value: Any?) -> Bool {
        if let text = value as? String { return text == "true" }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue }
        return false
    }

    private static func utf16Count(_ text: String) -> Int { text.utf16.count }

    // MARK: Markdown

    /// The bridge's own words that name Telegram, as Discord's.
    private static func reworded(_ html: String) -> String {
        if html == PhoneMessages.notPicture { return "Only photos and voice notes reach a session from here. That file stayed in Discord." }
        if html == PhoneMessages.pictureFailed { return "Couldn’t get that picture from Discord." }
        return html
    }

    /// A tag of Telegram's HTML, by what Discord makes of it.
    private enum Tag {
        case bold, italic, under, strike, spoiler, code, pre, quote, link
    }

    private enum Piece {
        case text(String)
        case open(Tag, String?)
        case close(Tag)
    }

    private static func tag(_ name: String) -> Tag? {
        switch name {
        case "b", "strong": return .bold
        case "i", "em": return .italic
        case "u", "ins": return .under
        case "s", "strike", "del": return .strike
        case "tg-spoiler": return .spoiler
        case "code": return .code
        case "pre": return .pre
        case "blockquote": return .quote
        case "a": return .link
        default: return nil
        }
    }

    /// An attribute's value in a tag, its entities read.
    private static func attribute(_ attributes: Substring, _ name: String) -> String? {
        guard let at = attributes.range(of: name + "=") else { return nil }
        let rest = attributes[at.upperBound...]
        guard let quote = rest.first else { return nil }
        let value: Substring
        if quote == "\"" || quote == "'" {
            let inner = rest.dropFirst()
            guard let end = inner.firstIndex(of: quote) else { return nil }
            value = inner[..<end]
        } else {
            value = rest.prefix { !$0.isWhitespace }
        }
        return unescape(String(value))
    }

    private static func parseTag(_ raw: Substring) -> Piece? {
        let inner = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if inner.hasPrefix("/") {
            return tag(inner.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).map(Piece.close)
        }
        let name = inner.prefix { !$0.isWhitespace }
        let attributes = inner.dropFirst(name.count).drop { $0.isWhitespace }
        guard let found = tag(name.lowercased()) else { return nil }
        switch found {
        case .link: return .open(found, attribute(attributes[...], "href"))
        // A block's language, which only a diff keeps (#497).
        case .code: return .open(found, attribute(attributes[...], "class"))
        default: return .open(found, nil)
        }
    }

    /// Telegram's entities: &lt; &gt; &amp; &quot; and numbered ones.
    static func unescape(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var rest = text[...]
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            let tail = rest[amp...]
            var decoded: (Character, String.Index)?
            if let end = tail.firstIndex(of: ";"), tail.utf8.distance(from: tail.startIndex, to: end) <= 10 {
                let name = tail[tail.index(after: tail.startIndex)..<end]
                var character: Character?
                switch name {
                case "lt": character = "<"
                case "gt": character = ">"
                case "amp": character = "&"
                case "quot": character = "\""
                case "apos": character = "'"
                default:
                    if name.hasPrefix("#") {
                        let number = name.dropFirst()
                        let value = number.hasPrefix("x") || number.hasPrefix("X")
                            ? UInt32(number.dropFirst(), radix: 16) : UInt32(number)
                        character = value.flatMap(Unicode.Scalar.init).map(Character.init)
                    }
                }
                decoded = character.map { ($0, end) }
            }
            if let (character, end) = decoded {
                out.append(character)
                rest = tail[tail.index(after: end)...]
            } else {
                out.append("&")
                rest = tail.dropFirst()
            }
        }
        out += rest
        return out
    }

    private static func pieces(_ html: String) -> [Piece] {
        var out: [Piece] = []
        var text = ""
        var rest = html[...]
        while let lt = rest.firstIndex(of: "<") {
            text += rest[..<lt]
            let tail = rest[lt...]
            if let gt = tail.firstIndex(of: ">"), let piece = parseTag(tail[tail.index(after: tail.startIndex)..<gt]) {
                if !text.isEmpty { out.append(.text(unescape(text))) }
                text = ""
                out.append(piece)
                rest = tail[tail.index(after: gt)...]
                continue
            }
            // Not a tag Openbar writes: as it reads.
            text.append("<")
            rest = tail.dropFirst()
        }
        text += rest
        if !text.isEmpty { out.append(.text(unescape(text))) }
        return out
    }

    /// A line that is all inline code (outside a quote, or at its start or end).
    private static func codeLine(_ line: String) -> (before: String, inner: String, after: String)? {
        var rest = line[...]
        var before = ""
        var after = ""
        if rest.hasPrefix("<blockquote>") {
            before = "<blockquote>"
            rest = rest.dropFirst(before.count)
        }
        if rest.hasSuffix("</blockquote>") {
            after = "</blockquote>"
            rest = rest.dropLast(after.count)
        }
        guard rest.hasPrefix("<code>"), rest.hasSuffix("</code>"), rest.count >= 13 else { return nil }
        let inner = rest.dropFirst(6).dropLast(7)
        return inner.contains("<") ? nil : (before, String(inner), after)
    }

    /// The agent's fenced code reaches the bridge as one <code> line a line
    /// (PhoneHTML.markdown): two such lines or more in a row, blank lines
    /// between them too, go back into one block.
    private static func fences(_ html: String) -> String {
        let lines = html.components(separatedBy: "\n")
        var out: [String] = []
        var i = 0
        while i < lines.count {
            guard let first = codeLine(lines[i]) else {
                out.append(lines[i])
                i += 1
                continue
            }
            // The run: code lines and blank lines, from a code line to the last
            // one; a line that opens a quote only starts it, one that closes it ends it.
            var end = i
            var j = i
            var after = ""
            while j < lines.count {
                if let line = codeLine(lines[j]), j == i || line.before.isEmpty {
                    end = j
                    j += 1
                    if !line.after.isEmpty {
                        after = line.after
                        break
                    }
                } else if codeLine(lines[j]) == nil, lines[j].isEmpty {
                    j += 1
                } else {
                    break
                }
            }
            let codes = (i...end).filter { codeLine(lines[$0]) != nil }.count
            guard codes >= 2 else {
                out.append(lines[i])
                i += 1
                continue
            }
            let inner = (i...end).map { codeLine(lines[$0])?.inner ?? "" }
            out.append("\(first.before)<pre>\(inner.joined(separator: "\n"))</pre>\(after)")
            i = end + 1
        }
        return out.joined(separator: "\n")
    }

    private static let urls = try? NSRegularExpression(pattern: #"https?://[^\s<>]*[^\s<>.,:;"')\]]"#)

    /// Plain text as Discord shows it: its marks escaped, a heading's `#` at a
    /// line's start too. An address stays as it is, so it still opens.
    static func escape(_ text: String, lineStart: Bool) -> String {
        var out = ""
        var last = text.startIndex
        let matches = urls?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            escapePlain(text[last..<range.lowerBound], atStart: lineStart && last == text.startIndex, into: &out)
            out += text[range]
            last = range.upperBound
        }
        escapePlain(text[last...], atStart: lineStart && last == text.startIndex, into: &out)
        return out
    }

    private static func escapePlain(_ text: Substring, atStart: Bool, into out: inout String) {
        var first = atStart
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            let heading = first && (character == "#" || (character == "-" && next < text.endIndex && text[next] == "#"))
            if heading || "\\*_~`|>[]<".contains(character) { out.append("\\") }
            out.append(character)
            first = false
            index = next
        }
    }

    /// Writes Discord's markdown a piece at a time, quoting the lines of a quote.
    private struct Writer {
        var out = ""
        var quote = false
        var lineStart = true
        /// A block ended: what follows starts on a line of its own.
        var pendingBreak = false

        /// Readies what is written next: whether it starts a line.
        mutating func beginLine() -> Bool {
            if pendingBreak, !lineStart { newline() }
            pendingBreak = false
            if lineStart, quote { out += "> " }
            return lineStart
        }

        mutating func newline() {
            out += "\n"
            lineStart = true
        }

        /// Something that isn't text (a mark, a link's brackets).
        mutating func raw(_ text: String) {
            guard !text.isEmpty else { return }
            _ = beginLine()
            out += text
            lineStart = false
        }

        mutating func text(_ text: String) {
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                if index > 0 {
                    pendingBreak = false
                    newline()
                }
                if line.isEmpty { continue }
                let atStart = beginLine()
                out += DiscordDialect.escape(line, lineStart: atStart)
                lineStart = false
            }
        }

        mutating func inlineCode(_ code: String) {
            guard !code.isEmpty else { return }
            raw(code.contains("`") ? "`` \(code) ``" : "`\(code)`")
        }

        /// `language`: what Discord colors the block as ("diff" only).
        mutating func block(_ code: String, language: String? = nil) {
            if !lineStart { newline() }
            pendingBreak = false
            let trimmed = code.trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
                .replacingOccurrences(of: "```", with: "`\u{200B}``")
            let lines = ["```" + (language ?? "")] + trimmed.components(separatedBy: "\n") + ["```"]
            for (index, line) in lines.enumerated() {
                if index > 0 { newline() }
                if quote { out += "> " }
                out += line
                lineStart = false
            }
            pendingBreak = true
        }
    }

    private static func mark(_ tag: Tag) -> String {
        switch tag {
        case .bold: return "**"
        case .italic: return "*"
        case .under: return "__"
        case .strike: return "~~"
        case .spoiler: return "||"
        default: return ""
        }
    }

    private static func web(_ href: String) -> Bool {
        (href.hasPrefix("https://") || href.hasPrefix("http://")) && !href.contains { $0.isWhitespace || $0 == ">" }
    }

    /// Telegram's HTML as Discord's markdown: <b> <i> <u> <s> <code> <pre>
    /// <blockquote> and <a href>, its entities read and the rest escaped.
    /// Links go in angle brackets, so Discord shows no preview of them.
    static func markdown(_ html: String) -> String {
        var writer = Writer()
        var code: String?
        var pre: String?
        var language: String?
        var links: [String?] = []
        for piece in pieces(fences(reworded(html))) {
            switch piece {
            case .text(let text):
                if pre != nil {
                    pre! += text
                } else if code != nil {
                    code! += text
                } else {
                    writer.text(text)
                }
            // In a block, <code> is only its language: a diff's stays, for its colors.
            case .open(.code, let kind) where pre != nil:
                if kind?.split(separator: " ").contains("language-diff") == true { language = "diff" }
            case .close(.code) where pre != nil:
                break
            case .open(.pre, _):
                pre = ""
                language = nil
            case .close(.pre):
                if let block = pre {
                    writer.block(block, language: language)
                    pre = nil
                    language = nil
                }
            case .open(.code, _):
                code = ""
            case .close(.code):
                if let inline = code {
                    writer.inlineCode(inline)
                    code = nil
                }
            case .open(.quote, _):
                if !writer.lineStart { writer.newline() }
                writer.pendingBreak = false
                writer.quote = true
            case .close(.quote):
                writer.quote = false
                writer.pendingBreak = true
            case .open(.link, let href):
                let kept = href.flatMap { web($0) ? $0 : nil }
                if kept != nil { writer.raw("[") }
                links.append(kept)
            case .close(.link):
                if let last = links.popLast(), let href = last { writer.raw("](<\(href)>)") }
            case .open(let tag, _), .close(let tag):
                writer.raw(mark(tag))
            }
        }
        // A tag left open still shows what it held.
        if let block = pre { writer.block(block, language: language) }
        if let inline = code { writer.inlineCode(inline) }
        return writer.out
    }

    /// Where text goes: in the message itself while it fits, else whole in an
    /// embed's description, so a message is never split.
    static func fit(_ text: String) -> (content: String?, description: String?) {
        if utf16Count(text) <= contentLimit { return (text, nil) }
        let (shown, left) = PhoneHTML.clip(text, utf16: embedLimit - 1)
        return (nil, left > 0 ? shown + "…" : shown)
    }

    // MARK: Buttons

    private static func clipped(_ text: String, _ limit: Int) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "·" }
        let (shown, left) = PhoneHTML.clip(text, utf16: limit - 1)
        return left > 0 ? shown + "…" : text
    }

    /// Telegram's inline keyboard as Discord's components: its rows while they
    /// fit (5 rows of 5 buttons at most), else the buttons 5 to a row, and past
    /// 25 a menu (or a few) to pick from. A button's data is its `custom_id`.
    static func components(_ keyboard: Any?) -> [[String: Any]] {
        let rows: [[(label: String, data: String)]] = (keyboard as? [Any] ?? []).map { row in
            (row as? [Any] ?? []).compactMap { item -> (label: String, data: String)? in
                guard let button = item as? [String: Any], let data = button["callback_data"] as? String else { return nil }
                return (button["text"] as? String ?? "", data)
            }
        }.filter { !$0.isEmpty }
        func button(_ item: (label: String, data: String)) -> [String: Any] {
            ["type": 2, "style": 2, "label": clipped(item.label, labelLimit), "custom_id": item.data]
        }
        func row(_ buttons: [[String: Any]]) -> [String: Any] { ["type": 1, "components": buttons] }
        if rows.count <= 5, rows.allSatisfy({ $0.count <= 5 }) {
            return rows.map { row($0.map(button)) }
        }
        let all = rows.flatMap { $0 }
        if all.count <= 25 {
            return chunks(all, 5).map { row($0.map(button)) }
        }
        return chunks(all, 25).prefix(5).enumerated().map { index, options in
            row([["type": 3, "custom_id": "menu:\(index)", "placeholder": "Choose…",
                  "options": options.map { ["label": clipped($0.label, optionLimit), "value": $0.data] }]])
        }
    }

    private static func chunks<T>(_ items: [T], _ size: Int) -> [[T]] {
        stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }

    // MARK: Calls

    /// What a call becomes on Discord's REST API.
    struct Request {
        let verb: String
        let path: String
        /// An object for most, a list for the commands.
        var json: Any?

        /// The channel the path names, if any.
        var channel: String? {
            let parts = path.split(separator: "?")[0].split(separator: "/")
            guard parts.count >= 2, parts[0] == "channels" else { return nil }
            return String(parts[1])
        }
    }

    /// What the transport knows that the call itself doesn't say.
    struct Target {
        /// The channel a message is in, when its id is known (edits, deletes, reactions).
        var channel: Int64?
        /// Marks a message as this computer's, to tell another one's apart.
        var nonce: String?
        /// The bot's application, for its commands and its interactions.
        var app: String?
        /// The interaction a tap came with, for an answer only its person sees.
        var token: String?
    }

    /// Where a message goes: its thread, else the chat.
    static func channel(of body: [String: Any]) -> Int64? {
        snow(body["message_thread_id"]) ?? snow(body["chat_id"])
    }

    private static func keyboard(_ body: [String: Any]) -> Any? {
        (body["reply_markup"] as? [String: Any])?["inline_keyboard"]
    }

    /// Discord draws a code block with room above it but none below, so buttons
    /// under one would touch it. An empty line (a zero-width space, which Discord
    /// doesn't trim) keeps them a line away, as the question is above the code.
    private static func spaced(_ content: String, buttons: Bool) -> String {
        guard buttons, content.hasSuffix("```"), utf16Count(content) + 2 <= contentLimit else { return content }
        return content + "\n\u{200B}"
    }

    /// A sendMessage's or an edit's body as Discord's message. Never pings
    /// anyone; a silent one doesn't push. An edit always says its components
    /// (Discord keeps old buttons otherwise) and its embeds.
    static func message(_ body: [String: Any], nonce: String?, edit: Bool) -> [String: Any] {
        let text = body["text"] as? String ?? ""
        let words = body["parse_mode"] as? String == "HTML" ? markdown(text) : escape(text, lineStart: true)
        let previewsOff = flag((body["link_preview_options"] as? [String: Any])?["is_disabled"])
            || flag(body["disable_web_page_preview"])
        var json: [String: Any] = ["allowed_mentions": ["parse": [String]()]]
        var flags = 0
        let components = components(keyboard(body))
        switch fit(words) {
        case (let content?, _):
            json["content"] = spaced(content, buttons: !components.isEmpty)
            if edit { json["embeds"] = [[String: Any]]() }
            if previewsOff { flags |= suppressEmbeds }
        case (nil, let description?):
            if edit { json["content"] = "" }
            json["embeds"] = [["description": description]]
        case (nil, nil):
            break
        }
        if !edit, flag(body["disable_notification"]) { flags |= silent }
        if edit || flags != 0 { json["flags"] = flags }
        if edit || !components.isEmpty { json["components"] = components }
        if let nonce { json["nonce"] = nonce }
        return json
    }

    /// An emoji in a reaction's address.
    private static func emojiPath(_ emoji: String) -> String {
        emoji.utf8.map { byte in
            byte < 0x80 && (Character(Unicode.Scalar(byte)).isLetter || Character(Unicode.Scalar(byte)).isNumber)
                ? String(Character(Unicode.Scalar(byte))) : String(format: "%%%02X", byte)
        }.joined()
    }

    /// A thread's name as Discord takes it.
    static func threadName(_ name: String) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return PhoneHTML.clip(name.isEmpty ? "Session" : name, utf16: nameLimit).text
    }

    /// A public thread, made where a private one can't be.
    static func publicThread(chat: Int64, name: String) -> Request {
        Request(verb: "POST", path: "/channels/\(chat)/threads",
                json: ["name": threadName(name), "type": publicThread, "auto_archive_duration": archiveAfter])
    }

    /// The commands as Discord's slash commands, in servers and in the bot's DMs.
    static func commands(_ list: Any?) -> [[String: Any]] {
        (list as? [[String: Any]] ?? []).compactMap { command in
            guard let name = command["command"] as? String else { return nil }
            return ["name": name.lowercased(), "description": clipped(command["description"] as? String ?? "", 100),
                    "type": 1, "contexts": [0, 1], "integration_types": [0]]
        }
    }

    /// What a Bot API call becomes; none for a call that needs no request
    /// (getUpdates, getFile, an answer to a tap with no words).
    static func request(_ method: String, _ body: [String: Any], target: Target = Target()) -> Request? {
        let messageChannel = target.channel ?? snow(body["chat_id"])
        let messageID = snow(body["message_id"])
        switch method {
        case "getMe":
            return Request(verb: "GET", path: "/users/@me", json: nil)
        case "sendMessage":
            guard let channel = channel(of: body) else { return nil }
            return Request(verb: "POST", path: "/channels/\(channel)/messages", json: message(body, nonce: target.nonce, edit: false))
        case "editMessageText":
            guard let channel = messageChannel, let messageID else { return nil }
            return Request(verb: "PATCH", path: "/channels/\(channel)/messages/\(messageID)", json: message(body, nonce: nil, edit: true))
        case "editMessageReplyMarkup":
            guard let channel = messageChannel, let messageID else { return nil }
            return Request(verb: "PATCH", path: "/channels/\(channel)/messages/\(messageID)",
                           json: ["components": components(keyboard(body))])
        case "deleteMessage":
            guard let channel = messageChannel, let messageID else { return nil }
            return Request(verb: "DELETE", path: "/channels/\(channel)/messages/\(messageID)", json: nil)
        case "sendChatAction":
            guard let channel = channel(of: body) else { return nil }
            return Request(verb: "POST", path: "/channels/\(channel)/typing", json: nil)
        case "setMessageReaction":
            guard let emoji = ((body["reaction"] as? [Any])?.first as? [String: Any])?["emoji"] as? String,
                  let channel = messageChannel, let messageID else { return nil }
            return Request(verb: "PUT", path: "/channels/\(channel)/messages/\(messageID)/reactions/\(emojiPath(emoji))/@me", json: nil)
        case "createForumTopic":
            guard let chat = snow(body["chat_id"]) else { return nil }
            return Request(verb: "POST", path: "/channels/\(chat)/threads",
                           json: ["name": threadName(body["name"] as? String ?? ""), "type": privateThread,
                                  "auto_archive_duration": archiveAfter, "invitable": true])
        case "editForumTopic":
            guard let thread = snow(body["message_thread_id"]) else { return nil }
            return Request(verb: "PATCH", path: "/channels/\(thread)", json: ["name": threadName(body["name"] as? String ?? "")])
        case "answerCallbackQuery":
            guard let text = (body["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  let app = target.app, let token = target.token else { return nil }
            return Request(verb: "POST", path: "/webhooks/\(app)/\(token)",
                           json: ["content": escape(text, lineStart: true), "flags": ephemeral,
                                  "allowed_mentions": ["parse": [String]()]])
        case "setMyCommands":
            guard let app = target.app else { return nil }
            return Request(verb: "PUT", path: "/applications/\(app)/commands", json: commands(body["commands"]))
        default:
            return nil
        }
    }

    /// A call with files (sendPhoto, sendDocument, sendMediaGroup) as one
    /// Discord message: where it goes, its `payload_json`, and its files.
    struct Form {
        let channel: Int64
        let payload: [String: Any]
        let files: [PhoneUpload]
    }

    /// The form's fields as text, the way a multipart form carries them.
    static func formFields(_ fields: [String: Any]) -> [String: String] {
        fields.compactMapValues { value in
            if let text = value as? String { return text }
            if let number = value as? NSNumber {
                return CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "true" : "false") : number.stringValue
            }
            return (try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    static func form(_ fields: [String: String], files: [PhoneUpload], nonce: String?) -> Form? {
        guard let channel = (fields["message_thread_id"] ?? fields["chat_id"]).flatMap({ Int64($0) }), channel > 0 else { return nil }
        let parts = files.prefix(10).enumerated().map { index, file in
            PhoneUpload(field: "files[\(index)]", name: file.name, mime: file.mime, data: file.data)
        }
        var payload: [String: Any] = ["attachments": parts.enumerated().map { ["id": $0.offset, "filename": $0.element.name] },
                                      "allowed_mentions": ["parse": [String]()]]
        if let caption = fields["caption"], !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let words = fields["parse_mode"] == "HTML" ? markdown(caption) : escape(caption, lineStart: true)
            payload["content"] = PhoneHTML.clip(words, utf16: contentLimit).text
        }
        if fields["disable_notification"] == "true" { payload["flags"] = silent }
        if let nonce { payload["nonce"] = nonce }
        return Form(channel: channel, payload: payload, files: parts)
    }

    // MARK: Errors

    /// What a failed call was about, so its error means the right thing.
    enum Scope: String {
        /// The linked channel (or DM) itself.
        case chat
        /// A session's thread.
        case thread
        /// A message: an edit, a delete, a reaction.
        case message
        case other
    }

    /// How long Discord asks to wait, in seconds: its body's, else its header's.
    static func retryAfter(_ body: [String: Any], header: String?) -> Double {
        let wait = (body["retry_after"] as? NSNumber)?.doubleValue
            ?? header.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) } ?? 5
        return max(0, wait)
    }

    /// What a Discord error means for the bridge: one of the fixed words it
    /// acts on, never Discord's own (the bridge reads "thread" and "chat not
    /// found" in them).
    static func failure(status: Int, body: [String: Any], scope: Scope, retryHeader: String?) -> PhoneFailure {
        let code = (body["code"] as? NSNumber)?.intValue ?? 0
        let refusedWith = { (words: String) in PhoneFailure.refused(status, words) }
        if status == 401 { return .unauthorized }
        if status == 429 || code == 20028 {
            let wait = retryAfter(body, header: retryHeader)
            return wait > longestWait ? .network : .tooMany(max(1, wait.rounded(.up)))
        }
        if (500...599).contains(status) || status < 400 { return .network }
        if code == 50013 { return .problem(PhoneProblem.missingAccess) }
        if code == 50007 { return refusedWith(blocked) }
        if code == 10003 || code == 50001 {
            switch scope {
            case .thread: return refusedWith(threadGone)
            case .chat: return refusedWith(chatGone)
            case .message: return refusedWith(messageGone)
            case .other: return code == 50001 ? .problem(PhoneProblem.missingAccess) : refusedWith(refused)
            }
        }
        if code == 10008 { return refusedWith(messageGone) }
        if code == 50083 { return refusedWith(archived) }
        if code == 160005 { return refusedWith(locked) }
        if status == 413 || code == 40005 { return refusedWith(tooBig) }
        switch code {
        case 50006: return refusedWith(empty)
        case 50024: return refusedWith(notForum)
        case 10062: return refusedWith(queryOld)
        case 50035: return refusedWith(invalid)
        default: return refusedWith(refused)
        }
    }

    // MARK: Events

    /// What the transport knows when an event comes, that the event doesn't say.
    struct Seen {
        /// The bot's own user, whose mention is taken out of what is written.
        var bot: Int64?
        /// The parent channel, when the event came from a thread of a text
        /// channel: the thread is then a thread of the chat.
        var parent: Int64?
        /// A message the person's next one answers (a prompt that asked for
        /// it), when it says no other.
        var sticky: Int64?
    }

    /// The pictures a session can take, as the bridge's photos.
    private static let photoTypes: Set<String> = ["image/png", "image/jpeg", "image/gif", "image/webp", "image/bmp"]

    /// JSON's null for a value that isn't there, as Discord's own JSON has it.
    private static func orNull(_ value: Any?) -> Any { value ?? NSNull() }

    private static func unsigned(_ value: Any?) -> NSNumber? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue >= 0,
              number.doubleValue == number.doubleValue.rounded(.down) else { return nil }
        return NSNumber(value: number.uint64Value)
    }

    /// The person as Telegram names them: `username` for Settings, the name
    /// they show as for the rest.
    private static func person(_ user: [String: Any]?) -> [String: Any] {
        let username = user?["username"] as? String ?? ""
        let global = (user?["global_name"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        return ["id": orNull(snow(user?["id"]).map { NSNumber(value: $0) }),
                "is_bot": NSNumber(value: user?["bot"] as? Bool ?? false),
                "username": username, "first_name": global ?? username]
    }

    /// Where an event happened, as Telegram puts it: the chat, and the thread in it.
    private static func place(_ channel: Int64, _ seen: Seen, into: inout [String: Any]) {
        if let parent = seen.parent {
            into["chat"] = ["id": NSNumber(value: parent), "type": "private"]
            into["message_thread_id"] = NSNumber(value: channel)
            into["is_topic_message"] = NSNumber(value: true)
        } else {
            into["chat"] = ["id": NSNumber(value: channel), "type": "private"]
        }
    }

    /// What is written, the bot's mention left out (linking writes `@bot CODE`).
    private static func withoutMention(_ content: String, bot: Int64?) -> String {
        guard let bot else { return content.trimmingCharacters(in: .whitespacesAndNewlines) }
        return content.replacingOccurrences(of: "<@\(bot)>", with: "").replacingOccurrences(of: "<@!\(bot)>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One attachment as Telegram's: a photo of a kind a session can take, a
    /// voice message, or a file.
    private static func attachment(_ file: [String: Any], voice: Bool) -> (kind: String, value: Any) {
        let url = file["url"] as? String ?? ""
        let kind = (file["content_type"] as? String ?? "").split(separator: ";", omittingEmptySubsequences: false).first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        let size = orNull(unsigned(file["size"]))
        if voice {
            let duration = ((file["duration_secs"] as? NSNumber)?.doubleValue ?? 0).rounded()
            return ("voice", ["file_id": url, "duration": NSNumber(value: UInt64(max(0, duration))), "mime_type": kind,
                              "file_size": size] as [String: Any])
        }
        if photoTypes.contains(kind) {
            return ("photo", [["file_id": url, "file_unique_id": orNull(file["id"]),
                               "width": unsigned(file["width"]) ?? NSNumber(value: 0),
                               "height": unsigned(file["height"]) ?? NSNumber(value: 0), "file_size": size] as [String: Any]])
        }
        return ("document", ["file_id": url, "file_name": orNull(file["filename"]), "mime_type": kind,
                             "file_size": size] as [String: Any])
    }

    /// A MESSAGE_CREATE as the Telegram messages it reads as: one, or one per
    /// file sharing a `media_group_id` (an album, its words with the first
    /// and only the first carrying the message's id, so a 👍 goes once).
    /// Only what people write counts (types 0 and 19); a bot's or a
    /// webhook's message says it is a bot's.
    static func messages(_ event: [String: Any], seen: Seen) -> [[String: Any]] {
        let kind = (event["type"] as? NSNumber)?.intValue ?? 0
        guard let id = snow(event["id"]), let channel = snow(event["channel_id"]), kind == 0 || kind == 19 else { return [] }
        var from = person(event["author"] as? [String: Any])
        if let hook = event["webhook_id"], !(hook is NSNull) { from["is_bot"] = NSNumber(value: true) }
        var base: [String: Any] = ["message_id": NSNumber(value: id), "date": NSNumber(value: madeAt(id)), "from": from]
        place(channel, seen, into: &base)
        let reference = event["message_reference"] as? [String: Any]
        let replied = snow(reference?["message_id"]).flatMap { ((reference?["type"] as? NSNumber)?.intValue ?? 0) == 0 ? $0 : nil }
        if let reply = replied ?? seen.sticky { base["reply_to_message"] = ["message_id": NSNumber(value: reply)] }
        let text = withoutMention(event["content"] as? String ?? "", bot: seen.bot)
        let voice = ((event["flags"] as? NSNumber)?.intValue ?? 0) & voiceMessage != 0
        let files = (event["attachments"] as? [[String: Any]] ?? []).filter { !($0["url"] as? String ?? "").isEmpty }
            .map { attachment($0, voice: voice) }
        guard !files.isEmpty else {
            base["text"] = text
            return [base]
        }
        let group = files.count > 1 ? String(id) : nil
        return files.enumerated().map { index, file in
            var message = base
            message[file.kind] = file.value
            if let group { message["media_group_id"] = group }
            if index == 0 {
                if !text.isEmpty { message["caption"] = text }
            } else {
                message["message_id"] = nil
                message["reply_to_message"] = nil
            }
            return message
        }
    }

    /// An INTERACTION_CREATE as an update: a tap on a button (or a pick in a
    /// menu) as a `callback_query`, a slash command as the message `/name`.
    /// The transport answers Discord itself, at once.
    static func interaction(_ event: [String: Any], seen: Seen) -> [String: Any]? {
        let member = (event["member"] as? [String: Any])?["user"] as? [String: Any]
        let user = member ?? event["user"] as? [String: Any]
        guard let channel = snow(event["channel_id"]) ?? snow((event["channel"] as? [String: Any])?["id"]),
              let id = snow(event["id"]), let kind = (event["type"] as? NSNumber)?.intValue else { return nil }
        switch kind {
        case 3:
            // A button, or a menu.
            let data = event["data"] as? [String: Any]
            let picked = (data?["component_type"] as? NSNumber)?.intValue == 3
                ? (data?["values"] as? [Any])?.first as? String : data?["custom_id"] as? String
            guard let picked, let tapped = snow((event["message"] as? [String: Any])?["id"]) else { return nil }
            var message: [String: Any] = ["message_id": NSNumber(value: tapped)]
            place(channel, seen, into: &message)
            return ["callback_query": ["id": String(id), "from": person(user), "message": message, "data": picked,
                                       "chat_instance": ""] as [String: Any]]
        case 2:
            // A slash command.
            guard let name = (event["data"] as? [String: Any])?["name"] as? String else { return nil }
            var message: [String: Any] = ["message_id": NSNumber(value: id), "date": NSNumber(value: madeAt(id)),
                                          "from": person(user), "text": "/" + name]
            place(channel, seen, into: &message)
            return ["message": message]
        default:
            return nil
        }
    }
}
