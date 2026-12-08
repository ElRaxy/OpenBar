// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Darwin
import Foundation
#if canImport(IslandProtocol)
import IslandProtocol
#endif

/// `openbar notify`, `openbar ask` and `openbar mcp` on the Mac (#410), the
/// same as `Openbar.exe notify …` on Windows and Linux.
enum OpenbarCommand {
    enum Exit {
        static let done: Int32 = 0
        static let no: Int32 = 1
        static let noIsland: Int32 = 2
        static let timeout: Int32 = 3
        static let hidden: Int32 = 4
        static let refused: Int32 = 5
        static let usage: Int32 = 64
    }

    static let usage = """
    Usage:
      openbar notify TEXT [--title TITLE] [--source NAME] [--project DIR] [--level info|success|error] [--json]
      openbar ask TEXT [--options A,B,…] [--timeout SECONDS] [--default OPTION]
                       [--title TITLE] [--source NAME] [--project DIR] [--json]
      openbar mcp

    Puts a notice or a question in the Openbar island. ask prints the answer.
    Exit codes: 0 done or yes, 1 no or dismissed, 2 no island, 3 timed out,
    4 hidden folder, 5 refused, 64 wrong arguments.
    More: https://github.com/wrr-studio/OpenBar/blob/main/docs/island-protocol.md
    """

    struct Invocation: Equatable {
        enum Command: Equatable { case notify, ask, mcp, help, version }
        var command: Command
        var request: IslandProtocol.Request? = nil
        var fallback: String? = nil
        var json = false
        /// The choices are Yes and No: "no" exits 1.
        var yesNo = true
    }

    struct UsageError: Error, Equatable {
        let message: String
    }

    /// The process this command was started from, for a source nobody named.
    struct Parent: Equatable {
        var name: String
        var arguments: [String] = []
    }

    // MARK: Arguments

    static func parse(_ arguments: [String], cwd: String, home: String,
                      parent: () -> Parent? = { Parent.current() }) -> Result<Invocation, UsageError> {
        // `openbar` alone shows how to use it, as on Windows and Linux.
        guard let first = arguments.first else { return .success(Invocation(command: .help)) }
        switch first {
        case "-h", "--help", "help": return .success(Invocation(command: .help))
        case "-V", "--version", "version": return .success(Invocation(command: .version))
        case "mcp":
            guard arguments.count == 1 else { return .failure(UsageError(message: "mcp takes no arguments")) }
            return .success(Invocation(command: .mcp))
        case "notify", "ask": break
        default: return .failure(UsageError(message: "unknown command \(first)"))
        }
        let hook: IslandProtocol.Hook = first == "ask" ? .ask : .notify
        let valued = ["--title", "--source", "--project", "--level", "--options", "--timeout", "--default"]
        let askOnly: Set = ["--options", "--timeout", "--default"]
        var values: [String: String] = [:]
        var words: [String] = []
        var json = false
        var rest = arguments.dropFirst()[...]
        var literal = false
        while let argument = rest.popFirst() {
            // Only `--` starts an option, so "-5 degrees" is text.
            if literal || !argument.hasPrefix("--") {
                words.append(argument)
                continue
            }
            if argument == "--" { literal = true; continue }
            if argument == "--json" { json = true; continue }
            if argument == "--help" { return .success(Invocation(command: .help)) }
            var name = argument
            var value: String?
            if let equals = argument.firstIndex(of: "="), argument.hasPrefix("--") {
                name = String(argument[..<equals])
                value = String(argument[argument.index(after: equals)...])
            }
            guard valued.contains(name) else { return .failure(UsageError(message: "unknown option \(name)")) }
            if hook == .notify, askOnly.contains(name) {
                return .failure(UsageError(message: "\(name) is for ask"))
            }
            if value == nil { value = rest.popFirst() }
            guard let value else { return .failure(UsageError(message: "\(name) needs a value")) }
            values[name] = value
        }
        let text = IslandProtocol.clean(words.joined(separator: " "), keepsLines: true)
        guard !text.isEmpty else { return .failure(UsageError(message: "the text is missing")) }
        var request = IslandProtocol.Request(hook: hook, source: "", text: IslandProtocol.cut(text, to: IslandProtocol.maximumText))
        request.pid = getpid()
        if let title = values["--title"].map({ IslandProtocol.cut(IslandProtocol.clean($0, keepsLines: false), to: IslandProtocol.maximumTitle) }),
           !title.isEmpty {
            request.title = title
        }
        if let raw = values["--project"] {
            guard let project = folder(raw, cwd: cwd, home: home) else {
                return .failure(UsageError(message: "--project needs a folder"))
            }
            request.project = project
        }
        if let raw = values["--level"] {
            guard let level = IslandProtocol.Level(rawValue: raw) else {
                return .failure(UsageError(message: "--level is info, success or error"))
            }
            request.level = level
        }
        if let raw = values["--options"] {
            let list = raw.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard let options = IslandProtocol.options(list) else {
                return .failure(UsageError(message: "--options takes 1 to 6 different choices, separated by commas"))
            }
            request.options = options
        }
        if let raw = values["--timeout"] {
            guard let seconds = Int(raw.trimmingCharacters(in: .whitespaces)), (1...IslandProtocol.maximumTimeout).contains(seconds) else {
                return .failure(UsageError(message: "--timeout is a number of seconds from 1 to \(IslandProtocol.maximumTimeout)"))
            }
            request.timeout = seconds
        }
        var fallback: String?
        if let raw = values["--default"] {
            let wanted = IslandProtocol.clean(raw, keepsLines: false).lowercased()
            guard let option = request.options.first(where: { $0.lowercased() == wanted }) else {
                return .failure(UsageError(message: "--default must be one of the options"))
            }
            fallback = option
        }
        let named = values["--source"].map { IslandProtocol.cut(IslandProtocol.clean($0, keepsLines: false), to: IslandProtocol.maximumSource) }
        let source = [named, request.title].compactMap { $0 }.first { !$0.isEmpty }
            ?? defaultSource(parent())
        request.source = IslandProtocol.cut(source, to: IslandProtocol.maximumSource)
        return .success(Invocation(command: hook == .ask ? .ask : .notify, request: request, fallback: fallback, json: json,
                                   yesNo: isYesNo(request.options)))
    }

