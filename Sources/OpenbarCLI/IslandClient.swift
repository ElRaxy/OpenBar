// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Darwin
import Foundation
#if canImport(IslandProtocol)
import IslandProtocol
#endif

/// The `openbar` command's side of the socket: one request out, one answer
/// back (docs/island-protocol.md).
enum IslandClient {
    enum Outcome: Equatable {
        /// The island's answer, one JSON object.
        case reply([String: AnyHashableJSON])
        /// Nothing listens, or the island closed without answering.
        case noIsland
        /// The wait ran past its end with nothing back.
        case lateness
    }

    /// The socket of the app this command came with: `OPENBAR_SOCKET` when
    /// set, else where `ClaudeSessionService.socketPath` puts it for the
    /// bundle around this executable.
    static func socketPath(environment: [String: String] = ProcessInfo.processInfo.environment,
                           bundleID: String = enclosingBundleID() ?? "com.openbar.app",
                           support: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
                           home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        if let path = environment["OPENBAR_SOCKET"], !path.isEmpty { return path }
        if let preferred = support?.appending(path: bundleID).appending(path: "claude-hooks.sock").path, fits(preferred) {
            return preferred
        }
        return home.appending(path: ".openbar/\(bundleID).sock").path
    }

    static func fits(_ path: String) -> Bool { path.utf8.count < MemoryLayout.size(ofValue: sockaddr_un().sun_path) }

    /// This executable with its links followed: `/usr/local/bin/openbar`
    /// leads to `Openbar.app/Contents/Helpers/openbar`.
    static func executable() -> URL? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
    }

    /// The Info.plist of the app this command sits in.
    static func enclosingInfo(_ executable: URL? = executable()) -> [String: Any]? {
        guard let executable else { return nil }
        let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
        guard contents.lastPathComponent == "Contents" else { return nil }
        return NSDictionary(contentsOf: contents.appending(path: "Info.plist")) as? [String: Any]
    }

    static func enclosingBundleID() -> String? { enclosingInfo()?["CFBundleIdentifier"] as? String }

    /// Sends the request and waits up to `wait` for the whole answer.
    static func send(_ request: Data, to path: String, wait: TimeInterval) -> Outcome {
        guard fits(path) else { return .noIsland }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return .noIsland }
        defer { close(descriptor) }
        var noSignal: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            let bytes = Array(path.utf8)
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return .noIsland }
        let sent = request.withUnsafeBytes { bytes -> Bool in
            guard var base = bytes.baseAddress else { return false }
            var left = bytes.count
            while left > 0 {
                let written = write(descriptor, base, left)
                if written > 0 { left -= written; base += written; continue }
                if written < 0, errno == EINTR { continue }
                return false
            }
            return true
        }
        guard sent else { return .noIsland }
        // Done writing: the island reads the object as soon as it is whole
        // anyway, and this tells it so even sooner.
        shutdown(descriptor, SHUT_WR)
        let deadline = Date().addingTimeInterval(wait)
        var answer = Data()
        var chunk = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { return .lateness }
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, Int32(min(left, 3600) * 1000) + 1)
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { continue }
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 {
                answer.append(contentsOf: chunk[0..<count])
                if answer.count > 1 << 20 { return .noIsland }
                continue
            }
            if count < 0, errno == EINTR { continue }
            break
        }
        guard let object = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any] else { return .noIsland }
        return .reply(object.compactMapValues(AnyHashableJSON.init))
    }
}

/// A JSON value kept comparable, for the few the answer carries.
enum AnyHashableJSON: Hashable {
    case string(String)
    case bool(Bool)
    case number(Double)
    case null

    init?(_ value: Any) {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID(): self = .bool(number.boolValue)
        case let number as NSNumber: self = .number(number.doubleValue)
        case let text as String: self = .string(text)
        case is NSNull: self = .null
        default: return nil
        }
    }

    var string: String? { if case .string(let text) = self { text } else { nil } }
    var bool: Bool? { if case .bool(let flag) = self { flag } else { nil } }

    var json: Any {
        switch self {
        case .string(let text): text
        case .bool(let flag): flag
        case .number(let number): number
        case .null: NSNull()
        }
    }
}
