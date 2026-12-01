// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Darwin
import Foundation

/// OpenClaw, the personal agent (`openclaw`, #316). One gateway runs every
/// session, whether its turn came from the terminal UI (`openclaw tui`), the
/// Control UI or a chat app. The island puts a plugin of its own into the
/// gateway: a folder in `<state>/extensions` and an entry in `openclaw.json`
/// that enables it and lets it hear the turns (`allowConversationAccess`),
/// which OpenClaw keeps from plugins it didn't ship.
///
/// The plugin tells the island what each session does. While the island
/// runs it is also an approval client of the gateway, as the gateway's owner
/// with its token: the gateway sends it the approvals OpenClaw asks for
/// (`exec.approval.requested`), the island's answer goes back with
/// `approval.resolve`, and a reply with `chat.send`. OpenClaw asks for none
/// unless the person turned its exec approvals on.
enum AgentOpenClaw {
    // MARK: Places

    /// OpenClaw's state folder: `OPENCLAW_STATE_DIR`, or `.openclaw` (with a
    /// profile, `.openclaw-<profile>`) in `OPENCLAW_HOME` or the home folder.
    static func folder(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let state = environment["OPENCLAW_STATE_DIR"].flatMap({ $0.isEmpty ? nil : $0 }) {
            return URL(fileURLWithPath: state)
        }
        let base = environment["OPENCLAW_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } ?? home
        let profile = environment["OPENCLAW_PROFILE"].flatMap { $0.isEmpty || $0 == "default" ? nil : $0 }
        return base.appending(path: profile.map { ".openclaw-\($0)" } ?? ".openclaw")
    }

    /// The config the gateway reads: `OPENCLAW_CONFIG_PATH`, or `openclaw.json` in the state folder.
    static func config(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["OPENCLAW_CONFIG_PATH"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? folder(home: home, environment: environment).appending(path: "openclaw.json")
    }

    /// The plugin's id, which names its folder too: the app's, so the
    /// Developer build and the release each have their own.
    static func id(bundle: String) -> String { AgentHookInstaller.ownName(bundle) }

    /// The island's plugin folder in a state folder.
    static func plugin(folder: URL, bundle: String) -> URL {
        folder.appending(path: "extensions/\(id(bundle: bundle))")
    }

    /// The plugin's code, the file the Hooks page shows.
    static func entry(folder: URL, bundle: String) -> URL {
        plugin(folder: folder, bundle: bundle).appending(path: "index.js")
    }

    // MARK: Files

    static func source(socket: String, bundle: String) -> Data {
        let text = AgentHookInstaller.opencodeSource(AgentOpenClawPlugin.source, socket: socket, bundle: bundle)
            .replacingOccurrences(of: "__OPENBAR_ID__", with: id(bundle: bundle))
        return Data(text.utf8)
    }

    static func manifest(bundle: String) -> Data {
        json([
            "id": id(bundle: bundle),
            "name": "Openbar",
            "description": "Shows OpenClaw's sessions in Openbar's Dynamic Island.",
            "activation": ["onStartup": true],
            "configSchema": ["type": "object", "additionalProperties": false, "properties": [String: Any]()],
        ])
    }

    static func package(bundle: String) -> Data {
        json([
            "name": id(bundle: bundle),
            "version": "1.0.0",
            "private": true,
            "type": "module",
            "openclaw": ["extensions": ["./index.js"]],
        ])
    }

    private static func json(_ object: [String: Any]) -> Data {
        var data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]))
            ?? Data()
        data.append(0x0A)
        return data
    }

    // MARK: Config

    /// The island's entry under `plugins.entries`: on, and hearing the turns.
    static func configEntry() -> [String: Any] {
        ["enabled": true, "hooks": ["allowConversationAccess": true]]
    }

    /// Whether the config holds the island's entry, and lets it load where
    /// the person keeps a `plugins.allow` list.
    static func configHolds(_ settings: [String: Any], bundle: String) -> Bool {
        let plugins = settings["plugins"] as? [String: Any] ?? [:]
        let own = (plugins["entries"] as? [String: Any])?[id(bundle: bundle)] as? [String: Any]
        guard own?["enabled"] as? Bool == true,
              (own?["hooks"] as? [String: Any])?["allowConversationAccess"] as? Bool == true else { return false }
        let allow = plugins["allow"] as? [String] ?? []
        return allow.isEmpty || allow.contains(id(bundle: bundle))
    }

    /// The config with the island's entry, every other key as it was. A
    /// `plugins.allow` list the person keeps gets the plugin's id too.
    static func configInstalling(_ settings: [String: Any], bundle: String) -> [String: Any] {
        let name = id(bundle: bundle)
        var settings = settings
        var plugins = settings["plugins"] as? [String: Any] ?? [:]
        var entries = plugins["entries"] as? [String: Any] ?? [:]
        var own = entries[name] as? [String: Any] ?? [:]
        own["enabled"] = true
        var hooks = own["hooks"] as? [String: Any] ?? [:]
        hooks["allowConversationAccess"] = true
        own["hooks"] = hooks
        entries[name] = own
        plugins["entries"] = entries
        if var allow = plugins["allow"] as? [String], !allow.isEmpty, !allow.contains(name) {
            allow.append(name)
            plugins["allow"] = allow
        }
        settings["plugins"] = plugins
        return settings
    }

    /// The config without the island's entry or its id in `plugins.allow`.
    static func configRemoving(_ settings: [String: Any], bundle: String) -> [String: Any] {
        let name = id(bundle: bundle)
        guard var plugins = settings["plugins"] as? [String: Any] else { return settings }
        var settings = settings
        if var entries = plugins["entries"] as? [String: Any], entries[name] != nil {
            entries[name] = nil
            plugins["entries"] = entries
        }
        if let allow = plugins["allow"] as? [String], allow.contains(name) {
            plugins["allow"] = allow.filter { $0 != name }
        }
        settings["plugins"] = plugins
        return settings
    }

    // MARK: Installing

    /// Installed when the plugin's files are the current ones and the config
    /// holds its entry; outdated when anything of the island's is there.
    static func state(folder: URL, config: URL, socket: String, bundle: String) throws -> AgentHookInstaller.State {
        let settings = try ClaudeHookInstaller.read(config)
        let plugin = plugin(folder: folder, bundle: bundle)
        let code = try ClaudeHookInstaller.contents(plugin.appending(path: "index.js"))
        let current = code == source(socket: socket, bundle: bundle)
            && (try? ClaudeHookInstaller.contents(plugin.appending(path: "openclaw.plugin.json"))) == manifest(bundle: bundle)
            && (try? ClaudeHookInstaller.contents(plugin.appending(path: "package.json"))) == package(bundle: bundle)
        if current, configHolds(settings, bundle: bundle) { return .installed }
        let entries = (settings["plugins"] as? [String: Any])?["entries"] as? [String: Any] ?? [:]
        return code != nil || entries[id(bundle: bundle)] != nil ? .outdated : .missing
    }

    /// Writes the plugin's folder, then its entry beside the person's in the
    /// config, a copy of which is kept first. A folder of that name that
    /// isn't the island's is left alone.
    static func install(folder: URL, config: URL, socket: String, bundle: String) throws {
        // An unreadable config (one with comments, which JSON5 allows) is left to the person.
        _ = try ClaudeHookInstaller.read(config)
        let plugin = plugin(folder: folder, bundle: bundle)
        let marker = AgentHookInstaller.marker(bundle: bundle)
        if let existing = try ClaudeHookInstaller.contents(plugin.appending(path: "index.js")),
           existing.range(of: Data(marker.utf8)) == nil {
            throw ClaudeHookInstaller.Failure.unwritable("\(plugin.lastPathComponent) is not the island's")
        }
        let manager = FileManager.default
        let extensions = plugin.deletingLastPathComponent()
        if !manager.fileExists(atPath: extensions.path) { HookFolders.noteMade(extensions) }
        do {
            try manager.createDirectory(at: plugin, withIntermediateDirectories: true)
            for (name, data) in [("package.json", package(bundle: bundle)), ("openclaw.plugin.json", manifest(bundle: bundle)),
                                 ("index.js", source(socket: socket, bundle: bundle))] {
                let url = plugin.appending(path: name)
                if manager.contents(atPath: url.path) == data { continue }
                try data.write(to: url, options: .atomic)
            }
        } catch {
            throw ClaudeHookInstaller.Failure.unwritable(error.localizedDescription)
        }
        try ClaudeHookInstaller.update(config) { configInstalling($0, bundle: bundle) }
    }

    /// Takes the island's entry out of the config, a copy kept, and its
    /// plugin folder away, so OpenClaw finds nothing of it left.
    static func remove(folder: URL, config: URL, bundle: String) throws {
        if try ClaudeHookInstaller.contents(config) != nil {
            try ClaudeHookInstaller.update(config) { configRemoving($0, bundle: bundle) }
        }
        let plugin = plugin(folder: folder, bundle: bundle)
        let marker = AgentHookInstaller.marker(bundle: bundle)
        guard let code = try ClaudeHookInstaller.contents(plugin.appending(path: "index.js")),
              code.range(of: Data(marker.utf8)) != nil else { return }
        do { try FileManager.default.removeItem(at: plugin) } catch {
            throw ClaudeHookInstaller.Failure.unwritable(error.localizedDescription)
        }
    }

    // MARK: Its terminal

    /// Whether a process is OpenClaw's gateway, which names itself so.
    static func isGateway(_ pid: Int32) -> Bool { title(of: pid) == "openclaw-gateway" }

    /// OpenClaw's terminal UIs: Node processes that named themselves
    /// `openclaw` and have a controlling terminal. The gateway names itself
    /// `openclaw-gateway`; a short `openclaw` command comes and goes.
    static func terminals() -> [Int32] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard filled > 0 else { return [] }
        let found = pids.prefix(Int(filled)).filter { pid in
            guard pid > 1 else { return false }
            var name = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
            guard proc_name(pid, &name, UInt32(name.count)) > 0, String(cString: name).hasPrefix("node") else { return false }
            return title(of: pid) == "openclaw" && ClaudeSessionHosts.tty(of: pid) != nil
        }
        return firstOfChains(Array(found), parent: AgentHookProcess.parent(of:))
    }

    /// `openclaw` may start itself again under the first process: one
    /// terminal UI is then a chain of them, and only its first counts.
    static func firstOfChains(_ found: [Int32], parent: (Int32) -> Int32?) -> [Int32] {
        found.filter { pid in parent(pid).map { !found.contains($0) } ?? true }.sorted()
    }

    /// The terminal UI that shows the gateway's sessions: the only one
    /// running. With several, none: nothing tells which session each shows.
    static func terminal(among terminals: [Int32]) -> Int32? {
        terminals.count == 1 ? terminals[0] : nil
    }

    /// The name a process gave itself: its first argument, which Node
    /// writes `process.title` over.
    static func title(of pid: Int32) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return firstArgument(Array(buffer.prefix(size)))
    }

    /// The first argument in `KERN_PROCARGS2`'s layout: the argument count,
    /// the executable's path and its padding, then the arguments.
    static func firstArgument(_ bytes: [UInt8]) -> String? {
        let countSize = MemoryLayout<Int32>.size
        guard bytes.count > countSize else { return nil }
        var index = countSize
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        let start = index
        while index < bytes.count, bytes[index] != 0 { index += 1 }
        guard index > start else { return nil }
        return String(decoding: bytes[start..<index], as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
}
