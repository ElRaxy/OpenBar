// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

// Discord as a phone channel (#497): the phone bridge speaks Telegram's Bot
// API, and DiscordAPI answers it through Discord's REST API and Gateway.
// What needs no network lives here: Telegram's HTML in Discord's markdown,
// a keyboard as Discord's components, a call as a REST request, Discord's
// events as Telegram's updates and Discord's errors as the failures the
// bridge already tells apart. Windows and Linux do the same in
// `windows/src-tauri/src/phone/discord/dialect.rs`, both checked against
// `windows/src-tauri/src/phone/discord_cases.json`.

enum DiscordDialect {
    /// The longest message text Discord takes.
    static let contentLimit = 2000
    /// An embed's description, where a longer text goes instead of a second message.
    static let embedLimit = 4096
    /// A button's label.
    static let labelLimit = 80
    /// A thread's name.
    static let nameLimit = 100
    /// Rows of components a message may carry, and buttons a row.
    static let rows = 5
    static let perRow = 5
    /// SUPPRESS_NOTIFICATIONS: delivered without a push, Discord's @silent.
    static let silentFlag = 4096
    /// EPHEMERAL: only the person who tapped sees it.
    static let ephemeralFlag = 64
    /// IS_VOICE_MESSAGE on a message.
    static let voiceFlag = 8192
    /// A private thread, and a public one where private ones can't be made.
    static let privateThread = 12
    static let publicThread = 11
    /// A week without messages before a thread is put away.
    static let archiveMinutes = 10080
    /// Mention the linked person on messages that ring, so a phone surely
    /// sounds. Off: being a member of the session's thread is enough.
    static let mentionOnRing = false

    // MARK: Text

    /// Characters Discord's markdown reads as marks, escaped in plain text.
    static func escape(_ text: String) -> String {
        var out = ""
        for character in text {
            if "\\*_~`|>[]".contains(character) { out.append("\\") }
            out.append(character)
        }
        return out
    }

    /// Telegram's HTML (what the bridge writes) in Discord's markdown:
    /// <b> <i> <s> <u> <code> <pre> <blockquote> <a href> and the entities.
    /// Lines that are each one <code> run (fenced code the bridge took
    /// apart) come back together as one block.
    static func markdown(_ html: String) -> String {
        render(parse(joinedCode(html)), raw: false)
    }

    /// A message's text for Discord: as its content, or in an embed's
    /// description once it's longer than a message may be, so it never
    /// splits in two. Both keys always, so an edit clears the other one.
    static func body(_ html: String) -> [String: Any] {
        let text = markdown(html)
        guard text.utf16.count > contentLimit else { return ["content": text, "embeds": [[String: Any]]()] }
        let (shown, left) = PhoneHTML.clip(text, utf16: embedLimit - 1)
        return ["content": "", "embeds": [["description": left > 0 ? shown + "…" : shown]]]
    }

    /// Nobody is pinged unless named here.
    static func mentions(_ users: [Int64] = []) -> [String: Any] {
        ["parse": [String](), "users": users.map(String.init)]
    }

    private indirect enum Node {
        case text(String)
        case element(String, [String: String], [Node])
    }

    /// Runs of lines that are each a whole <code>…</code> as one <pre>.
    private static func joinedCode(_ html: String) -> String {
        func inner(_ line: String) -> String? {
            guard line.hasPrefix("<code>"), line.hasSuffix("</code>"), line.count >= 13 else { return nil }
            let body = String(line.dropFirst(6).dropLast(7))
            return body.contains("<code>") || body.contains("</code>") ? nil : body
        }
        let lines = html.components(separatedBy: "\n")
        var out: [String] = []
        var at = 0
        while at < lines.count {
            guard inner(lines[at]) != nil else {
                out.append(lines[at])
                at += 1
                continue
            }
            var end = at
            var next = at + 1
            while next < lines.count, inner(lines[next]) != nil || lines[next].isEmpty {
                if inner(lines[next]) != nil { end = next }
                next += 1
            }
            out.append("<pre>" + lines[at...end].map { inner($0) ?? "" }.joined(separator: "\n") + "</pre>")
            at = end + 1
        }
        return out.joined(separator: "\n")
    }

