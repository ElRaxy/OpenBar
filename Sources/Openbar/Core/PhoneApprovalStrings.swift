// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// Settings › Sessions › Notifications away from the computer, #214.
enum PhoneApprovalStrings {
    static let title = "Notifications away from the computer"
    static let hint = "When you step away, sessions that need you reach your phone in Telegram or Discord. In Telegram you can also answer: allow, deny, reply or start a session. Everything here is off until you set it up."
    static let privacy = "These messages leave your computer. Each one holds the agent, the project and the request (the command, file names and a short diff, a question, a plan) and goes through the servers of the channel you pick: Telegram or Discord. With Don’t send code on, it holds only the agent, the project and the kind of request."
    static let howTo = "How to set it up"
    static let guide = "https://openbar.run/phone"
    static func guide(_ anchor: String) -> URL { URL(string: guide + "#" + anchor)! }
    static let whenTitle = "When to send"
    static let telegramTitle = "Telegram"
    static let telegramHint = "Your own bot sends you each request with the island’s buttons. With threads, each session writes to you in its own thread; write there, or reply to its messages, to answer. /new starts a session."
    static let channelsTitle = "Other channels"
    static let addChannel = "Add a channel"
    static let save = "Save"
    static let remove = "Remove"
    static let removeConfirmTitle = "Remove %@?"
    static let removeConfirm = "Openbar stops sending there right away and deletes what it kept in your keychain for it."
    static let webhookAddress = "Webhook address"
    static let on = "On"
    static func channelHint(_ kind: AwayChannelKind) -> String {
        switch kind {
        case .discord: return "Posts to a Discord channel through its webhook, and edits the post once you answer. It only tells."
        }
    }
    static let step1 = "In Telegram, open BotFather and send /newbot."
    static let step2 = "Give the bot a name. BotFather replies with a token."
    static let step3 = "Paste the token here. Openbar keeps it in your keychain."
    static let openBotFather = "Open BotFather"
    static let tokenPlaceholder = "Bot token"
    static let useToken = "Connect"
    static let codeIntro = "Send this code to @%@ in Telegram, or scan it with your phone to open the chat with the code filled in."
    static let codeExpires = "The code works for 10 minutes."
    static let openInTelegram = "Open in Telegram"
    static let copyCode = "Copy code"
    static let cancel = "Cancel"
    static let linkPhone = "Link a phone"
    static let forgetBot = "Forget bot"
    static let botReady = "Bot @%@ is ready to link."
    static let linkedFormat = "Linked to %@ through @%@."
    static let sendTest = "Send a test message"
    static let unlink = "Unlink"
    static let unlinkConfirmTitle = "Unlink your phone?"
    static let unlinkConfirm = "Openbar stops sending and reading messages right away and removes the bot’s token from your keychain. The bot stays in Telegram; delete it in BotFather if you no longer need it."
    static let enable = "Send requests to my phone"
    static let awayAfter = "Send after"
    static let awayMinutes = "%d min without input"
    static let awayHint = "Messages also go out as soon as the screen locks."
    static let sendAlways = "Send even while I’m at the computer"
    static let quietHint = "The island’s quiet hours and muted folders apply here too: nothing comes from a muted folder, and in quiet hours messages arrive without a sound."
    static let hideCode = "Don’t send code"
    static let hideCodeHint = "Messages carry only the agent, the project and the kind of request. Allow and Deny still work."
    static let eventsTitle = "Tell me when a session"
    static func event(_ event: AwayEvent) -> String {
        switch event {
        case .permission: return "Needs permission"
        case .question: return "Asks a question"
        case .finished: return "Finishes a turn"
        case .error: return "Stops on an error"
        case .limit: return "Hits a plan limit"
        case .continued: return "Continued after the limit"
        }
    }
    static let feed = "Keep me posted on what each session is doing (its words in its thread, or a card without threads)"
    static let threadsOn = "Each session gets its own thread in the chat with the bot."
    static let threadsOff = "Turn on Threaded Mode in BotFather’s app (your bot, then Bot Settings) to give each session its own thread."
    static let screenshots = "Screenshots on request (/screen)"
    static let screenshotsHint = "The bot sends a screenshot of this Mac’s screen when you ask for one with /screen."
    static let keychainLabel = "Openbar Telegram bot"

    // MARK: Other channels (#214)

    static func channelIncomplete(_ kind: AwayChannelKind) -> String {
        switch kind {
        case .discord: return "Paste the webhook address from the Discord channel’s Integrations; it starts with https://."
        }
    }
    static func channelFailed(_ kind: AwayChannelKind) -> String {
        "The last message to \(kind.title) didn’t go through. Check the address and that this computer is online."
    }

    /// The session page's list of answers from the phone.
    static let answeredTitle = "From your phone"

    static func verdict(_ verdict: ClaudePhoneAnswer.Verdict) -> String {
        switch verdict {
        case .allowed: return "Allowed"
        case .always: return "Always allowed"
        case .denied: return "Denied"
        case .planApproved: return "Plan approved"
        case .keptPlanning: return "Kept planning"
        case .answered: return "Answered"
        case .skipped: return "Skipped"
        }
    }

    static let invalidToken = "That isn’t a working bot token. Copy the whole token BotFather sent."
    static let keychainFailed = "Openbar couldn’t save the token in your keychain."
    static let blocked = "Telegram won’t deliver to your chat: the bot was stopped or blocked there. Open the bot’s chat and press Start or Restart bot."
    static let tokenUnreadable = "Openbar couldn’t read the bot’s token from your keychain. Press Forget bot, then paste the token again."
    static let offline = "Can’t reach Telegram right now. Openbar keeps trying."
    static let conflict = "Something else is reading this bot’s messages: a webhook, or Openbar on another computer. Use a separate bot for each computer."
    static let revoked = "Telegram no longer accepts this bot’s token. Unlink and set the bot up again."
    static let codeExpired = "The code expired. Make a new one."
    static let tooManyTries = "Too many wrong codes were sent to the bot. Make a new one."
    static let pickTheRest = "Saved. Pick answers for the other questions, then tap Send."
}
