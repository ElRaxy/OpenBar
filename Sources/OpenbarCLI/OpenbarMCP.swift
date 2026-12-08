// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation
#if canImport(IslandProtocol)
import IslandProtocol
#endif

/// `openbar mcp`: an MCP server over standard input and output, one JSON-RPC
/// message per line, with the tools `notify` and `ask` (#410). The agent
/// starts it as a child, so no port is opened; each call goes over the
/// island's socket like the command's.
final class OpenbarMCP {
    static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    private let socket: String
    private let cwd: String
    private let home: String
    private let send: (Data, String, TimeInterval) -> IslandClient.Outcome
    private let output = DispatchQueue(label: "openbar.mcp.output")
    private let calls = DispatchQueue(label: "openbar.mcp.calls", attributes: .concurrent)
    private let lock = NSLock()
    private var client = "MCP"
    private let write: (Data) -> Void = { line in
        FileHandle.standardOutput.write(line)
    }

    init(socket: String, cwd: String, home: String,
         send: @escaping (Data, String, TimeInterval) -> IslandClient.Outcome = IslandClient.send) {
        self.socket = socket
        self.cwd = cwd
        self.home = home
        self.send = send
    }

    /// Reads requests until standard input closes.
    func run() {
        let group = DispatchGroup()
        while let line = readLine(strippingNewline: true) {
            handle(line, group: group) { [output, write] data in
                output.sync { write(data + Data("\n".utf8)) }
            }
        }
        // The client closed its side: it is shutting down. The server goes,
        // and with it any question still up, which the island then drops.
    }

