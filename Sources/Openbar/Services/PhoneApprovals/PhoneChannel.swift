// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

// The channels a phone bridge can run on (#214, #497): Telegram, and Discord
// made to answer the same calls. What tells them apart and needs no network
// lives here: where each keeps its settings and its token, what a token
// looks like and how the person gets to the bot. Windows and Linux keep the
// same in `windows/src-tauri/src/phone/channel.rs`.

enum PhoneChannelKind: String, CaseIterable, Codable, Hashable {
    case telegram
    case discord
}

/// Where a channel keeps its own settings. Telegram's keys stay what they
/// always were; when to send (away minutes, send always, quiet hours) is
/// shared by every channel and has no key here.
struct PhoneKeys: Equatable {
    let enabled: String
    let events: String
    let feed: String
    let screenshots: String
    let hideCode: String
    /// The linked chat and person, as JSON (PhoneLink).
    let link: String
    /// The bot's name, once its token checked out.
    let bot: String
    /// Each session's thread, as JSON (PhoneTopicRecord).
    let topics: String

    static let telegram = PhoneKeys(enabled: DefaultsKey.notchSessionsPhoneEnabled,
                                    events: DefaultsKey.notchSessionsPhoneEvents,
                                    feed: DefaultsKey.notchSessionsPhoneFeed,
                                    screenshots: DefaultsKey.notchSessionsPhoneScreenshots,
                                    hideCode: DefaultsKey.notchSessionsPhoneHideCode,
                                    link: DefaultsKey.notchSessionsPhoneLink,
                                    bot: DefaultsKey.notchSessionsPhoneBot,
                                    topics: DefaultsKey.notchSessionsPhoneTopics)

    static let discord = PhoneKeys(enabled: DefaultsKey.notchSessionsDiscordEnabled,
                                   events: DefaultsKey.notchSessionsDiscordEvents,
                                   feed: DefaultsKey.notchSessionsDiscordFeed,
                                   screenshots: DefaultsKey.notchSessionsDiscordScreenshots,
                                   hideCode: DefaultsKey.notchSessionsDiscordHideCode,
                                   link: DefaultsKey.notchSessionsDiscordLink,
                                   bot: DefaultsKey.notchSessionsDiscordBot,
                                   topics: DefaultsKey.notchSessionsDiscordTopics)
}

/// Configuration problems a channel reports through `PhoneFailure.problem`,
/// which Settings explains in a line of its own.
enum PhoneProblem {
    /// Discord: Message Content Intent is off, so the bot can't read what the person writes.
    static let intentOff = "intentOff"
    /// Discord: the bot lacks a permission in the linked channel.
    static let missingAccess = "missingAccess"
    /// Discord: another computer posts to the linked channel with the same bot.
    static let sharedChannel = "sharedChannel"
}

/// The words a refused call came back with, as the bridge reads them. Discord's
/// transport answers with words that read the same (DiscordDialect).
enum PhoneRefusal {
    /// The thread is gone (the person deleted it).
    static func threadGone(_ reason: String) -> Bool {
        let reason = reason.lowercased()
        return reason.contains("thread") || reason.contains("topic")
    }

    /// The person stopped or blocked the bot, or its chat is gone.
    static func blocked(_ reason: String) -> Bool {
        let reason = reason.lowercased()
        return reason.contains("blocked") || reason.contains("deactivated") || reason.contains("chat not found")
    }
}

/// One channel a phone bridge runs on.
struct PhoneChannel: Equatable {
    let kind: PhoneChannelKind
    let keys: PhoneKeys
    /// The keychain item that holds the bot's token.
    let tokenName: String
    /// Development builds only: a stand-in bot's token for tests against a
    /// stand-in API, which never reaches the keychain.
    let testTokenVariable: String

    static let telegram = PhoneChannel(kind: .telegram, keys: .telegram, tokenName: "telegram-bot",
                                       testTokenVariable: "OPENBAR_TELEGRAM_TEST_TOKEN")
    static let discord = PhoneChannel(kind: .discord, keys: .discord, tokenName: "discord-bot",
                                      testTokenVariable: "OPENBAR_DISCORD_TEST_TOKEN")

    var title: String {
        switch kind {
        case .telegram: return "Telegram"
        case .discord: return "Discord"
        }
    }

    /// Whether a pasted token can be this channel's, before asking the channel.
    func validToken(_ token: String) -> Bool {
        switch kind {
        case .telegram: return Self.telegramToken(token)
        case .discord: return Self.discordToken(token)
        }
    }

    /// A token as BotFather hands it out: the bot's number, a colon, a secret.
    static func telegramToken(_ token: String) -> Bool {
        token.range(of: #"^[0-9]{3,20}:[A-Za-z0-9_-]{30,100}$"#, options: .regularExpression) != nil
    }

    /// A token as the Developer Portal hands it out: three parts between
    /// dots, the first the bot's number in base64. A person's own token looks
    /// the same; the channel tells them apart when asked (only a bot's says
    /// `bot: true`).
    static func discordToken(_ token: String) -> Bool {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3 else { return false }
        let plain = { (part: String) in part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } }
        var id = parts[0].replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        id += String(repeating: "=", count: (4 - id.count % 4) % 4)
        let number = Data(base64Encoded: id).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return (15...21).contains(number.count) && number.allSatisfy { $0.isASCII && $0.isNumber }
            && (4...12).contains(parts[1].count) && (20...120).contains(parts[2].count) && plain(parts[1]) && plain(parts[2])
    }

    /// A token as pasted: around spaces, and without the `Bot ` a Discord
    /// header would carry.
    func cleanToken(_ raw: String) -> String {
        var token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .discord, token.lowercased().hasPrefix("bot ") {
            token = String(token.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        }
        return token
    }

    /// Where the code can be sent from a phone in one tap: Telegram's link
    /// that opens the bot with the code filled in. Discord has none.
    func link(bot: String, code: String) -> String? {
        switch kind {
        case .telegram: return PhoneLinkCode.link(bot: bot, code: code)
        case .discord: return nil
        }
    }

    /// What Discord's bot may do where it's added: View Channel, Send
    /// Messages, Send Messages in Threads, Create Public and Private Threads,
    /// Attach Files, Read Message History, Add Reactions and Embed Links.
    static let discordPermissions: Int64 = 377_957_239_872

    /// The link that adds Discord's bot to a server, with its slash commands
    /// and the permissions it needs; nil for an id that isn't one.
    static func discordInvite(app: String) -> String? {
        guard (1...20).contains(app.count), app.allSatisfy(\.isASCII), app.allSatisfy(\.isNumber) else { return nil }
        return "https://discord.com/oauth2/authorize?client_id=\(app)&scope=bot%20applications.commands&permissions=\(discordPermissions)"
    }
}
