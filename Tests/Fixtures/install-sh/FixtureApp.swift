// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// A stand-in for Openbar in Tests/InstallScriptTests.sh, under a bundle id of
// its own. It writes a line to the file its preferences name when it starts
// and when it quits, with its version and the "marker" setting, so the test
// can see the installer quit it politely and the new copy read the old
// copy's settings. With refuseQuit set it says no to Quit, as an app busy
// with something would.

import AppKit

final class FixtureDelegate: NSObject, NSApplicationDelegate {
    private let defaults = UserDefaults.standard
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    private func report(_ line: String) {
        guard let path = defaults.string(forKey: "reportPath") else { return }
        let text = line + "\n"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            handle.closeFile()
        } else {
            FileManager.default.createFile(atPath: path, contents: Data(text.utf8))
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        report("launch \(version) \(defaults.string(forKey: "marker") ?? "-")")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if defaults.bool(forKey: "refuseQuit") {
            report("refused \(version)")
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        report("quit \(version)")
    }
}

let app = NSApplication.shared
let delegate = FixtureDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