    /// Whether the choices are Yes and No, in any case and order: then a No
    /// exits 1, so `if openbar ask …` never goes ahead on the red button.
    static func isYesNo(_ options: [String]) -> Bool {
        options.count == 2 && Set(options.map { $0.lowercased() }) == ["yes", "no"]
    }

    /// `~`, relative and absolute folders, as an absolute standardized path.
    static func folder(_ raw: String, cwd: String, home: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var path = trimmed
        if path == "~" { path = home } else if path.hasPrefix("~/") { path = home + path.dropFirst() }
        if !path.hasPrefix("/") { path = (cwd as NSString).appendingPathComponent(path) }
        return IslandProtocol.folder(path)
    }

    static let shells: Set = ["sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh", "nu", "pwsh", "xonsh", "elvish"]
    static let interpreters = ["python", "node", "ruby", "perl", "deno", "bun", "php", "osascript", "swift"]

    /// The script that ran this command, the program that did, or
    /// "Terminal" for a shell typed into.
    static func defaultSource(_ parent: Parent?) -> String {
        guard let parent else { return "Terminal" }
        var name = (parent.name as NSString).lastPathComponent
        if name.hasPrefix("-") { name.removeFirst() } // a login shell
        let runsScripts = shells.contains(name) || interpreters.contains { name.hasPrefix($0) }
        if runsScripts {
            var skip = false
            for argument in parent.arguments.dropFirst() {
                if skip { skip = false; continue }
                // `bash -c '…'` (or `-lc`, `-ec`) runs a line, not a file;
                // so does `node -e`.
                if argument == "-c" || argument == "-e" || argument == "--eval" || argument == "-Command" { break }
                if shells.contains(name), argument.count <= 6, argument.hasPrefix("-"), !argument.hasPrefix("--"),
                   argument.dropFirst().allSatisfy(\.isLetter), argument.contains("c") { break }
                if argument.hasPrefix("-") { if argument == "-m" { skip = true }; continue }
                let file = (argument as NSString).lastPathComponent
                return file.isEmpty ? name : file
            }
        }
        if shells.contains(name) || name.isEmpty { return "Terminal" }
        return name
    }

    // MARK: Running

    struct Output: Equatable {
        var stdout: String? = nil
        var stderr: String? = nil
        var code: Int32
    }

    static func main(_ arguments: [String]) -> Int32 {
        let environment = ProcessInfo.processInfo.environment
        let cwd = FileManager.default.currentDirectoryPath
        let home = environment["HOME"] ?? FileManager.default.homeDirectoryForCurrentUser.path
        switch parse(arguments, cwd: cwd, home: home) {
        case .failure(let error):
            FileHandle.standardError.write(Data("openbar: \(error.message)\n\n\(usage)\n".utf8))
            return Exit.usage
        case .success(let invocation):
            switch invocation.command {
            case .help:
                print(usage)
                return Exit.done
            case .version:
                print("openbar \(IslandClient.enclosingInfo()?["CFBundleShortVersionString"] as? String ?? "dev")")
                return Exit.done
            case .mcp:
                OpenbarMCP(socket: IslandClient.socketPath(), cwd: cwd, home: home).run()
                return Exit.done
            case .notify, .ask:
                guard let request = invocation.request else { return Exit.usage }
                let wait = request.hook == .ask ? TimeInterval(request.timeout) + 5 : 5
                let outcome = IslandClient.send(IslandProtocol.encode(request), to: IslandClient.socketPath(), wait: wait)
                let output = output(outcome, request: request, fallback: invocation.fallback, json: invocation.json,
                                    yesNo: invocation.yesNo)
                if let text = output.stdout { print(text) }
                if let text = output.stderr { FileHandle.standardError.write(Data("openbar: \(text)\n".utf8)) }
                return output.code
            }
        }
    }

