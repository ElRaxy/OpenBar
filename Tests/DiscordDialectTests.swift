// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Discord as a phone channel (#497): the dialect against the cases Windows
/// and Linux check too, and what tells the channels apart.
enum DiscordDialectTests {
    static let casesPath = "windows/src-tauri/src/phone/discord_cases.json"

    /// JSON as one string, keys sorted, so two values compare as JSON does.
    static func canonical(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "null" }
        return (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "<not JSON: \(value)>"
    }

    static func run(_ suite: TestSuite) {
        guard let data = FileManager.default.contents(atPath: casesPath),
              let cases = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            suite.run("discord: shared cases") { suite.expect(false, "discord cases readable at \(casesPath)") }
            return
        }
        func section(_ name: String) -> [[String: Any]] {
            let part = cases[name] as? [String: Any]
            suite.expect(!(part?["about"] as? String ?? "").isEmpty, "section \(name) says what it is")
            return part?["cases"] as? [[String: Any]] ?? []
        }
        func name(_ item: [String: Any]) -> String { item["name"] as? String ?? "?" }

        suite.run("discord: Telegram's HTML as Discord's markdown") {
            let items = section("html")
            for item in items {
                let got = DiscordDialect.markdown(item["html"] as? String ?? "")
                suite.expect(got == item["expect"] as? String, "html \(name(item)): got \(got.debugDescription)")
            }
            suite.expect(items.count >= 12, "html cases: \(items.count)")
        }

        suite.run("discord: keyboards as components") {
            let items = section("keyboards")
            for item in items {
                let got = canonical(DiscordDialect.components(item["keyboard"]))
                suite.expect(got == canonical(item["expect"]), "keyboard \(name(item)): got \(got)")
            }
            suite.expect(items.count >= 4, "keyboard cases: \(items.count)")
        }

        suite.run("discord: calls as REST requests") {
            let items = section("requests")
            for item in items {
                let context = item["context"] as? [String: Any] ?? [:]
                let target = DiscordDialect.Target(channel: DiscordDialect.snow(context["channel"]),
                                                   nonce: context["nonce"] as? String, app: context["app"] as? String,
                                                   token: context["token"] as? String)
                let got = DiscordDialect.request(item["method"] as? String ?? "", item["body"] as? [String: Any] ?? [:],
                                                 target: target)
                guard let expect = item["expect"] as? [String: Any] else {
                    suite.expect(got == nil, "request \(name(item)) makes nothing")
                    continue
                }
                suite.expect(got?.verb == expect["verb"] as? String, "verb of \(name(item)): \(got?.verb ?? "none")")
                suite.expect(got?.path == expect["path"] as? String, "path of \(name(item)): \(got?.path ?? "none")")
                let json = canonical(got?.json)
                suite.expect(json == canonical(expect["json"]), "json of \(name(item)): got \(json)")
            }
            suite.expect(items.count >= 15, "request cases: \(items.count)")
        }

