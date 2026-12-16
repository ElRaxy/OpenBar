// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Continue after the limit resets (#511): the same cases as the tests in
/// windows/src-tauri/src/sessions/limit_resume.rs.
enum SessionLimitResumeTests {
    typealias R = SessionLimitResume
    static let stop = Date(timeIntervalSince1970: 1_000)
    static let reset = Date(timeIntervalSince1970: 4_600)
    static let delay = SessionLimitResume.delay

    static func limited(_ id: String) -> ClaudeSession {
        var session = ClaudeSession(id: id, pid: 4242, cwd: "/x/app", project: "app", name: "app",
                                    host: .tmux(ClaudeTmuxPane(tmux: "/tmp/t,42,0", pane: "%1")!), phase: .limited,
                                    phaseSince: stop, turnStarted: stop.addingTimeInterval(-30),
                                    timeline: [], subagents: [], tokens: AgentTokens(), cost: 0, hooked: true)
        session.limitStop = ClaudeLimitStop(at: stop, resetsAt: reset)
        return session
    }

    /// The limit lifted: the engine shows the session at rest.
    static func lifted(_ session: ClaudeSession) -> ClaudeSession {
        var session = session
        session.phase = .idle
        session.limitStop = nil
        return session
    }

    static let replies: (ClaudeSession) -> Bool = { _ in true }

