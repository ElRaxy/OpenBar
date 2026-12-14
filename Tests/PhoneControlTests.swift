// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Session control from the phone (#497): /mode, /compact, /usage and
/// /resume, against the cases Windows and Linux check too.
enum PhoneControlTests {
    static let casesPath = "windows/src-tauri/src/phone/control_cases.json"

    static func canonical(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "null" }
        return (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "<not JSON: \(value)>"
    }

    static func mode(_ raw: Any?) -> PhoneMode? { (raw as? String).flatMap(PhoneMode.init(rawValue:)) }

    static func run(_ suite: TestSuite) {
        guard let data = FileManager.default.contents(atPath: casesPath),
              let cases = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            suite.run("phone control: shared cases") { suite.expect(false, "control cases readable at \(casesPath)") }
            return
        }
        suite.expect(!(cases["about"] as? String ?? "").isEmpty, "the control cases say what they are")

        suite.run("phone control: Claude Code's mode from its footer") {
            let items = cases["footers"] as? [[String: Any]] ?? []
            suite.expect(items.count >= 8, "footer cases are there")
            for item in items {
                let lines = item["lines"] as? [String] ?? []
                let expected = item["mode"] as? String
                let got = PhoneModeSwitch.claudeMode(lines)?.rawValue
                suite.expect(got == expected, "\(item["name"] ?? "?"): \(got ?? "nil") is \(expected ?? "nil")")
            }
        }

        suite.run("phone control: Shift+Tab until the footer shows the mode") {
            let items = cases["steps"] as? [[String: Any]] ?? []
            suite.expect(items.count >= 8, "step cases are there")
            for item in items {
                let current = (item["current"] as? String).flatMap(ClaudeFooterMode.init(rawValue:))
                guard let target = mode(item["target"]), let presses = item["presses"] as? Int else {
                    suite.expect(false, "step case readable: \(item)")
                    continue
                }
                let next: String
                switch PhoneModeSwitch.next(current: current, target: target, presses: presses) {
                case .done: next = "done"
                case .press: next = "press"
                case .giveUp: next = "giveUp"
                }
                suite.expect(next == item["next"] as? String, "\(item): \(next)")
            }
            // Round the whole cycle from every mode to every target: it never
            // takes more presses than the limit, and never stops on bypass or auto.
            let cycle: [ClaudeFooterMode] = [.normal, .acceptEdits, .plan, .bypass, .auto]
            for start in cycle.indices {
                for target in PhoneMode.allCases {
                    var at = start, presses = 0
                    while PhoneModeSwitch.next(current: cycle[at], target: target, presses: presses) == .press {
                        at = (at + 1) % cycle.count
                        presses += 1
                    }
                    suite.expect(cycle[at].rawValue == target.rawValue && presses <= PhoneModeSwitch.cycleLimit,
                                 "from \(cycle[start]) to \(target) in \(presses)")
                }
            }
        }

        suite.run("phone control: Codex modes and what's offered") {
            for item in cases["codex"] as? [[String: Any]] ?? [] {
                guard let target = mode(item["mode"]) else {
                    suite.expect(false, "codex case readable: \(item)")
                    continue
                }
                let params = PhoneModeSwitch.codexSettings(thread: "t1", mode: target)
                suite.expect(canonical(params) == canonical(item["params"]), "\(target): \(canonical(params))")
            }
            for mode in PhoneMode.allCases {
                let params = PhoneModeSwitch.codexSettings(thread: "t1", mode: mode)
                suite.expect(!canonical(params).contains("dangerFullAccess") && !canonical(params).contains("bypass"),
                             "\(mode) never asks for full access")
            }
            for item in cases["offered"] as? [[String: Any]] ?? [] {
                let modes = PhoneModeSwitch.offered(claudeCycles: item["cycles"] as? Bool, codex: item["codex"] as? Bool ?? false)
                suite.expect(modes.map(\.rawValue) == item["modes"] as? [String], "\(item): \(modes)")
            }
            suite.expect(PhoneModeSwitch.cycles(.tmux(ClaudeTmuxPane(tmux: "/tmp/tmux-501/default,100,0", pane: "%1")!)),
                         "tmux takes Shift+Tab and shows its screen")
            suite.expect(!PhoneModeSwitch.cycles(.terminal(tty: "/dev/ttys001")), "Terminal sends a Return with every key")
            suite.expect(!PhoneModeSwitch.cycles(.ghostty(tty: "/dev/ttys001")), "Ghostty's screen isn't read")
            suite.expect(!PhoneModeSwitch.cycles(.kitty(window: 1, socket: nil)), "kitty without its socket isn't reached")
            suite.expect(PhoneModeSwitch.cycles(.kitty(window: 1, socket: "unix:/tmp/k")), "kitty with its socket is")
            suite.expect(ClaudeKey.shiftTab.bytes == "\u{1B}[Z" && ClaudeKey.shiftTab.multiplexerName == "BTab",
                         "Shift+Tab is what a terminal sends for it")
        }

