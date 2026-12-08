// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Foundation

/// The `openbar` command inside the app (`Contents/Helpers/openbar`), and
/// the link that puts it on the PATH (#410). Settings links it in
/// `/usr/local/bin`, asking for an administrator's password when that folder
/// can't be written. Homebrew's cask links it in `/opt/homebrew/bin` with its
/// `binary` stanza; Settings counts that link as installed but never writes
/// there, so `brew upgrade` never finds a link it didn't make.
enum CommandLineTool {
    static let name = "openbar"
    /// Where a link is looked for.
    static let folders = ["/usr/local/bin", "/opt/homebrew/bin"]
    /// Where Settings puts one.
    static let installFolders = ["/usr/local/bin"]

    enum State: Equatable {
        /// This copy of the app has no command inside (a bare debug binary).
        case missing
        case notInstalled
        case installed(String)
        /// Another program of that name is in the way; it is left alone.
        case occupied(String)
    }

    enum Failure: Error, Equatable {
        case missing
        case occupied(String)
        case cancelled
        case other(String)
    }

    /// The command in this app's bundle.
    static func bundled(in bundle: URL = Bundle.main.bundleURL, fileManager: FileManager = .default) -> String? {
        let path = bundle.appending(path: "Contents/Helpers/\(name)").path
        return fileManager.isExecutableFile(atPath: path) ? path : nil
    }

    /// Whether a link leads to the command inside an Openbar app: this one,
    /// another copy, or the Developer build.
    static func isOurs(destination: String) -> Bool {
        destination.hasSuffix(".app/Contents/Helpers/\(name)")
    }

    /// Where a link at `path` leads, followed once; nil for anything not a link.
    static func destination(of path: String, fileManager: FileManager = .default) -> String? {
        guard let target = try? fileManager.destinationOfSymbolicLink(atPath: path) else { return nil }
        if target.hasPrefix("/") { return (target as NSString).standardizingPath }
        return (((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent(target) as NSString)
            .standardizingPath
    }

    static func exists(_ path: String, fileManager: FileManager = .default) -> Bool {
        (try? fileManager.attributesOfItem(atPath: path)) != nil
    }

    /// Whether Settings made, and may take away, a link at `path`; Homebrew's
    /// is Homebrew's to remove.
    static func ownsLink(_ path: String) -> Bool {
        installFolders.contains((path as NSString).deletingLastPathComponent)
    }

    static func state(bundled: String?, folders: [String] = folders, fileManager: FileManager = .default) -> State {
        guard bundled != nil else { return .missing }
        var occupied: String?
        for folder in folders {
            let link = (folder as NSString).appendingPathComponent(name)
            guard exists(link, fileManager: fileManager) else { continue }
            if let target = destination(of: link, fileManager: fileManager), isOurs(destination: target) {
                // A link left by an app since moved or deleted runs nothing:
                // Install puts a working one in its place.
                if fileManager.isExecutableFile(atPath: target) { return .installed(link) }
                continue
            }
            if occupied == nil { occupied = link }
        }
        return occupied.map(State.occupied) ?? .notInstalled
    }

    /// Where a link can go without a password: the first folder that exists,
    /// can be written, and holds no other `openbar`.
    static func writableFolder(_ folders: [String] = folders, fileManager: FileManager = .default) -> String? {
        folders.first { folder in
            var directory: ObjCBool = false
            let link = (folder as NSString).appendingPathComponent(name)
            let free = !exists(link, fileManager: fileManager)
                || destination(of: link, fileManager: fileManager).map(isOurs(destination:)) == true
            return fileManager.fileExists(atPath: folder, isDirectory: &directory) && directory.boolValue
                && fileManager.isWritableFile(atPath: folder) && free
        }
    }

    /// Links the command. Blocking: it may wait on the password prompt.
    static func install(bundled: String?, folders: [String] = installFolders, fileManager: FileManager = .default,
                        privileged: (String) -> Failure? = runPrivileged) -> Result<String, Failure> {
        guard let bundled else { return .failure(.missing) }
        // Someone else's `openbar` first in line is never replaced.
        if case .occupied(let path) = state(bundled: bundled, folders: Array(folders.prefix(1)), fileManager: fileManager) {
            return .failure(.occupied(path))
        }
        if let folder = writableFolder(folders, fileManager: fileManager) {
            let link = (folder as NSString).appendingPathComponent(name)
            do {
                if exists(link, fileManager: fileManager) { try fileManager.removeItem(atPath: link) }
                try fileManager.createSymbolicLink(atPath: link, withDestinationPath: bundled)
                return .success(link)
            } catch {
                return .failure(.other(error.localizedDescription))
            }
        }
        guard let folder = folders.first else { return .failure(.other("no folder")) }
        let link = (folder as NSString).appendingPathComponent(name)
        let command = "/bin/mkdir -p \(quoted(folder)) && /bin/ln -sfn \(quoted(bundled)) \(quoted(link))"
        if let failure = privileged(command) { return .failure(failure) }
        return .success(link)
    }

    /// Takes away every link of ours on the list; anything else stays.
    static func uninstall(folders: [String] = installFolders, fileManager: FileManager = .default,
                          privileged: (String) -> Failure? = runPrivileged) -> Failure? {
        var locked: [String] = []
        for folder in folders {
            let link = (folder as NSString).appendingPathComponent(name)
            guard let target = destination(of: link, fileManager: fileManager), isOurs(destination: target) else { continue }
            do { try fileManager.removeItem(atPath: link) } catch { locked.append(link) }
        }
        guard !locked.isEmpty else { return nil }
        return privileged(locked.map { "/bin/rm -f \(quoted($0))" }.joined(separator: " && "))
    }

    /// `'…'` for the shell.
    static func quoted(_ text: String) -> String {
        let escaped = text.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    static let prompt = "Openbar wants to link its openbar command into /usr/local/bin."

    /// Through `AdminShell`, which brings the app forward for the password
    /// dialog and never stacks two. It tells only that the command didn't
    /// run: most often Cancel.
    static func runPrivileged(_ command: String) -> Failure? {
        AdminShell.runSync(command, prompt: prompt) ? nil : .cancelled
    }
}