        suite.run("discord: calls with files as one message") {
            let items = section("uploads")
            for item in items {
                var fields: [String: String] = [:]
                for pair in item["fields"] as? [[String]] ?? [] where pair.count == 2 { fields[pair[0]] = pair[1] }
                let files = (item["files"] as? [[String: Any]] ?? []).map {
                    PhoneUpload(field: $0["field"] as? String ?? "", name: $0["name"] as? String ?? "",
                                mime: $0["mime"] as? String ?? "", data: Data([1, 2, 3]))
                }
                let nonce = (item["context"] as? [String: Any])?["nonce"] as? String
                let made = DiscordDialect.form(fields, files: files, nonce: nonce)
                let expect = item["expect"] as? [String: Any] ?? [:]
                suite.expect(made?.channel == (expect["channel"] as? NSNumber)?.int64Value, "channel of \(name(item))")
                let payload = canonical(made?.payload)
                suite.expect(payload == canonical(expect["payload"]), "payload of \(name(item)): got \(payload)")
                suite.expect(made?.files.map(\.field) == expect["parts"] as? [String], "parts of \(name(item))")
            }
            suite.expect(items.count >= 3, "upload cases: \(items.count)")
            // The bridge's own fields, as the transport hands them to the form.
            let fields = DiscordDialect.formFields(["chat_id": Int64(5), "disable_notification": true, "caption": "x",
                                                     "media": [["type": "photo", "media": "attach://f0"]]])
            let media = fields["media"].flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } as? [[String: String]]
            suite.expect(fields["chat_id"] == "5" && fields["disable_notification"] == "true" && fields["caption"] == "x"
                         && media?.first?["media"] == "attach://f0", "fields read as a form carries them: \(fields)")
        }

        suite.run("discord: Gateway events as updates") {
            let items = section("events")
            for item in items {
                let context = item["context"] as? [String: Any] ?? [:]
                let seen = DiscordDialect.Seen(bot: DiscordDialect.snow(context["bot"]),
                                               parent: DiscordDialect.snow(context["parent"]),
                                               sticky: DiscordDialect.snow(context["sticky"]))
                let event = item["d"] as? [String: Any] ?? [:]
                let got: [[String: Any]]
                switch item["type"] as? String {
                case "MESSAGE_CREATE": got = DiscordDialect.messages(event, seen: seen).map { ["message": $0] }
                case "INTERACTION_CREATE": got = DiscordDialect.interaction(event, seen: seen).map { [$0] } ?? []
                default:
                    suite.expect(false, "unknown event in \(name(item))")
                    continue
                }
                let json = canonical(got)
                suite.expect(json == canonical(item["expect"]), "event \(name(item)): got \(json)")
            }
            suite.expect(items.count >= 10, "event cases: \(items.count)")
        }

        suite.run("discord: errors as the bridge's failures") {
            let items = section("errors")
            for item in items {
                let failure = DiscordDialect.failure(status: (item["status"] as? NSNumber)?.intValue ?? 0,
                                                     body: item["body"] as? [String: Any] ?? [:],
                                                     scope: DiscordDialect.Scope(rawValue: item["scope"] as? String ?? "") ?? .other,
                                                     retryHeader: item["retryAfterHeader"] as? String)
                let expect = item["expect"] as? [String: Any] ?? [:]
                var kind = "", words: String?, wait: Double?
                switch failure {
                case .unauthorized: kind = "unauthorized"
                case .conflict: kind = "conflict"
                case .tooMany(let seconds): kind = "tooMany"; wait = seconds
                case .refused(_, let said): kind = "refused"; words = said
                case .problem(let code): kind = "problem"; words = code
                case .network: kind = "network"
                }
                suite.expect(kind == expect["failure"] as? String, "failure of \(name(item)): \(kind)")
                if let expected = expect["words"] as? String { suite.expect(words == expected, "words of \(name(item)): \(words ?? "none")") }
                if let expected = (expect["wait"] as? NSNumber)?.doubleValue { suite.expect(wait == expected, "wait of \(name(item))") }
                let refused = kind == "refused" ? words ?? "" : ""
                suite.expect((kind == "refused" && PhoneRefusal.threadGone(refused)) == (expect["lostThread"] as? Bool),
                             "lost thread of \(name(item))")
                suite.expect((kind == "refused" && PhoneRefusal.blocked(refused)) == (expect["blocked"] as? Bool),
                             "blocked of \(name(item))")
            }
            suite.expect(items.count >= 14, "error cases: \(items.count)")
        }

        suite.run("discord: a long message goes whole in an embed") {
            let items = section("long")
            for item in items {
                let text = String(repeating: item["repeat"] as? String ?? "", count: (item["times"] as? NSNumber)?.intValue ?? 0)
                let body: [String: Any] = ["chat_id": 5, "text": text, "parse_mode": "HTML", "link_preview_options": ["is_disabled": true]]
                let made = DiscordDialect.message(body, nonce: nil, edit: item["edit"] as? Bool ?? false)
                let expect = item["expect"] as? [String: Any] ?? [:]
                let content = (made["content"] as? String)?.utf16.count
                let embed = ((made["embeds"] as? [[String: Any]])?.first?["description"] as? String)?.utf16.count
                suite.expect(content == (expect["contentLength"] as? NSNumber)?.intValue, "content of \(name(item)): \(content ?? -1)")
                suite.expect(embed == (expect["embedLength"] as? NSNumber)?.intValue, "embed of \(name(item)): \(embed ?? -1)")
                suite.expect(canonical(made["flags"]) == canonical(expect["flags"]), "flags of \(name(item))")
            }
            suite.expect(items.count >= 3, "long cases: \(items.count)")
        }

        suite.run("discord: snowflakes, and the bridge's own values") {
            // Discord's own example.
            suite.expect(DiscordDialect.madeAt(175_928_847_299_117_063) == 1_462_015_105, "a snowflake says when it was made")
            suite.expect(DiscordDialect.snow("175928847299117063") == 175_928_847_299_117_063
                         && DiscordDialect.snow(NSNumber(value: 42)) == 42 && DiscordDialect.snow("x") == nil
                         && DiscordDialect.snow(NSNumber(value: 0)) == nil && DiscordDialect.snow(true) == nil,
                         "snowflakes from strings or numbers, never zero or a flag")
            // The bridge builds its bodies from Swift values, not JSON.
            let body: [String: Any] = ["chat_id": Int64(7), "message_thread_id": Int64(9), "text": "Hi", "parse_mode": "HTML",
                                       "disable_notification": true, "link_preview_options": ["is_disabled": true]]
            let request = DiscordDialect.request("sendMessage", body)
            suite.expect(request?.path == "/channels/9/messages"
                         && (request?.json as? [String: Any])?["flags"] as? Int == DiscordDialect.silent | DiscordDialect.suppressEmbeds,
                         "Swift's Int64 and Bool read as the bridge means them")
            let quiet = DiscordDialect.request("sendMessage", ["chat_id": Int64(7), "text": "x", "disable_notification": false])
            suite.expect((quiet?.json as? [String: Any])?["flags"] == nil, "a false flag is no flag")
            suite.expect(DiscordDialect.publicThread(chat: 7, name: " web ").json.map(canonical)
                         == canonical(["name": "web", "type": 11, "auto_archive_duration": 10080]),
                         "a public thread where a private one can't be made")
        }

        suite.run("discord: what tells the channels apart") {
            let telegram = PhoneChannel.telegram, discord = PhoneChannel.discord
            suite.expect(telegram.tokenName == "telegram-bot" && telegram.keys.enabled == DefaultsKey.notchSessionsPhoneEnabled
                         && telegram.keys.link == DefaultsKey.notchSessionsPhoneLink
                         && telegram.keys.topics == DefaultsKey.notchSessionsPhoneTopics
                         && telegram.testTokenVariable == "OPENBAR_TELEGRAM_TEST_TOKEN",
                         "Telegram keeps its keys and keychain item")
            suite.expect(discord.tokenName == "discord-bot" && discord.keys.enabled == "notchSessionsDiscordEnabled"
                         && discord.keys.events == "notchSessionsDiscordEvents" && discord.keys.feed == "notchSessionsDiscordFeed"
                         && discord.keys.screenshots == "notchSessionsDiscordScreenshots"
                         && discord.keys.hideCode == "notchSessionsDiscordHideCode"
                         && discord.keys.link == "notchSessionsDiscordLink" && discord.keys.bot == "notchSessionsDiscordBot"
                         && discord.keys.topics == "notchSessionsDiscordTopics",
                         "Discord has keys of its own")
            let telegramKeys = [telegram.keys.enabled, telegram.keys.events, telegram.keys.feed, telegram.keys.screenshots,
                                telegram.keys.hideCode, telegram.keys.link, telegram.keys.bot, telegram.keys.topics]
            let discordKeys = [discord.keys.enabled, discord.keys.events, discord.keys.feed, discord.keys.screenshots,
                               discord.keys.hideCode, discord.keys.link, discord.keys.bot, discord.keys.topics]
            suite.expect(Set(telegramKeys).isDisjoint(with: discordKeys), "no key is shared between the two")
            // The token Windows and Linux check too: its first part is 1311111111111110999 in base64.
            let botToken = "MTMxMTExMTExMTExMTExMDk5OQ.GaBcD.abcdefghijklmnopqrstuvwxyz0123456789AB"
            suite.expect(discord.validToken(botToken) && !discord.validToken("123456789:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw")
                         && !discord.validToken("a.b.c") && !discord.validToken(botToken + ".x")
                         && !discord.validToken(botToken.replacingOccurrences(of: ".G", with: ".G+"))
                         && !discord.validToken("aGVsbG8gd29ybGQgdGhlcmU.GaBcDe.abcdefghijklmnopqrstuvwxyz0123456789AB")
                         && !discord.validToken("MTMxMTExMTExMTExMTExMDk5OQ.Ga.abcdefghijklmnopqrstuvwxyz0123456789AB"),
                         "Discord's token is three parts between dots, the first a bot's number")
            suite.expect(telegram.validToken("123456789:AAHdqTcvCH1vGWJxfSeofSAs0K5PALDsaw") && !telegram.validToken(botToken),
                         "Telegram's token is the bot's number and a secret")
            suite.expect(discord.cleanToken("  Bot \(botToken)\n") == botToken && telegram.cleanToken(" Bot x ") == "Bot x",
                         "a pasted Discord token loses its header word, a Telegram one only its spaces")
            suite.expect(PhoneChannel.discordInvite(app: "1311111111111110999")
                         == "https://discord.com/oauth2/authorize?client_id=1311111111111110999&scope=bot%20applications.commands&permissions=377957239872",
                         "the link that adds the bot asks for its commands and permissions")
            suite.expect(PhoneChannel.discordInvite(app: "12a") == nil && PhoneChannel.discordInvite(app: "") == nil,
                         "no link for an id that isn't one")
            // View Channel, Send Messages, Send Messages in Threads, Create Public and
            // Private Threads, Attach Files, Read Message History, Add Reactions, Embed Links.
            let bits: [Int64] = [10, 11, 38, 35, 36, 15, 16, 6, 14].map { Int64(1) << $0 }
            suite.expect(bits.reduce(0, |) == PhoneChannel.discordPermissions, "the permissions add up")
            suite.expect(telegram.link(bot: "openbar_bot", code: "ABCD2345") == "https://t.me/openbar_bot?start=ABCD2345"
                         && discord.link(bot: "Openbar", code: "ABCD2345") == nil,
                         "only Telegram has a link that fills the code in")
            suite.expect(PhoneLinkCode.counts("ABCD2345", expected: "ABCD2345", addressed: false)
                         && PhoneLinkCode.counts("ABCD2346", expected: "ABCD2345", addressed: nil)
                         && PhoneLinkCode.counts("ABCD2346", expected: "ABCD2345", addressed: true)
                         && !PhoneLinkCode.counts("ABCD2346", expected: "ABCD2345", addressed: false),
                         "the right code links anywhere; a wrong one is a try only when it was to the bot")
            suite.expect(PhoneRefusal.threadGone("Bad Request: message thread not found") && !PhoneRefusal.threadGone("chat not found")
                         && PhoneRefusal.blocked("Forbidden: bot was blocked by the user") && PhoneRefusal.blocked("Bad Request: chat not found"),
                         "the bridge reads refusals by their words")
        }

        suite.run("discord: each channel keeps its own settings") {
            let defaults = UserDefaults(suiteName: "com.openbar.tests.discord-channel")!
            defaults.removePersistentDomain(forName: "com.openbar.tests.discord-channel")
            defer { defaults.removePersistentDomain(forName: "com.openbar.tests.discord-channel") }
            defaults.set(true, forKey: DefaultsKey.notchSessionsPhoneEnabled)
            defaults.set("permission", forKey: DefaultsKey.notchSessionsPhoneEvents)
            defaults.set(false, forKey: DefaultsKey.notchSessionsDiscordFeed)
            defaults.set(true, forKey: DefaultsKey.notchSessionsDiscordHideCode)
            defaults.set(10, forKey: DefaultsKey.notchSessionsPhoneAwayMinutes)
            defaults.set(true, forKey: DefaultsKey.notchSessionsPhoneSendAlways)
            let telegram = PhoneSettings.load(defaults, keys: .telegram)
            let discord = PhoneSettings.load(defaults, keys: .discord)
            suite.expect(telegram.enabled && !discord.enabled && telegram.events == [.permission] && discord.events == AwayEvent.all
                         && telegram.feed && !discord.feed && !telegram.hideCode && discord.hideCode,
                         "switch, events, feed and Don't send code are each channel's")
            suite.expect(telegram.awayMinutes == 10 && discord.awayMinutes == 10 && telegram.sendAlways && discord.sendAlways,
                         "when to send is shared")
            PhoneLink(chat: 1311111111111111100, user: 1311111111111111050, name: "@dawid").save(defaults, keys: .discord)
            suite.expect(PhoneLink.load(defaults, keys: .discord)?.chat == 1311111111111111100
                         && PhoneLink.load(defaults, keys: .telegram) == nil, "a Discord link isn't Telegram's")
            PhoneTopicRecord.save(["s": PhoneTopicRecord(thread: 9, name: "web")], defaults, keys: .discord)
            suite.expect(PhoneTopicRecord.load(defaults, keys: .discord)["s"]?.thread == 9
                         && PhoneTopicRecord.load(defaults, keys: .telegram).isEmpty, "threads are each channel's")
            defaults.set("bot", forKey: DefaultsKey.notchSessionsDiscordBot)
            PhoneLink.clear(defaults, keys: .discord)
            suite.expect(PhoneLink.load(defaults, keys: .discord) == nil && defaults.string(forKey: DefaultsKey.notchSessionsDiscordBot) == nil
                         && PhoneTopicRecord.load(defaults, keys: .discord).isEmpty && defaults.bool(forKey: DefaultsKey.notchSessionsPhoneEnabled),
                         "unlinking Discord leaves Telegram as it was")
            let exported = SettingsBackupSupport.exportKeys()
            suite.expect(!exported.contains(DefaultsKey.notchSessionsDiscordEnabled) && !exported.contains(DefaultsKey.notchSessionsDiscordLink)
                         && !exported.contains(DefaultsKey.notchSessionsDiscordBot) && !exported.contains(DefaultsKey.notchSessionsDiscordTopics)
                         && exported.contains(DefaultsKey.notchSessionsDiscordEvents) && exported.contains(DefaultsKey.notchSessionsDiscordHideCode),
                         "a backup carries Discord's choices, never its link")
        }
    }
}