        suite.run("phone control: /plan's answer in the transcript") {
            for item in cases["plan"] as? [[String: Any]] ?? [] {
                let got = PhoneModeSwitch.planOutcome(item["tail"] as? String ?? "")
                suite.expect(got == item["on"] as? Bool, "\(item["tail"] ?? ""): \(String(describing: got))")
            }
        }

        suite.run("phone control: /usage") {
            let usage = cases["usage"] as? [String: Any] ?? [:]
            let zone = TimeZone(identifier: usage["timeZone"] as? String ?? "UTC")!
            let now = Date(timeIntervalSince1970: usage["now"] as? Double ?? 0)
            func date(_ value: Any?) -> Date? { (value as? Double).map { Date(timeIntervalSince1970: $0) } }
            for item in usage["cases"] as? [[String: Any]] ?? [] {
                let entries = (item["entries"] as? [[String: Any]] ?? []).map { entry in
                    PhoneUsageEntry(
                        agent: entry["agent"] as? String ?? "",
                        account: entry["account"] as? String,
                        plan: entry["plan"] as? String,
                        observedAt: date(entry["observedAt"]) ?? now,
                        windows: (entry["windows"] as? [[String: Any]] ?? []).map { window in
                            PhoneUsageWindow(kind: PhoneUsageWindow.Kind(rawValue: window["kind"] as? String ?? "") ?? .other,
                                             minutes: window["minutes"] as? Int, scope: window["scope"] as? String,
                                             usedPercent: window["usedPercent"] as? Double ?? 0,
                                             resetsAt: date(window["resetsAt"]))
                        })
                }
                let got = PhoneUsage.message(entries, now: now, used: item["used"] as? Bool ?? false, timeZone: zone)
                suite.expect(got == item["message"] as? String, "\(item["name"] ?? "?"):\n\(got)")
            }
        }

        suite.run("phone control: /resume's rows") {
            for item in cases["resume"] as? [[String: Any]] ?? [] {
                let index = item["index"] as? Int ?? 0
                let name = item["name"] as? String ?? ""
                suite.expect(PhoneResume.button(index, name: name) == item["button"] as? String,
                             "button: \(PhoneResume.button(index, name: name))")
                let line = PhoneResume.line(index, agent: item["agent"] as? String ?? "", name: name,
                                            project: item["project"] as? String ?? "")
                suite.expect(line == item["line"] as? String, "line: \(line)")
            }
            suite.expect(PhoneResume.needsPrompt(codex: true, background: true), "Codex in the background goes on with a prompt")
            suite.expect(!PhoneResume.needsPrompt(codex: false, background: true), "Claude Code picks up where it stopped")
            suite.expect(!PhoneResume.needsPrompt(codex: true, background: false), "a terminal waits for the person")
        }

        suite.run("phone control: a session waiting on the person says so") {
            var session = ClaudeSessionStopTests.session(.waitingPermission)
            suite.expect(ClaudeSessionStop.compactRefusal(session, asking: false) == .unreachable,
                         "the island greys Compact while a request waits")
            suite.expect(ClaudeSessionStop.phoneRefusal(session, asking: false) == .waiting, "the phone says it waits")
            session.phase = .idle
            suite.expect(ClaudeSessionStop.phoneRefusal(session, asking: true) == .waiting, "a request Openbar holds")
            suite.expect(ClaudeSessionStop.phoneRefusal(session, asking: false) == nil, "an idle session takes it")
            session.phase = .generating
            suite.expect(ClaudeSessionStop.phoneRefusal(session, asking: false) == .working, "at work")
            session.phase = .idle
            session.host = .unknown
            suite.expect(ClaudeSessionStop.phoneRefusal(session, asking: false) == .unreachable, "nowhere to type it")
            session.provider = .codex
            session.phase = .waitingPermission
            suite.expect(ClaudeSessionStop.phoneRefusal(session, asking: false) == .unreachable, "not Claude Code")
        }

        suite.run("phone control: commands and help") {
            let names = PhoneMessages.commands.compactMap { $0["command"] }
            for command in ["mode", "compact", "usage", "resume"] {
                suite.expect(names.contains(command), "Telegram lists /\(command)")
                suite.expect(PhoneMessages.help.contains("/\(command) "), "/help names /\(command)")
            }
            suite.expect(PhoneMessages.commands.allSatisfy { ($0["description"] ?? "").count <= 100 },
                         "every command's description fits Discord's 100")
            suite.expect(PhoneMessages.modeRefused(.working, name: "a<b").contains("a&lt;b"), "names are escaped")
            suite.expect(PhoneMessages.modeSet("web", to: .acceptEdits, nextTurn: true).contains("next turn"),
                         "Codex takes it from its next turn")
            suite.expect(PhoneMessages.compactRefused(.working, name: "web").contains("once its turn ends"),
                         "a working session is told to wait")
        }
    }
}