    /// What the command prints and how it exits, for what came back.
    /// `yesNo`: the choices are Yes and No (`isYesNo`), so a No exits 1.
    static func output(_ outcome: IslandClient.Outcome, request: IslandProtocol.Request, fallback: String?,
                       json: Bool, yesNo: Bool = true) -> Output {
        let ask = request.hook == .ask
        var reply: [String: AnyHashableJSON]
        switch outcome {
        case .noIsland:
            let body: [String: AnyHashableJSON] = ask ? ["answer": .null, "reason": .string("no-island")]
                : ["ok": .bool(false), "reason": .string("no-island")]
            return Output(stdout: json ? encode(body) : nil,
                          stderr: json ? nil : "no island is running (open Openbar with Sessions on)", code: Exit.noIsland)
        case .lateness:
            reply = ask ? ["answer": .null, "reason": .string(IslandProtocol.Reason.timeout.rawValue)]
                : ["ok": .bool(false), "reason": .string("no-island")]
            if !ask {
                return Output(stdout: json ? encode(reply) : nil,
                              stderr: json ? nil : "the island did not answer", code: Exit.noIsland)
            }
        case .reply(let body):
            reply = body
        }
        let reason = reply["reason"]?.string.flatMap(IslandProtocol.Reason.init(rawValue:))
        if !ask {
            if reply["ok"]?.bool == true { return Output(stdout: json ? encode(reply) : nil, code: Exit.done) }
            return refused(reason, reply: reply, json: json)
        }
        if let answer = reply["answer"]?.string {
            let code = yesNo && answer.lowercased() == "no" ? Exit.no : Exit.done
            return Output(stdout: json ? encode(reply) : answer, code: code)
        }
        switch reason {
        case .timeout?:
            if let fallback {
                let body: [String: AnyHashableJSON] = ["answer": .string(fallback), "reason": .string("timeout"), "default": .bool(true)]
                let code = yesNo && fallback.lowercased() == "no" ? Exit.no : Exit.done
                return Output(stdout: json ? encode(body) : fallback, code: code)
            }
            return Output(stdout: json ? encode(reply) : nil, stderr: json ? nil : "no answer in time", code: Exit.timeout)
        case .dismissed?:
            return Output(stdout: json ? encode(reply) : nil, code: Exit.no)
        case .hidden?:
            return Output(stdout: json ? encode(reply) : nil,
                          stderr: json ? nil : "the island hides this project's folder, so it won't ask", code: Exit.hidden)
        default:
            return refused(reason, reply: reply, json: json)
        }
    }

    private static func refused(_ reason: IslandProtocol.Reason?, reply: [String: AnyHashableJSON], json: Bool) -> Output {
        let why: String = switch reason {
        case .rateLimited?: "too many requests in the last minute"
        case .busy?: "too many questions are already waiting"
        case .unsupported?: "this Openbar doesn't understand the request; update it"
        case .invalid?: "the island refused the request (\(reply["detail"]?.string ?? "invalid"))"
        default: "the island refused the request"
        }
        return Output(stdout: json ? encode(reply) : nil, stderr: json ? nil : why, code: Exit.refused)
    }

    static func encode(_ body: [String: AnyHashableJSON]) -> String {
        let object = body.mapValues(\.json)
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}

extension OpenbarCommand.Parent {
    /// The parent process's name and arguments, read from the kernel.
    static func current() -> Self? {
        let pid = getppid()
        guard pid > 1 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return byPath(pid) }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return byPath(pid) }
        return parse(procargs: Array(buffer.prefix(size))) ?? byPath(pid)
    }

    /// KERN_PROCARGS2: argc, the executable's path, padding, then argv.
    static func parse(procargs buffer: [UInt8]) -> Self? {
        guard buffer.count > 4 else { return nil }
        let argc = Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        var index = 4
        while index < buffer.count, buffer[index] != 0 { index += 1 }
        while index < buffer.count, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < argc, index < buffer.count {
            let start = index
            while index < buffer.count, buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        guard let first = arguments.first else { return nil }
        return Self(name: first, arguments: arguments)
    }

    private static func byPath(_ pid: pid_t) -> Self? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return Self(name: String(cString: buffer))
    }
}
