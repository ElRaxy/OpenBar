// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// Why a call to the phone's channel failed (#214, #497).
enum PhoneFailure: Error, Equatable {
    /// The token was revoked or never was one.
    case unauthorized
    /// Something else reads this bot's updates: a webhook, or Openbar on
    /// another computer with the same bot.
    case conflict
    /// Too many messages; the channel says how long to wait.
    case tooMany(TimeInterval)
    case refused(Int, String)
    case network
    /// Something set up wrong on the channel's side that the person has to
    /// fix, shown in Settings: a `PhoneProblem` code.
    case problem(String)
}

/// A file sent along with a method's fields (multipart/form-data).
struct PhoneUpload {
    let field: String
    let name: String
    let mime: String
    let data: Data
}

/// What a phone bridge talks through: Telegram's Bot API as it is, or
/// another channel made to answer the same few methods (#497).
protocol PhoneTransport: Sendable {
    /// Calls one method; the result on success, else why it failed.
    func call(_ method: String, _ body: [String: Any], timeout: TimeInterval) async throws -> Any
    /// Calls one method with files: a photo, a document or an album's parts.
    func upload(_ method: String, _ fields: [String: Any], files: [PhoneUpload], timeout: TimeInterval) async throws -> Any
    /// A file the person sent, by the path getFile gave.
    func download(_ filePath: String, timeout: TimeInterval) async throws -> Data
    func close()
}

extension PhoneTransport {
    func call(_ method: String, _ body: [String: Any] = [:]) async throws -> Any {
        try await call(method, body, timeout: 20)
    }

    func upload(_ method: String, _ fields: [String: Any], files: [PhoneUpload]) async throws -> Any {
        try await upload(method, fields, files: files, timeout: 60)
    }

    func download(_ filePath: String) async throws -> Data {
        try await download(filePath, timeout: 60)
    }
}

extension PhoneChannel {
    /// The transport for a bot's token on this channel.
    func transport(token: String) -> PhoneTransport {
        switch kind {
        case .telegram: return TelegramAPI(token: token)
        case .discord: return DiscordAPI(token: token)
        }
    }
}