    /// One line in; zero or one response out, maybe later (an ask waits).
    func handle(_ line: String, group: DispatchGroup? = nil, respond: @escaping (Data) -> Void) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)),
              let message = object as? [String: Any] else {
            return respond(Self.error(id: NSNull(), code: -32700, message: "Parse error"))
        }
        let id = message["id"]
        guard let method = message["method"] as? String else {
            // A response to something we never asked, or nonsense: nothing to say.
            if let id, !(id is NSNull) { respond(Self.error(id: id, code: -32600, message: "Invalid Request")) }
            return
        }
        let params = message["params"] as? [String: Any] ?? [:]
        guard let id, !(id is NSNull) else { return } // a notification
        switch method {
        case "initialize":
            if let info = params["clientInfo"] as? [String: Any], let name = info["name"] as? String {
                let cleaned = IslandProtocol.cut(IslandProtocol.clean(name, keepsLines: false), to: IslandProtocol.maximumSource)
                if !cleaned.isEmpty { lock.withLock { client = cleaned } }
            }
            let asked = params["protocolVersion"] as? String
            let version = asked.flatMap { Self.versions.contains($0) ? $0 : nil } ?? Self.versions[0]
            respond(Self.result(id: id, [
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "openbar", "title": "Openbar", "version": Self.version],
                "instructions": "Shows notices and asks questions in the Openbar island on the user's screen.",
            ]))
        case "ping":
            respond(Self.result(id: id, [:]))
        case "tools/list":
            respond(Self.result(id: id, ["tools": Self.tools]))
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            guard name == "notify" || name == "ask" else {
                return respond(Self.error(id: id, code: -32602, message: "Unknown tool: \(name)"))
            }
            group?.enter()
            calls.async { [self] in
                defer { group?.leave() }
                respond(Self.result(id: id, call(name, arguments)))
            }
        default:
            respond(Self.error(id: id, code: -32601, message: "Method not found: \(method)"))
        }
    }

    /// One tool call's result.
    func call(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
        let source = lock.withLock { client }
        let built = Self.request(name, arguments, source: source, cwd: cwd, home: home)
        guard case .success(let (request, fallback)) = built else {
            if case .failure(let error) = built { return Self.failure(error.message) }
            return Self.failure("Invalid arguments.")
        }
        let wait = request.hook == .ask ? TimeInterval(request.timeout) + 5 : 5
        let outcome = send(IslandProtocol.encode(request), socket, wait)
        return Self.result(outcome, request: request, fallback: fallback)
    }

    /// The request a call asks for, checked as the command checks its options.
    static func request(_ name: String, _ arguments: [String: Any], source: String, cwd: String,
                        home: String) -> Result<(IslandProtocol.Request, String?), OpenbarCommand.UsageError> {
        let hook: IslandProtocol.Hook = name == "ask" ? .ask : .notify
        guard let raw = arguments["text"] as? String else { return .failure(.init(message: "`text` is required.")) }
        let text = IslandProtocol.cut(IslandProtocol.clean(raw, keepsLines: true), to: IslandProtocol.maximumText)
        guard !text.isEmpty else { return .failure(.init(message: "`text` is empty.")) }
        var request = IslandProtocol.Request(hook: hook, pid: getpid(), source: source, text: text)
        if let title = (arguments["title"] as? String).map({ IslandProtocol.cut(IslandProtocol.clean($0, keepsLines: false), to: IslandProtocol.maximumTitle) }),
           !title.isEmpty {
            request.title = title
        }
        if let value = arguments["project"], !(value is NSNull), !(value is String) {
            return .failure(.init(message: "`project` must be a folder path."))
        }
        if let value = arguments["title"], !(value is NSNull), !(value is String) {
            return .failure(.init(message: "`title` must be text."))
        }
        if let raw = arguments["project"] as? String, !raw.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let project = OpenbarCommand.folder(raw, cwd: cwd, home: home) else {
                return .failure(.init(message: "`project` must be a folder path."))
            }
            request.project = project
        } else if let folder = IslandProtocol.folder(cwd), folder != "/", folder != IslandProtocol.folder(home) {
            // A client started from the Dock runs its servers in / or the home folder: no project.
            request.project = folder
        }
        var fallback: String?
        switch hook {
        case .notify:
            if let value = arguments["level"], !(value is NSNull) {
                guard let raw = value as? String else { return .failure(.init(message: "`level` is info, success or error.")) }
                guard let level = IslandProtocol.Level(rawValue: raw.lowercased()) else {
                    return .failure(.init(message: "`level` is info, success or error."))
                }
                request.level = level
            }
        case .ask:
            if let value = arguments["options"], !(value is NSNull) {
                guard let list = value as? [Any], let options = IslandProtocol.options(list) else {
                    return .failure(.init(message: "`options` takes 1 to 6 different choices."))
                }
                request.options = options
            }
            if let value = arguments["timeout"], !(value is NSNull) {
                guard let number = value as? NSNumber, !IslandProtocol.isBool(number),
                      number.doubleValue.rounded() == number.doubleValue, number.doubleValue >= 1,
                      number.doubleValue <= Double(IslandProtocol.maximumTimeout) else {
                    return .failure(.init(message: "`timeout` is a number of seconds from 1 to \(IslandProtocol.maximumTimeout)."))
                }
                request.timeout = Int(number.doubleValue)
            }
            if let value = arguments["default"], !(value is NSNull) {
                guard let raw = value as? String else { return .failure(.init(message: "`default` must be one of the options.")) }
                let wanted = IslandProtocol.clean(raw, keepsLines: false).lowercased()
                guard let option = request.options.first(where: { $0.lowercased() == wanted }) else {
                    return .failure(.init(message: "`default` must be one of the options."))
                }
                fallback = option
            }
        }
        return .success((request, fallback))
    }

    /// The tool result for what the island said.
    static func result(_ outcome: IslandClient.Outcome, request: IslandProtocol.Request, fallback: String?) -> [String: Any] {
        switch outcome {
        case .noIsland:
            return failure("Openbar isn't running, or its Sessions are off, so nothing reached the user.")
        case .lateness where request.hook == .notify:
            return failure("Openbar didn't answer.")
        case .lateness:
            return answer(nil, reason: .timeout, fallback: fallback)
        case .reply(let reply):
            let reason = reply["reason"]?.string.flatMap(IslandProtocol.Reason.init(rawValue:))
            if request.hook == .notify {
                if reply["ok"]?.bool == true {
                    return ["content": [["type": "text", "text": "Shown in the island."]], "structuredContent": ["ok": true]]
                }
                return failure(refusal(reason, detail: reply["detail"]?.string))
            }
            if let choice = reply["answer"]?.string {
                return ["content": [["type": "text", "text": choice]], "structuredContent": ["answer": choice]]
            }
            switch reason {
            case .timeout?, .dismissed?, .hidden?: return answer(nil, reason: reason!, fallback: fallback)
            default: return failure(refusal(reason, detail: reply["detail"]?.string))
            }
        }
    }

    private static func answer(_ choice: String?, reason: IslandProtocol.Reason, fallback: String?) -> [String: Any] {
        if reason == .timeout, let fallback {
            return ["content": [["type": "text", "text": fallback]],
                    "structuredContent": ["answer": fallback, "reason": "timeout", "default": true]]
        }
        let text: String = switch reason {
        case .timeout: "No answer: the question timed out."
        case .dismissed: "No answer: the user dismissed the question."
        case .hidden: "No answer: the island hides this project's folder, so the question wasn't shown. Ask in the chat instead."
        default: "No answer."
        }
        return ["content": [["type": "text", "text": text]],
                "structuredContent": ["answer": NSNull(), "reason": reason.rawValue]]
    }

    private static func refusal(_ reason: IslandProtocol.Reason?, detail: String?) -> String {
        switch reason {
        case .rateLimited?: "The island refused it: too many requests in the last minute."
        case .busy?: "The island refused it: too many questions are already waiting."
        case .unsupported?: "This Openbar doesn't understand the request; it may need an update."
        default: detail.map { "The island refused it (\($0))." } ?? "The island refused it."
        }
    }

    private static func failure(_ text: String) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": true]
    }

    static var version: String {
        IslandClient.enclosingInfo()?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    static let tools: [[String: Any]] = [
        [
            "name": "notify",
            "title": "Show a notice",
            "description": "Show a short notice in the Openbar island at the top of the user's screen, for example that a long task finished or failed. Returns at once; the user doesn't need to react.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "text": ["type": "string", "description": "What to tell the user, in a sentence or two (up to 1000 characters)."],
                    "title": ["type": "string", "description": "An optional short heading (up to 80 characters)."],
                    "level": ["type": "string", "enum": ["info", "success", "error"], "description": "The notice's mark and color. Defaults to info."],
                    "project": ["type": "string", "description": "The project folder it's about. Defaults to the folder the agent runs in."],
                ],
                "required": ["text"],
                "additionalProperties": false,
            ],
            "outputSchema": [
                "type": "object",
                "properties": ["ok": ["type": "boolean"]],
                "required": ["ok"],
            ],
            "annotations": ["readOnlyHint": false, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false],
        ],
        [
            "name": "ask",
            "title": "Ask the user",
            "description": "Ask the user a question in the Openbar island and wait for the answer. Without options it's a yes/no question. Returns the chosen option, or no answer with the reason (timeout, dismissed, or hidden when the user hides this project's notices).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "text": ["type": "string", "description": "The question (up to 1000 characters)."],
                    "options": ["type": "array", "items": ["type": "string"], "minItems": 1, "maxItems": 6,
                                "description": "The choices, one button each (up to 40 characters each). Defaults to yes and no."],
                    "timeout": ["type": "integer", "minimum": 1, "maximum": 86400, "description": "Seconds to wait for an answer. Defaults to 300."],
                    "default": ["type": "string", "description": "The option that counts as the answer if time runs out."],
                    "title": ["type": "string", "description": "An optional short heading (up to 80 characters)."],
                    "project": ["type": "string", "description": "The project folder it's about. Defaults to the folder the agent runs in."],
                ],
                "required": ["text"],
                "additionalProperties": false,
            ],
            "outputSchema": [
                "type": "object",
                "properties": [
                    "answer": ["type": ["string", "null"]],
                    "reason": ["type": "string", "enum": ["timeout", "dismissed", "hidden"]],
                    "default": ["type": "boolean"],
                ],
                "required": ["answer"],
            ],
            "annotations": ["readOnlyHint": true, "destructiveHint": false, "idempotentHint": false, "openWorldHint": false],
        ],
    ]

    static func result(id: Any, _ result: [String: Any]) -> Data {
        encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    static func error(id: Any, code: Int, message: String) -> Data {
        encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    static func encode(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])) ?? Data()
    }
}