    /// A forgiving parse: a tag left open closes at the end, a stray closing
    /// tag is dropped.
    private static func parse(_ html: String) -> [Node] {
        var stack: [(name: String, attributes: [String: String], children: [Node])] = [("", [:], [])]
        var text = ""
        func flush() {
            if !text.isEmpty { stack[stack.count - 1].children.append(.text(decode(text))) }
            text = ""
        }
        var index = html.startIndex
        while index < html.endIndex {
            let character = html[index]
            guard character == "<", let close = html[index...].firstIndex(of: ">") else {
                text.append(character)
                index = html.index(after: index)
                continue
            }
            let tag = html[html.index(after: index)..<close]
            index = html.index(after: close)
            let closing = tag.hasPrefix("/")
            let words = (closing ? tag.dropFirst() : tag).split(maxSplits: 1, whereSeparator: \.isWhitespace)
            let name = words.first.map { $0.lowercased() } ?? ""
            guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0 == "-" }) else {
                // Not a tag after all: the text as it was.
                text += "<" + tag + ">"
                continue
            }
            flush()
            if closing {
                guard let open = stack.lastIndex(where: { $0.name == name }), open > 0 else { continue }
                while stack.count > open {
                    let done = stack.removeLast()
                    stack[stack.count - 1].children.append(.element(done.name, done.attributes, done.children))
                }
            } else if name == "br" {
                stack[stack.count - 1].children.append(.text("\n"))
            } else {
                stack.append((name, attributes(words.count > 1 ? String(words[1]) : ""), []))
            }
        }
        flush()
        while stack.count > 1 {
            let done = stack.removeLast()
            stack[stack.count - 1].children.append(.element(done.name, done.attributes, done.children))
        }
        return stack[0].children
    }

    private static func attributes(_ text: String) -> [String: String] {
        var found: [String: String] = [:]
        let pattern = #"([A-Za-z-]+)\s*=\s*"([^"]*)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return found }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let key = Range(match.range(at: 1), in: text), let value = Range(match.range(at: 2), in: text) else { continue }
            found[text[key].lowercased()] = decode(String(text[value]))
        }
        return found
    }

    /// HTML's entities as the characters they stand for.
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "&", let end = text[index...].firstIndex(of: ";"),
               text.distance(from: index, to: end) <= 10 {
                let name = String(text[text.index(after: index)..<end])
                var scalar: Unicode.Scalar?
                switch name {
                case "amp": scalar = "&"
                case "lt": scalar = "<"
                case "gt": scalar = ">"
                case "quot": scalar = "\""
                case "apos": scalar = "'"
                default:
                    if name.hasPrefix("#x") || name.hasPrefix("#X") {
                        scalar = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init)
                    } else if name.hasPrefix("#") {
                        scalar = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init)
                    }
                }
                if let scalar {
                    out.unicodeScalars.append(scalar)
                    index = text.index(after: end)
                    continue
                }
            }
            out.append(text[index])
            index = text.index(after: index)
        }
        return out
    }

    private static func plainText(_ nodes: [Node]) -> String {
        nodes.map { node -> String in
            switch node {
            case .text(let text): return text
            case .element(_, _, let children): return plainText(children)
            }
        }.joined()
    }

    private static func render(_ nodes: [Node], raw: Bool) -> String {
        var out = ""
        for node in nodes {
            switch node {
            case .text(let text):
                out += raw ? text : escape(text)
            case .element(let name, let attributes, let children):
                out += element(name, attributes, children, after: out)
            }
        }
        return out
    }

    private static func element(_ name: String, _ attributes: [String: String], _ children: [Node], after out: String) -> String {
        func wrap(_ mark: String) -> String {
            let inner = render(children, raw: false)
            return inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? inner : mark + inner + mark
        }
        switch name {
        case "b", "strong": return wrap("**")
        case "i", "em": return wrap("*")
        case "s", "strike", "del": return wrap("~~")
        case "u", "ins": return wrap("__")
        case "tg-spoiler": return wrap("||")
        case "span": return attributes["class"] == "tg-spoiler" ? wrap("||") : render(children, raw: false)
        case "code":
            let code = plainText(children)
            guard !code.isEmpty else { return "" }
            // A backtick inside can't be escaped; doubled marks with spaces hold it.
            return code.contains("`") ? "`` " + code + " ``" : "`" + code + "`"
        case "pre":
            var language = ""
            if case .element("code", let inner, _)? = children.first, children.count == 1,
               let kind = inner["class"], kind.hasPrefix("language-") {
                language = String(kind.dropFirst("language-".count)).filter { $0.isLetter || $0.isNumber || "+-_#".contains($0) }
            }
            let code = plainText(children).replacingOccurrences(of: "```", with: "`\u{200B}``")
            let lead = out.isEmpty || out.hasSuffix("\n") ? "" : "\n"
            return lead + "```" + language + "\n" + code + (code.hasSuffix("\n") ? "" : "\n") + "```"
        case "blockquote":
            let inner = render(children, raw: false).trimmingCharacters(in: .newlines)
            let lead = out.isEmpty || out.hasSuffix("\n") ? "" : "\n"
            return lead + inner.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
        case "a":
            let label = render(children, raw: false)
            guard let href = attributes["href"], href.hasPrefix("https://") || href.hasPrefix("http://") else { return label }
            let url = href.replacingOccurrences(of: ">", with: "%3E").replacingOccurrences(of: " ", with: "%20")
            let shown = plainText(children)
            // Angle brackets keep Discord from adding the page's preview.
            return shown.isEmpty || shown == href ? "<\(url)>" : "[\(label)](<\(url)>)"
        default:
            return render(children, raw: false)
        }
    }

    // MARK: Buttons

    /// A Telegram keyboard as Discord's components: rows of at most five
    /// buttons, at most five rows, repacked when there are more rows; past
    /// twenty-five buttons one menu to pick from. Empty when there are none,
    /// which on an edit takes the old buttons away.
    static func components(_ markup: Any?) -> [[String: Any]] {
        guard let keyboard = (markup as? [String: Any])?["inline_keyboard"] as? [[[String: Any]]] else { return [] }
        let buttons = keyboard.map { $0.compactMap(button) }.filter { !$0.isEmpty }
        let all = buttons.flatMap { $0 }
        guard !all.isEmpty else { return [] }
        guard all.count <= rows * perRow else { return [menu(keyboard.flatMap { $0 })] }
        var packed = buttons.flatMap { chunks($0, perRow) }
        if packed.count > rows { packed = chunks(all, perRow) }
        return packed.map { ["type": 1, "components": $0] }
    }

    private static func chunks(_ items: [[String: Any]], _ size: Int) -> [[[String: Any]]] {
        stride(from: 0, to: items.count, by: size).map { Array(items[$0..<min($0 + size, items.count)]) }
    }

    private static func label(_ text: String, _ limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "·" }
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit - 1)) + "…"
    }

    private static func button(_ button: [String: Any]) -> [String: Any]? {
        let text = button["text"] as? String ?? ""
        if let data = button["callback_data"] as? String, !data.isEmpty {
            return ["type": 2, "style": 2, "label": label(text, labelLimit), "custom_id": data]
        }
        if let url = button["url"] as? String, url.hasPrefix("https://") {
            return ["type": 2, "style": 5, "label": label(text, labelLimit), "url": url]
        }
        return nil
    }

    private static func menu(_ buttons: [[String: Any]]) -> [String: Any] {
        let options = buttons.compactMap { button -> [String: Any]? in
            guard let data = button["callback_data"] as? String, !data.isEmpty else { return nil }
            return ["label": label(button["text"] as? String ?? "", 100), "value": data]
        }.prefix(25)
        return ["type": 1, "components": [["type": 3, "custom_id": "menu", "placeholder": "Pick one",
                                           "options": Array(options)]]]
    }

    // MARK: Requests

    /// A REST call: its verb, its path under the API's address and its JSON.
    struct Request {
        let verb: String
        let path: String
        /// An object for most, a list for the commands.
        var json: Any?

        /// The channel it goes to, when the path names one.
        var channel: String? {
            let parts = path.split(separator: "/")
            guard parts.count >= 2, parts[0] == "channels" else { return nil }
            return String(parts[1])
        }
    }

    /// What a request needs to know of earlier ones.
    struct Place {
        /// The channel a message the bridge names is in, when it was seen.
        var channelOf: (Int64) -> Int64? = { _ in nil }
        /// The linked person, mentioned on messages that ring when that's on.
        var mention: Int64?
    }

    static func int(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let text = value as? String { return Int64(text) }
        return nil
    }

    private static func truthy(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let text = value as? String { return text == "true" }
        return false
    }

    /// A message's fields for a new message or an edit of its text.
    private static func messageBody(_ body: [String: Any], text key: String, place: Place, edit: Bool) -> [String: Any] {
        var json = Self.body(body[key] as? String ?? "")
        json["components"] = components(body["reply_markup"])
        let silent = truthy(body["disable_notification"])
        var users: [Int64] = []
        if !edit, mentionOnRing, !silent, let user = place.mention, var content = json["content"] as? String, !content.isEmpty {
            content = "<@\(user)> " + content
            json["content"] = String(content.utf16.count > contentLimit ? content.prefix(contentLimit) : content[...])
            users = [user]
        }
        json["allowed_mentions"] = mentions(users)
        if !edit, silent { json["flags"] = silentFlag }
        return json
    }

    /// The channel a message goes to: its thread when it names one, else the chat.
    private static func target(_ body: [String: Any]) -> Int64? {
        int(body["message_thread_id"]) ?? int(body["chat_id"])
    }

    /// Where an existing message is: where it was seen, else the chat named.
    private static func home(_ body: [String: Any], place: Place) -> Int64? {
        guard let message = int(body["message_id"]) else { return nil }
        return place.channelOf(message) ?? int(body["chat_id"])
    }

    /// A Bot API method with its fields as the REST request that does the
    /// same; nil for one that needs no request (or several, which DiscordAPI
    /// makes itself: getMe, getUpdates, getFile, setMyCommands, answerCallbackQuery).
    static func request(_ method: String, _ body: [String: Any], place: Place = Place()) -> Request? {
        switch method {
        case "sendMessage":
            guard let channel = target(body) else { return nil }
            return Request(verb: "POST", path: "channels/\(channel)/messages",
                           json: messageBody(body, text: "text", place: place, edit: false))
        case "editMessageText":
            guard let channel = home(body, place: place), let message = int(body["message_id"]) else { return nil }
            return Request(verb: "PATCH", path: "channels/\(channel)/messages/\(message)",
                           json: messageBody(body, text: "text", place: place, edit: true))
        case "editMessageReplyMarkup":
            guard let channel = home(body, place: place), let message = int(body["message_id"]) else { return nil }
            return Request(verb: "PATCH", path: "channels/\(channel)/messages/\(message)",
                           json: ["components": components(body["reply_markup"])])
        case "deleteMessage":
            guard let channel = home(body, place: place), let message = int(body["message_id"]) else { return nil }
            return Request(verb: "DELETE", path: "channels/\(channel)/messages/\(message)", json: nil)
        case "setMessageReaction":
            guard let channel = home(body, place: place), let message = int(body["message_id"]),
                  let emoji = (body["reaction"] as? [[String: Any]])?.first?["emoji"] as? String,
                  let encoded = emoji.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
            return Request(verb: "PUT", path: "channels/\(channel)/messages/\(message)/reactions/\(encoded)/@me", json: nil)
        case "sendChatAction":
            guard let channel = target(body) else { return nil }
            return Request(verb: "POST", path: "channels/\(channel)/typing", json: nil)
        case "createForumTopic":
            guard let chat = int(body["chat_id"]) else { return nil }
            return Request(verb: "POST", path: "channels/\(chat)/threads",
                           json: ["name": threadName(body["name"] as? String ?? ""), "type": privateThread,
                                  "auto_archive_duration": archiveMinutes, "invitable": false])
        case "editForumTopic":
            guard let thread = int(body["message_thread_id"]) else { return nil }
            return Request(verb: "PATCH", path: "channels/\(thread)", json: ["name": threadName(body["name"] as? String ?? "")])
        default:
            return nil
        }
    }

    /// A thread's name as Discord takes it: one line, at most 100 characters.
    static func threadName(_ name: String) -> String {
        let line = name.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return "Session" }
        return line.count > nameLimit ? String(line.prefix(nameLimit - 1)) + "…" : line
    }

    /// A message with files: the JSON part's fields, for sendPhoto,
    /// sendDocument (one file) and sendMediaGroup (an album's files in one message).
    static func upload(_ method: String, _ fields: [String: Any], names: [String], place: Place = Place()) -> Request? {
        guard ["sendPhoto", "sendDocument", "sendMediaGroup"].contains(method), let channel = target(fields) else { return nil }
        var json = method == "sendMediaGroup" ? ["content": "", "embeds": [[String: Any]]()] : Self.body(fields["caption"] as? String ?? "")
        // A caption has no room for an embed: the files carry it, cut to a message.
        if let embeds = json["embeds"] as? [[String: Any]], let long = embeds.first?["description"] as? String {
            json["content"] = PhoneHTML.clip(long, utf16: contentLimit - 1).text + "…"
            json["embeds"] = [[String: Any]]()
        }
        json["attachments"] = names.enumerated().map { ["id": $0.offset, "filename": $0.element] }
        json["allowed_mentions"] = mentions()
        if truthy(fields["disable_notification"]) { json["flags"] = silentFlag }
        return Request(verb: "POST", path: "channels/\(channel)/messages", json: json)
    }

    /// A message Discord made, as the bridge reads Telegram's: its id and chat.
    static func sent(_ message: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        if let id = int(message["id"]) { out["message_id"] = NSNumber(value: id) }
        if let channel = int(message["channel_id"]) { out["chat"] = ["id": NSNumber(value: channel)] }
        return out
    }

    // MARK: Events

    /// What the event reader knows when it turns an event into an update.
    struct Seen {
        /// The bot's own user id.
        var bot: String?
        /// The linked chat, once getMe named it.
        var linked: Int64?
        /// The channel a thread belongs to, for threads seen so far.
        var parent: [String: String] = [:]
    }

    /// When a snowflake was made, in seconds since 1970.
    static func time(of snowflake: String) -> Double? {
        guard let id = UInt64(snowflake) else { return nil }
        return Double((id >> 22) + 1_420_070_400_000) / 1000
    }

    private static func seconds(_ iso: String?) -> Double? {
        guard let iso else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: iso) { return date.timeIntervalSince1970 }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: iso)?.timeIntervalSince1970
    }

    /// The person as Telegram's `from`.
    static func user(_ user: [String: Any]?, webhook: Bool = false) -> [String: Any]? {
        guard let user, let id = int(user["id"]) else { return nil }
        var from: [String: Any] = ["id": NSNumber(value: id), "is_bot": NSNumber(value: webhook || truthy(user["bot"]))]
        let username = user["username"] as? String ?? ""
        let shown = (user["global_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? username
        from["first_name"] = shown
        if !username.isEmpty { from["username"] = username }
        return from
    }

    /// Where a message is as the bridge sees it: the chat (a thread's own
    /// channel), its thread, and whether it's the linked chat or a DM, which
    /// the bridge reads as Telegram's private chat.
    static func chat(channel: String, guild: Bool, seen: Seen) -> (chat: [String: Any], thread: Int64?)? {
        guard let id = Int64(channel) else { return nil }
        var chatID = id
        var thread: Int64?
        if let parent = seen.parent[channel].flatMap({ Int64($0) }) {
            chatID = parent
            thread = id
        }
        let mine = !guild || seen.linked == nil || seen.linked == chatID
        return (["id": NSNumber(value: chatID), "type": mine ? "private" : "supergroup"], thread)
    }

    /// MESSAGE_CREATE as Telegram's messages: one, or one per picture when
    /// it carries several (an album, the words with the first). None for
    /// kinds of message that aren't someone writing.
    static func messages(_ event: [String: Any], seen: Seen) -> [[String: Any]] {
        let type = (event["type"] as? NSNumber)?.intValue ?? 0
        guard type == 0 || type == 19, let channel = event["channel_id"] as? String, let id = int(event["id"]),
              let place = chat(channel: channel, guild: event["guild_id"] != nil, seen: seen),
              let from = user(event["author"] as? [String: Any], webhook: event["webhook_id"] != nil) else { return [] }
        var base: [String: Any] = ["message_id": NSNumber(value: id), "from": from, "chat": place.chat,
                                   "date": NSNumber(value: seconds(event["timestamp"] as? String) ?? time(of: String(id)) ?? 0)]
        if let thread = place.thread {
            base["message_thread_id"] = NSNumber(value: thread)
            base["is_topic_message"] = NSNumber(value: true)
        }
        if let reference = event["message_reference"] as? [String: Any], (reference["type"] as? NSNumber)?.intValue ?? 0 == 0,
           let replied = int(reference["message_id"]) {
            base["reply_to_message"] = ["message_id": NSNumber(value: replied)]
        }
        var text = event["content"] as? String ?? ""
        if let bot = seen.bot { text = strippingMention(text, of: bot) }
        let files = event["attachments"] as? [[String: Any]] ?? []
        let flags = (event["flags"] as? NSNumber)?.intValue ?? 0
        guard !files.isEmpty else {
            base["text"] = text
            return [base]
        }
        let pictures = files.filter { ($0["content_type"] as? String)?.hasPrefix("image/") == true }
        var out: [[String: Any]] = []
        if pictures.count > 1 {
            for (index, picture) in pictures.enumerated() {
                var message = base
                message["photo"] = [photo(picture)]
                message["media_group_id"] = String(id)
                if index == 0, !text.isEmpty { message["caption"] = text }
                out.append(message)
            }
        } else if let picture = pictures.first {
            var message = base
            message["photo"] = [photo(picture)]
            if !text.isEmpty { message["caption"] = text }
            out.append(message)
        }
        for file in files where !pictures.contains(where: { $0["id"] as? String == file["id"] as? String }) {
            var message = base
            let voice = flags & voiceFlag != 0 || file["waveform"] != nil
            var item: [String: Any] = ["file_id": file["url"] as? String ?? "",
                                       "file_unique_id": file["id"] as? String ?? "",
                                       "file_size": NSNumber(value: (file["size"] as? NSNumber)?.intValue ?? 0)]
            if let mime = file["content_type"] as? String { item["mime_type"] = mime }
            if voice {
                item["duration"] = NSNumber(value: (file["duration_secs"] as? NSNumber)?.doubleValue ?? 0)
                message["voice"] = item
            } else {
                item["file_name"] = file["filename"] as? String ?? "file"
                message["document"] = item
            }
            if out.isEmpty, !text.isEmpty { message["caption"] = text }
            out.append(message)
        }
        return out
    }

    private static func photo(_ file: [String: Any]) -> [String: Any] {
        var size: [String: Any] = ["file_id": file["url"] as? String ?? "", "file_unique_id": file["id"] as? String ?? ""]
        for key in ["width", "height", "size"] {
            if let value = file[key] as? NSNumber { size[key == "size" ? "file_size" : key] = value }
        }
        return size
    }

    /// The text without a leading mention of the bot, as when the code is
    /// sent as `@Bot CODE`.
    static func strippingMention(_ text: String, of bot: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        for mark in ["<@\(bot)>", "<@!\(bot)>"] where trimmed.hasPrefix(mark) {
            return String(trimmed.dropFirst(mark.count)).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    /// Whether a person's message came without anything in it: Discord
    /// hides the words from a bot without Message Content Intent.
    static func emptied(_ event: [String: Any]) -> Bool {
        let author = event["author"] as? [String: Any]
        guard (event["type"] as? NSNumber)?.intValue ?? 0 == 0, !truthy(author?["bot"]), event["webhook_id"] == nil else { return false }
        for key in ["attachments", "embeds", "sticker_items", "components"] where !((event[key] as? [Any]) ?? []).isEmpty {
            return false
        }
        return (event["content"] as? String ?? "").isEmpty && event["poll"] == nil && event["message_snapshots"] == nil
    }

    /// A button tapped (INTERACTION_CREATE of a component) as Telegram's
    /// callback_query; nil for anything else.
    static func callback(_ event: [String: Any], seen: Seen) -> [String: Any]? {
        guard (event["type"] as? NSNumber)?.intValue == 3, let id = event["id"] as? String,
              let data = event["data"] as? [String: Any],
              let channel = event["channel_id"] as? String ?? (event["channel"] as? [String: Any])?["id"] as? String,
              let place = chat(channel: channel, guild: event["guild_id"] != nil, seen: seen),
              let from = user(((event["member"] as? [String: Any])?["user"] as? [String: Any]) ?? event["user"] as? [String: Any]),
              let pressed = (data["values"] as? [String])?.first ?? data["custom_id"] as? String else { return nil }
        var message: [String: Any] = ["chat": place.chat]
        if let tapped = int((event["message"] as? [String: Any])?["id"]) { message["message_id"] = NSNumber(value: tapped) }
        if let thread = place.thread {
            message["message_thread_id"] = NSNumber(value: thread)
            message["is_topic_message"] = NSNumber(value: true)
        }
        return ["id": id, "from": from, "message": message, "data": pressed]
    }

    /// A slash command (INTERACTION_CREATE of a command) as the message
    /// that would type it: `/new`, `/sessions`; nil for anything else.
    static func command(_ event: [String: Any], seen: Seen) -> [String: Any]? {
        guard (event["type"] as? NSNumber)?.intValue == 2, let id = event["id"] as? String, let number = Int64(id),
              let name = (event["data"] as? [String: Any])?["name"] as? String,
              let channel = event["channel_id"] as? String ?? (event["channel"] as? [String: Any])?["id"] as? String,
              let place = chat(channel: channel, guild: event["guild_id"] != nil, seen: seen),
              let from = user(((event["member"] as? [String: Any])?["user"] as? [String: Any]) ?? event["user"] as? [String: Any])
        else { return nil }
        var message: [String: Any] = ["message_id": NSNumber(value: number), "from": from, "chat": place.chat,
                                      "date": NSNumber(value: time(of: id) ?? 0), "text": "/" + name]
        if let thread = place.thread {
            message["message_thread_id"] = NSNumber(value: thread)
            message["is_topic_message"] = NSNumber(value: true)
        }
        return message
    }

    /// The bridge's commands as Discord's slash commands, usable on a
    /// server and in the bot's DM.
    static func commands(_ list: Any?) -> [[String: Any]] {
        (list as? [[String: Any]] ?? []).compactMap { command in
            guard let name = command["command"] as? String, !name.isEmpty else { return nil }
            let description = label(command["description"] as? String ?? name, 100)
            return ["name": name.lowercased(), "description": description, "type": 1, "contexts": [0, 1],
                    "integration_types": [0]]
        }
    }

    /// Whether the registered commands are already these, by name and description.
    static func sameCommands(_ registered: [[String: Any]], _ wanted: [[String: Any]]) -> Bool {
        func key(_ list: [[String: Any]]) -> [String] {
            list.map { "\($0["name"] as? String ?? "")\u{1}\($0["description"] as? String ?? "")" }.sorted()
        }
        return key(registered) == key(wanted)
    }

    // MARK: Errors

    /// What a failed request was aimed at, which decides what its error means.
    enum Target {
        /// The linked chat itself.
        case chat
        /// A session's thread.
        case thread
        /// Anything else: a message, a reaction, the bot.
        case other
    }

    /// Discord's error as the failure the bridge tells apart. The words are
    /// fixed ones the bridge already looks for (a lost thread, a blocked
    /// chat), never Discord's own, which could name a thread by accident.
    static func failure(status: Int, code: Int?, retryAfter: Double?, target: Target) -> PhoneFailure {
        switch status {
        case 401: return .unauthorized
        case 429:
            let wait = max(1, (retryAfter ?? 5).rounded(.up))
            // A long wait can't hold the bridge's queue: the next look tries again.
            return wait > 5 ? .network : .tooMany(wait)
        case 500...: return .network
        default: break
        }
        switch code {
        case 50013: return .problem(PhoneProblem.missingAccess)
        case 10003, 50001:
            switch target {
            case .thread: return .refused(400, "message thread not found")
            case .chat: return .refused(400, "chat not found")
            case .other: return .refused(400, "not found")
            }
        case 50007: return .refused(403, "bot was blocked by the user")
        case 50083: return .refused(400, target == .thread ? "message thread not found" : "archived")
        case 10008: return .refused(400, "message not found")
        default: return .refused(status == 0 ? 400 : status, "bad request")
        }
    }
}
