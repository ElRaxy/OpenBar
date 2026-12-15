// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// The few calls of Telegram's Bot API that phone approvals make (#214):
/// HTTPS without cookies, cache or redirects. The bot's token is part of
/// every address, so neither the address nor the token is ever logged.
final class TelegramAPI: NSObject, URLSessionTaskDelegate, PhoneTransport, @unchecked Sendable {
    /// Every channel fails the same few ways (PhoneTransport.swift).
    typealias Failure = PhoneFailure
    typealias Upload = PhoneUpload

    static let defaultBase = "https://api.telegram.org"

    /// A stand-in Bot API for tests, or Telegram's own.
    static var base: String {
        var base = ProcessInfo.processInfo.environment["OPENBAR_TELEGRAM_API"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if base.isEmpty { base = defaultBase }
        while base.hasSuffix("/") { base.removeLast() }
        return base
    }

    /// A token as BotFather hands it out: the bot's number, a colon, a secret.
    static func validToken(_ token: String) -> Bool { PhoneChannel.telegramToken(token) }

    private let token: String
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    init(token: String) {
        self.token = token
    }

    /// Calls one method; the result on success, else why it failed.
    func call(_ method: String, _ body: [String: Any], timeout: TimeInterval) async throws -> Any {
        guard let url = URL(string: "\(Self.base)/bot\(token)/\(method)") else { throw Failure.unauthorized }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await perform(request)
    }

    /// Calls one method with files: a photo, a document or an album's parts.
    /// Non-string fields (a keyboard, an album's media) go as their JSON.
    func upload(_ method: String, _ fields: [String: Any], files: [Upload], timeout: TimeInterval) async throws -> Any {
        guard let url = URL(string: "\(Self.base)/bot\(token)/\(method)") else { throw Failure.unauthorized }
        let boundary = "openbar-\(UUID().uuidString)"
        var body = Data()
        func line(_ text: String) { body.append(Data((text + "\r\n").utf8)) }
        for (key, value) in fields.sorted(by: { $0.key < $1.key }) {
            let text: String
            if let string = value as? String {
                text = string
            } else if let number = value as? NSNumber {
                text = CFGetTypeID(number) == CFBooleanGetTypeID() ? (number.boolValue ? "true" : "false") : number.stringValue
            } else {
                let json = try JSONSerialization.data(withJSONObject: value)
                text = String(decoding: json, as: UTF8.self)
            }
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(key)\"")
            line("")
            line(text)
        }
        for file in files {
            line("--\(boundary)")
            // A name from a path can hold quotes or line breaks; neither may reach the header.
            let name = file.name.map { "\"\r\n".contains($0) ? "_" : $0 }.reduce(into: "") { $0.append($1) }
            line("Content-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(name)\"")
            line("Content-Type: \(file.mime)")
            line("")
            body.append(file.data)
            line("")
        }
        line("--\(boundary)--")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await perform(request)
    }

    /// A file the person sent, by the path getFile gave (Telegram keeps the
    /// link for an hour; bots can fetch up to 20 MB).
    func download(_ filePath: String, timeout: TimeInterval) async throws -> Data {
        let path = filePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? filePath
        guard let url = URL(string: "\(Self.base)/file/bot\(token)/\(path)") else { throw Failure.network }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Openbar/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Failure.network
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw (400..<500).contains(status) ? Failure.refused(status, "file not available") : Failure.network
        }
        return data
    }

    private func perform(_ request: URLRequest) async throws -> Any {
        var request = request
        request.setValue("Openbar/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw Failure.network
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if json?["ok"] as? Bool == true { return json?["result"] ?? NSNull() }
        let code = json?["error_code"] as? Int ?? (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        // A malformed token answers Not Found.
        case 401, 404: throw Failure.unauthorized
        case 409: throw Failure.conflict
        case 429:
            let wait = ((json?["parameters"] as? [String: Any])?["retry_after"] as? Int) ?? 5
            throw Failure.tooMany(TimeInterval(min(max(wait, 1), 600)))
        case 400..<500: throw Failure.refused(code, json?["description"] as? String ?? "")
        default: throw Failure.network
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }

    func close() {
        session.invalidateAndCancel()
    }
}