    static func run(_ suite: TestSuite) {
        suite.run("continue after the limit: off shows nothing, ask waits for the switch") {
            var r = R()
            var list = [limited("a")]
            suite.expect(r.step(&list, mode: .off, now: stop + 1, takesReplies: replies).isEmpty, "off sends nothing")
            suite.expect(list[0].autoContinue == nil, "off shows nothing")
            _ = r.step(&list, mode: .ask, now: stop + 1, takesReplies: replies)
            let shown = list[0].autoContinue
            suite.expect(shown?.state == .scheduled && shown?.on == false, "ask: planned, switch off")
            suite.expect(shown?.dueAt == reset + delay, "due a minute after the reset")
            suite.expect(r.setOn("a", true), "the switch turns it on")
            list = [lifted(limited("a"))]
            let due = r.step(&list, mode: .ask, now: reset + delay + 2, takesReplies: replies)
            suite.expect(due == [R.Due(session: "a", late: false)], "sent once switched on")

            var off = R()
            var other = [limited("b")]
            _ = off.step(&other, mode: .ask, now: stop + 1, takesReplies: replies)
            other = [lifted(limited("b"))]
            suite.expect(off.step(&other, mode: .ask, now: reset + delay + 1, takesReplies: replies).isEmpty,
                         "the switch stayed off")
            suite.expect(other[0].autoContinue == nil, "and the offer is gone")
            suite.expect(!off.setOn("b", true), "nothing left to switch on")
        }

        suite.run("continue after the limit: always sends a minute after the reset, once") {
            var r = R()
            var list = [limited("a")]
            _ = r.step(&list, mode: .always, now: stop + 1, takesReplies: replies)
            suite.expect(list[0].autoContinue?.on == true, "always: switch on")
            list = [lifted(limited("a"))]
            suite.expect(r.step(&list, mode: .always, now: reset + 10, takesReplies: replies).isEmpty, "not before the minute")
            suite.expect(r.step(&list, mode: .always, now: reset + delay, takesReplies: replies).count == 1, "sent at it")
            suite.expect(list[0].autoContinue?.state == .sending, "shown as sending")
            r.finished("a", refusal: nil)
            suite.expect(r.step(&list, mode: .always, now: reset + delay + 5, takesReplies: replies).isEmpty, "only once")
            suite.expect(list[0].autoContinue?.state == .continued && list[0].autoContinue?.late == false, "continued, on time")
            suite.expect(list[0].autoContinue?.continuedKey != nil, "the away notice has its key")
        }

        suite.run("continue after the limit: typing into it before the reset cancels quietly") {
            var r = R()
            var list = [limited("a")]
            _ = r.step(&list, mode: .always, now: stop + 1, takesReplies: replies)
            var working = lifted(limited("a"))
            working.phase = .generating
            working.turnStarted = stop + 100
            list = [working]
            suite.expect(r.step(&list, mode: .always, now: stop + 101, takesReplies: replies).isEmpty, "nothing sent")
            suite.expect(list[0].autoContinue == nil, "the plan is gone")
            var rested = lifted(limited("a"))
            rested.turnStarted = stop + 100
            list = [rested]
            suite.expect(r.step(&list, mode: .always, now: reset + delay + 1, takesReplies: replies).isEmpty,
                         "and nothing at the reset either")
        }

        suite.run("continue after the limit: a second limit right after gives up") {
            var r = R()
            var list = [limited("a")]
            _ = r.step(&list, mode: .always, now: stop + 1, takesReplies: replies)
            list = [lifted(limited("a"))]
            let sent = reset + delay
            suite.expect(r.step(&list, mode: .always, now: sent, takesReplies: replies).count == 1, "sent")
            r.finished("a", refusal: nil)
            var again = limited("a")
            again.turnStarted = sent + 1
            again.limitStop = ClaudeLimitStop(at: sent + 3, resetsAt: sent + 3_600)
            list = [again]
            suite.expect(r.step(&list, mode: .always, now: sent + 4, takesReplies: replies).isEmpty, "not again")
            suite.expect(list[0].autoContinue?.state == .gaveUp, "the page says it gave up")
            list = [lifted(again)]
            suite.expect(r.step(&list, mode: .always, now: sent + 3_700, takesReplies: replies).isEmpty,
                         "never tries for that reset, even past it")
        }

        suite.run("continue after the limit: asleep through the reset, it continues late on wake") {
            var r = R()
            var list = [limited("a")]
            _ = r.step(&list, mode: .always, now: stop + 1, takesReplies: replies)
            list = [lifted(limited("a"))]
            let due = r.step(&list, mode: .always, now: reset + 3 * 3600, takesReplies: replies)
            suite.expect(due == [R.Due(session: "a", late: true)], "sent on wake, late")
            suite.expect(list[0].autoContinue?.late == true, "the page says late")
        }

        suite.run("continue after the limit: sessions of one account go a few seconds apart") {
            var r = R()
            var list = [limited("a"), limited("b"), limited("c")]
            list[2].account = "other"
            _ = r.step(&list, mode: .always, now: stop + 1, takesReplies: replies)
            list = list.map(lifted)
            let first = r.step(&list, mode: .always, now: reset + delay, takesReplies: replies)
            suite.expect(first.map(\.session) == ["a", "c"], "one per account first, got \(first.map(\.session))")
            suite.expect(r.step(&list, mode: .always, now: reset + delay + 1, takesReplies: replies).isEmpty, "then a pause")
            let next = r.step(&list, mode: .always, now: reset + delay + R.stagger, takesReplies: replies)
            suite.expect(next == [R.Due(session: "b", late: false)], "then the next one")
        }

        suite.run("continue after the limit: a command left running is no new turn, a clock set back no wait") {
            var r = R()
            var list = [limited("a")]
            _ = r.step(&list, mode: .always, now: stop + 1, takesReplies: replies)
            // A dev server the stopped turn left running: the session shows `.background` once the limit lifts.
            var serving = lifted(limited("a"))
            serving.phase = .background
            list = [serving]
            suite.expect(r.step(&list, mode: .always, now: reset + 1, takesReplies: replies).isEmpty, "not yet")
            suite.expect(list[0].autoContinue?.state == .scheduled, "still planned")
            suite.expect(r.step(&list, mode: .always, now: reset + delay, takesReplies: replies).count == 1, "and sent")

            var back = R()
            var two = [limited("b"), limited("c")]
            _ = back.step(&two, mode: .always, now: stop + 1, takesReplies: replies)
            two = two.map(lifted)
            suite.expect(back.step(&two, mode: .always, now: reset + 1_000, takesReplies: replies).count == 1, "one first")
            let after = back.step(&two, mode: .always, now: reset + delay + 10, takesReplies: replies)
            suite.expect(after.map(\.session) == ["c"], "the clock went back: the other goes, got \(after.map(\.session))")
        }

        suite.run("continue after the limit: no reset or no replies hides it") {
            var r = R()
            var unknown = limited("a")
            unknown.limitStop = ClaudeLimitStop(at: stop, resetsAt: nil)
            let deaf = limited("b")
            var list = [unknown, deaf]
            _ = r.step(&list, mode: .always, now: stop + 1, takesReplies: { $0.id != "b" })
            suite.expect(list.allSatisfy { $0.autoContinue == nil }, "hidden for both")
            // Codex names no reset yet; the real reach check hides an IDE-only session.
            var codex = limited("c")
            codex.provider = .codex
            codex.limitStop = ClaudeLimitStop(at: stop)
            var app = limited("d")
            app.provider = .cursor
            app.host = .unknown
            var real = [codex, app, limited("e")]
            _ = r.step(&real, mode: .always, now: stop + 1)
            suite.expect(real[0].autoContinue == nil && real[1].autoContinue == nil, "Codex and a session out of reach: hidden")
            suite.expect(real[2].autoContinue != nil, "a tmux session takes it")
        }

        suite.run("continue after the limit: a failed reply says why") {
            var r = R()
            var list = [limited("a")]
            _ = r.step(&list, mode: .always, now: stop + 1, takesReplies: replies)
            list = [lifted(limited("a"))]
            _ = r.step(&list, mode: .always, now: reset + delay, takesReplies: replies)
            r.finished("a", refusal: R.reason(.unreachable))
            _ = r.step(&list, mode: .always, now: reset + delay + 1, takesReplies: replies)
            suite.expect(list[0].autoContinue?.state == .failed, "failed")
            suite.expect(list[0].autoContinue?.reason == "unreachable", "with the reason")
            suite.expect(list[0].autoContinue?.continuedKey == nil, "no away notice for a failure")
        }

        suite.run("continue after the limit: settings and wording") {
            let defaults = UserDefaults(suiteName: "com.openbar.tests.limit-resume")!
            defaults.removePersistentDomain(forName: "com.openbar.tests.limit-resume")
            suite.expect(R.settings(defaults).mode == .off && R.settings(defaults).text == "continue", "off and continue by default")
            defaults.set("always", forKey: DefaultsKey.notchSessionsContinueAfterLimit)
            defaults.set("  go on  ", forKey: DefaultsKey.notchSessionsContinueAfterLimitText)
            suite.expect(R.settings(defaults).mode == .always && R.settings(defaults).text == "go on", "stored, trimmed")
            defaults.set("sometimes", forKey: DefaultsKey.notchSessionsContinueAfterLimit)
            defaults.set("   ", forKey: DefaultsKey.notchSessionsContinueAfterLimitText)
            suite.expect(R.settings(defaults).mode == .off && R.settings(defaults).text == "continue", "unknown and blank fall back")
            suite.expect(R.replyText(String(repeating: "x", count: 5000)).count == R.textLimit, "cut at 4000")
            defaults.removePersistentDomain(forName: "com.openbar.tests.limit-resume")
            suite.expect(R.countdown(245) == "4:05", "m:ss")
            suite.expect(R.countdown(3729) == "1:02:09", "h:mm:ss past an hour")
            suite.expect(R.countdown(-5) == "0:00", "never below zero")
            suite.expect(R.countdown(0.2) == "0:01", "a part of a second rounds up")
            // The card's note says minutes, never a clock that reads as a time (VanguardIA fork).
            let es = Locale(identifier: "es_ES")
            print("hecho minutos-restantes 960=\(R.minutesLeft(960, locale: es)) 3900=\(R.minutesLeft(3900, locale: es)) 959.2=\(R.minutesLeft(959.2, locale: es)) 10=\(R.minutesLeft(10, locale: es)) -5=\(R.minutesLeft(-5, locale: es))")
            suite.expect(R.minutesLeft(960, locale: es) == "16 min", "16 minutes left read «16 min»")
            suite.expect(R.minutesLeft(959.2, locale: es) == "16 min", "part of a minute rounds up")
            suite.expect(R.minutesLeft(10, locale: es) == "1 min" && R.minutesLeft(-5, locale: es) == "1 min",
                         "under a minute, or past due, still says 1 min")
            suite.expect(R.minutesLeft(3900, locale: es).contains("1 h") && R.minutesLeft(3900, locale: es).contains("5 min"),
                         "past an hour, hours and minutes")
            suite.expect(!R.minutesLeft(960, locale: es).contains(":"), "never a clock")
            suite.expect(AwayEvent.parse("limit,continued") == [.limit, .continued], "the away event reads back")
            suite.expect(AwayEvent.all.contains(.continued), "Telegram hears of it at first")
        }
    }
}
