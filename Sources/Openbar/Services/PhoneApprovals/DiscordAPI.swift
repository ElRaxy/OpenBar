// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// Discord's bot as a phone channel (#497). Its transport follows; until
/// then every call fails as if offline, so nothing is sent or read.
final class DiscordAPI: PhoneTransport, @unchecked Sendable {
    init(token: String) {}

    func call(_ method: String, _ body: [String: Any], timeout: TimeInterval) async throws -> Any {
        throw PhoneFailure.network
    }

    func upload(_ method: String, _ fields: [String: Any], files: [PhoneUpload], timeout: TimeInterval) async throws -> Any {
        throw PhoneFailure.network
    }

    func download(_ filePath: String, timeout: TimeInterval) async throws -> Data {
        throw PhoneFailure.network
    }

    func close() {}
}
