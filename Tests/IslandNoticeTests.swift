// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import Darwin
import Foundation

/// `openbar notify`, `openbar ask`, `openbar mcp` and the protocol under
/// them (#410): docs/island-protocol.md.
enum IslandNoticeTests {
    static func run(_ suite: TestSuite) {
        suite.run("island protocol: requests") { requests(suite) }
        suite.run("island protocol: plain text and limits") { plainText(suite) }
        suite.run("island protocol: answers and rate") { answers(suite) }
        suite.run("island notices: board") { board(suite) }
        suite.run("island notices: quiet, hidden and previews") { admission(suite) }
        suite.run("openbar command: arguments") { arguments(suite) }
        suite.run("openbar command: exit codes") { exitCodes(suite) }
        suite.run("openbar mcp") { mcp(suite) }
        suite.run("openbar command: over the socket") { socket(suite) }
        suite.run("openbar command line tool install") { install(suite) }
    }

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func decode(_ json: String) -> IslandProtocol.Decoded { IslandProtocol.decode(Data(json.utf8)) }

    static func request(_ json: String) -> IslandProtocol.Request? {
        if case .request(let request) = decode(json) { return request }
        return nil
    }

    // Typed reads of decoded JSON: one cast per expression keeps the type
    // checker quick on older compilers (CI's Swift 6.1).
    static func dict(_ value: Any?) -> [String: Any] { value as? [String: Any] ?? [:] }
    static func str(_ value: Any?) -> String? { value as? String }
    static func flag(_ value: Any?) -> Bool? { value as? Bool }
    static func int(_ value: Any?) -> Int? { value as? Int }

    static func object(_ data: Data) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    // MARK: Protocol

    static func requests(_ suite: TestSuite) {
        let notify = request(#"{"openbar":"external","v":1,"hook":"notify","pid":42,"event":{"source":"CI","text":"Deploy done","title":"Shop","project":"/Users/me/code/shop/","level":"success"}}"#)
        suite.expect(notify == IslandProtocol.Request(hook: .notify, pid: 42, source: "CI", title: "Shop", text: "Deploy done",
                                                      project: "/Users/me/code/shop", level: .success),
                     "a notice reads whole, its folder without the trailing slash: \(String(describing: notify))")
        let ask = request(#"{"openbar": "external", "v": 1, "hook": "ask", "event": {"source": "deploy.sh", "text": "Ship it?"}}"#)
        let askOptions: [String]? = ask?.options
        let askTimeout: Int? = ask?.timeout
        let askYesNo: Bool = ask?.isYesNo ?? false
        let askPid: Int32? = ask?.pid
        suite.expect(askOptions == ["yes", "no"], "a question is yes or no unless it says otherwise, spaces in the JSON or not")
        suite.expect(askTimeout == 300 && askYesNo && askPid == 0, "for five minutes, with no pid")
        let choices = request(#"{"openbar":"external","v":1.0,"hook":"ask","event":{"source":"s","text":"Where?","options":["staging","production"],"timeout":12.0}}"#)
        let choiceOptions: [String]? = choices?.options
        let choiceTimeout: Int? = choices?.timeout
        suite.expect(choiceOptions == ["staging", "production"], "choices")
        suite.expect(choiceTimeout == 12 && choices?.isYesNo == false, "and a timeout in whole seconds, 12.0 as well as 12")
        suite.expect(request(#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","project":"relative/path"}}"#)?.project == nil,
                     "a folder that isn't absolute is left out")
        suite.expect(request(#"{"openbar":"external","v":1,"hook":"notify","event":{"source":"s","text":"t","project":"/a/b/../c/."}}"#)?.project == "/a/c",
                     "a folder is standardized")
        suite.expect(request(#"{"openbar":"external","v":1,"hook":"notify","event":{"source":"s","text":"t","title":null,"level":null}}"#)?.level == .info,
                     "nulls are as if left out")

        func refused(_ json: String) -> (IslandProtocol.Reason, String?)? {
            if case .refused(let reason, let detail) = decode(json) { return (reason, detail) }
            return nil
        }
        suite.expect(refused(#"{"openbar":"external","v":2,"hook":"notify","event":{"source":"s","text":"t"}}"#)?.0 == .unsupported,
                     "another version is unsupported")
        suite.expect(refused(#"{"openbar":"external","v":true,"hook":"notify","event":{"source":"s","text":"t"}}"#)?.0 == .unsupported,
                     "true is not version 1")
        suite.expect(refused(#"{"openbar":"external","hook":"notify","event":{"source":"s","text":"t"}}"#)?.0 == .unsupported,
                     "a missing version is unsupported")
        suite.expect(refused(#"{"openbar":"external","v":1,"hook":"shout","event":{"source":"s","text":"t"}}"#)?.0 == .unsupported,
                     "an unknown hook is unsupported")
        for (json, field) in [
            (#"{"openbar":"external","v":1,"hook":"notify"}"#, "event"),
            (#"{"openbar":"external","v":1,"hook":"notify","event":{"text":"t"}}"#, "source"),
            (#"{"openbar":"external","v":1,"hook":"notify","event":{"source":"  ","text":"t"}}"#, "source"),
            (#"{"openbar":"external","v":1,"hook":"notify","event":{"source":"s"}}"#, "text"),
            (#"{"openbar":"external","v":1,"hook":"notify","event":{"source":"s","text":"\u0007 \n"}}"#, "text"),
            (#"{"openbar":"external","v":1,"hook":"notify","event":{"source":"s","text":"t","level":"loud"}}"#, "level"),
            (#"{"openbar":"external","v":1,"hook":"notify","event":{"source":"s","text":"t","title":5}}"#, "title"),
            (#"{"openbar":"external","v":1,"hook":"notify","event":{"source":"s","text":"t","project":["/a"]}}"#, "project"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","options":[]}}"#, "options"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","options":["a","b","c","d","e","f","g"]}}"#, "options"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","options":["Yes","yes"]}}"#, "options"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","options":["a",""]}}"#, "options"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","options":["a",1]}}"#, "options"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","options":"a,b"}}"#, "options"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","timeout":0}}"#, "timeout"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","timeout":86401}}"#, "timeout"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","timeout":"300"}}"#, "timeout"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","timeout":true}}"#, "timeout"),
            (#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","timeout":2.7}}"#, "timeout"),
        ] {
            let got = refused(json)
            suite.expect(got?.0 == .invalid && got?.1 == field, "\(json) is invalid for its \(field): \(String(describing: got))")
        }
        suite.expect(request(#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"t","timeout":86400,"options":["a","b","c","d","e","f"]}}"#) != nil,
                     "a day and six choices are the most allowed")

        suite.expect(IslandProtocol.isExternal(Data(#"{"openbar": "external", "v": 1}"#.utf8)), "an external request is told apart")
        suite.expect(!IslandProtocol.isExternal(Data(#"{"openbar":"gemini","hook":"BeforeTool","event":{"tool":"external"}}"#.utf8)),
                     "an agent's envelope mentioning the word is not one")
        suite.expect(!IslandProtocol.isExternal(Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8)), "nor is Claude Code's input")
        suite.expect(!IslandProtocol.isExternal(Data("not json \"external\"".utf8)), "nor is anything that isn't JSON")

        let original = IslandProtocol.Request(hook: .ask, pid: 7, source: "s", title: "T", text: "Q?", project: "/p",
                                              options: ["a", "b"], timeout: 9)
        suite.expect(request(String(decoding: IslandProtocol.encode(original), as: UTF8.self)) == original,
                     "what the command writes, the island reads back the same")
        suite.expect(IslandProtocol.hook(of: Data(#"{"hook":"ask"}"#.utf8)) == .ask
                     && IslandProtocol.hook(of: Data("{}".utf8)) == nil, "a refusal answers in its hook's shape")
    }

    static func plainText(_ suite: TestSuite) {
        suite.expect(IslandProtocol.clean("  a\u{0}b\u{7}c\td\r\ne\u{202E}f\u{2066}g\u{2028}h  ", keepsLines: true) == "abc d\nefg\nh",
                     "control and direction characters go, lines stay in text")
        suite.expect(IslandProtocol.clean("a\nb\u{2029}c", keepsLines: false) == "a b c", "a title has no lines")
        suite.expect(IslandProtocol.clean("<b>bold</b> **x** $(rm -rf ~)", keepsLines: true) == "<b>bold</b> **x** $(rm -rf ~)",
                     "markup and commands stay as the plain text they are")
        let long = String(repeating: "x", count: 1200)
        let cut = IslandProtocol.cut(long, to: 1000)
        suite.expect(cut.unicodeScalars.count == 1000 && cut.hasSuffix("…"), "text is cut to 1000 with an ellipsis")
        suite.expect(IslandProtocol.cut("short", to: 40) == "short", "short text stays")
        suite.expect(IslandProtocol.cut("abc def", to: 5) == "abc…", "the cut drops the space before the ellipsis")
        let notice = request(#"{"openbar":"external","v":1,"hook":"notify","event":{"source":"\#(String(repeating: "s", count: 60))","title":"\#(String(repeating: "t", count: 100))","text":"x"}}"#)
        suite.expect(notice?.source.unicodeScalars.count == 40 && notice?.title?.unicodeScalars.count == 80,
                     "source and title are cut to 40 and 80")
        let option = request(#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"s","text":"x","options":["\#(String(repeating: "o", count: 50))"]}}"#)
        suite.expect(option?.options.first?.unicodeScalars.count == 40, "a choice is cut to 40")
    }

    static func answers(_ suite: TestSuite) {
        suite.expect(String(decoding: IslandProtocol.notifyReply(), as: UTF8.self) == #"{"ok":true}"#, "a notice taken")
        suite.expect(String(decoding: IslandProtocol.notifyReply(.rateLimited), as: UTF8.self) == #"{"ok":false,"reason":"rate-limited"}"#,
                     "a notice refused")
        suite.expect(String(decoding: IslandProtocol.answerReply("yes"), as: UTF8.self) == #"{"answer":"yes"}"#, "an answer")
        suite.expect(String(decoding: IslandProtocol.answerReply(nil, reason: .timeout), as: UTF8.self) == #"{"answer":null,"reason":"timeout"}"#,
                     "no answer, with the reason")
        suite.expect(String(decoding: IslandProtocol.refusal(.ask, .invalid, detail: "text"), as: UTF8.self)
                     == #"{"answer":null,"detail":"text","reason":"invalid"}"#, "an invalid question says which field")
        suite.expect(object(IslandProtocol.refusal(nil, .unsupported))["answer"] is NSNull, "an unknown hook gets the ask shape")

        var limiter = IslandProtocol.RateLimiter()
        let allowed = (0..<10).filter { limiter.allows($0.isMultiple(of: 2) ? "CI" : "ci", at: now.addingTimeInterval(Double($0))) }
        suite.expect(allowed.count == 10, "ten in a minute go through")
        suite.expect(!limiter.allows("Ci", at: now.addingTimeInterval(30)), "the eleventh is refused, whatever its case")
        suite.expect(limiter.allows("other", at: now.addingTimeInterval(30)), "another source has its own count")
        suite.expect(limiter.allows("ci", at: now.addingTimeInterval(60.5)), "a minute after the first, one more may come")
        suite.expect(!limiter.allows("ci", at: now.addingTimeInterval(60.6)), "but not two")
        var many = IslandProtocol.RateLimiter()
        let admitted = (0..<40).filter { many.allows("file-\($0)", at: now) }.count
        suite.expect(admitted == 30, "a loop naming each notice differently is held back after thirty: \(admitted)")
        var clock = IslandProtocol.RateLimiter()
        for index in 0..<10 { _ = clock.allows("ci", at: now.addingTimeInterval(Double(index))) }
        suite.expect(clock.allows("ci", at: now.addingTimeInterval(-3600)), "a clock set back an hour isn't held to the future")
    }

    // MARK: Board

    static func notice(_ id: String, level: IslandProtocol.Level = .info, source: String = "CI", text: String? = "t",
                       project: String? = nil, at date: Date = now) -> IslandNotice {
        IslandNotice(id: id, kind: .notice(level), source: source, title: nil, text: text, project: project, date: date)
    }

    static func question(_ id: String, at date: Date = now, timeout: TimeInterval = 300, options: [String] = ["yes", "no"],
                         project: String? = nil) -> IslandNotice {
        IslandNotice(id: id, kind: .question(options: options, deadline: date.addingTimeInterval(timeout)), source: "s",
                     title: nil, text: "q", project: project, date: date)
    }

    static func board(_ suite: TestSuite) {
        var board = IslandNoticeBoard()
        suite.expect(board.add(notice("a")) == .added && board.add(notice("b", text: "other")) == .added, "notices go on")
        suite.expect(board.add(notice("c")) == .replaced("a") && board.items.map(\.id) == ["b", "c"],
                     "the same notice again takes the old one's place")
        for index in 0..<25 { _ = board.add(notice("n\(index)", text: "\(index)", at: now.addingTimeInterval(Double(index)))) }
        suite.expect(board.notices.count == 20 && !board.items.contains { $0.id == "b" } && board.items.contains { $0.id == "n24" },
                     "only the 20 newest notices stay")
        for index in 0..<8 { suite.expect(board.add(question("q\(index)", at: now.addingTimeInterval(Double(index)))) == .added, "question \(index)") }
        suite.expect(board.add(question("q8")) == .busy && board.questions.count == 8, "a ninth question waits is refused")
        suite.expect(board.add(notice("late", text: "late", at: now.addingTimeInterval(100))) == .added && board.questions.count == 8, "notices still come with eight questions")
        let ordered = board.ordered
        suite.expect(ordered.first?.id == "q0" && ordered[7].id == "q7" && ordered[8].id == "late",
                     "questions first, oldest on top; then notices, newest on top")

        var timed = IslandNoticeBoard()
        _ = timed.add(notice("old", at: now))
        _ = timed.add(notice("new", text: "x", at: now.addingTimeInterval(500)))
        _ = timed.add(question("short", at: now, timeout: 30))
        _ = timed.add(question("long", at: now, timeout: 3000))
        let early = timed.expire(now: now.addingTimeInterval(29))
        suite.expect(early.notices.isEmpty && early.questions.isEmpty, "nothing goes before its time")
        let later = timed.expire(now: now.addingTimeInterval(600))
        suite.expect(later.notices.map(\.id) == ["old"] && later.questions.map(\.id) == ["short"]
                     && timed.items.map(\.id) == ["new", "long"], "a notice goes after ten minutes, a question at its deadline")
        timed.forgetText()
        suite.expect(timed.items.allSatisfy { $0.text == nil && $0.title == nil }, "previews off forgets the words")
        suite.expect(timed.remove("long")?.id == "long" && timed.remove("long") == nil, "a row goes once")

        var swept = IslandNoticeBoard()
        _ = swept.add(question("late", at: now, timeout: 10))
        _ = swept.add(question("asker-gone", at: now, timeout: 999))
        _ = swept.add(question("hide-me", at: now, timeout: 999, project: "/w/secret"))
        _ = swept.add(notice("hide-notice", text: "h", project: "/w/secret"))
        _ = swept.add(notice("mute-me", text: "m", project: "/w/quiet"))
        _ = swept.add(question("stays", at: now, timeout: 999))
        let result = swept.sweep(now: now.addingTimeInterval(11), gone: { $0 == "asker-gone" },
                                 folderMode: { $0 == "/w/secret" ? .hide : $0 == "/w/quiet" ? .mute : nil }, previews: false)
        suite.expect(result.timedOut.map(\.id) == ["late"] && result.gone.map(\.id) == ["asker-gone"]
                     && result.hidden.map(\.id) == ["hide-me"], "a second's upkeep sorts out what leaves and why: \(result)")
        suite.expect(swept.items.map(\.id) == ["mute-me", "stays"] && swept.items.first?.muted == true
                     && swept.items.allSatisfy { $0.text == nil }, "a folder muted since marks its row, previews off forget the words")
        _ = swept.sweep(now: now.addingTimeInterval(12), gone: { _ in false }, folderMode: { _ in nil }, previews: true)
        suite.expect(swept.items.first?.muted == false, "and unmuted, the mark goes")

        let shop = notice("s", project: "/Users/me/code/shop")
        let worktree = notice("w", text: "w", project: "/Users/me/code/shop/.claude/worktrees/fix")
        let loose = notice("l", text: "l")
        let elsewhere = notice("e", text: "e", project: "/Users/me/code/other")
        suite.expect(shop.projectName == "shop" && worktree.groupKey == "project::shop", "a worktree files under its repository")
        let placed = IslandNoticeBoard.placement([shop, worktree, loose, elsewhere], groups: ["project::shop"])
        suite.expect(placed.top.map(\.id) == ["l", "e"] && placed.grouped["project::shop"]?.map(\.id) == ["s", "w"],
                     "rows join a project's group when it shows; the rest go on top")
        suite.expect(IslandNoticeBoard.placement([shop, loose], groups: nil).top.count == 2, "ungrouped, all go on top")

        let text = FeatureStrings.notchClaudeSessions(.enUS)
        suite.expect(IslandNoticeFormat.age(since: now, now: now.addingTimeInterval(59), text: text) == "now"
                     && IslandNoticeFormat.age(since: now, now: now.addingTimeInterval(150), text: text) == "2m"
                     && IslandNoticeFormat.age(since: now, now: now.addingTimeInterval(7300), text: text) == "2h", "ages")
        suite.expect(IslandNoticeFormat.remaining(until: now.addingTimeInterval(299.2), now: now) == "5:00"
                     && IslandNoticeFormat.remaining(until: now.addingTimeInterval(3723), now: now) == "1:02:03"
                     && IslandNoticeFormat.remaining(until: now, now: now.addingTimeInterval(4)) == "0:00", "countdowns")
        suite.expect(question("yn", options: ["Yes", "No"]).isYesNo && !question("yn2", options: ["no", "yes"]).isYesNo
                     && !question("o", options: ["a", "b"]).isYesNo, "Yes and No in any case get the Yes and No buttons")
        var titled = notice("t", source: "deploy.sh")
        titled.title = "Release"
        suite.expect(titled.heading(text) == "Release" && titled.byline == "deploy.sh", "a title leads, its source beside it")
        titled.title = "DEPLOY.SH"
        suite.expect(titled.byline == nil, "a title that is the source isn't said twice")
        suite.expect(notice("p", source: "CI", text: nil).heading(text) == "Notice from CI"
                     && IslandNotice(id: "q", kind: .question(options: ["yes", "no"], deadline: now), source: "CI", title: "x",
                                     text: nil, project: nil, date: now).heading(text) == "Question from CI",
                     "without previews, only who sent it")
    }

    static func admission(_ suite: TestSuite) {
        var limiter = IslandProtocol.RateLimiter()
        var board = IslandNoticeBoard()
        func admit(_ request: IslandProtocol.Request, mode: SessionQuiet.Mode? = nil, previews: Bool = true,
                   id: String = UUID().uuidString) -> IslandNoticeBoard.Admission {
            IslandNoticeBoard.admit(request, now: now, id: id, limiter: &limiter, board: &board,
                                    folderMode: { _ in mode }, previews: previews)
        }
        let ask = IslandProtocol.Request(hook: .ask, source: "deploy", title: "Release", text: "Ship it?", project: "/w/shop", timeout: 60)
        let notify = IslandProtocol.Request(hook: .notify, source: "CI", title: "Build", text: "Done", project: "/w/shop", level: .error)

        guard case .refused(let hidden) = admit(ask, mode: .hide) else { return suite.expect(false, "a hidden folder's question goes back") }
        let hiddenReply = object(hidden)
        suite.expect(str(hiddenReply["reason"]) == "hidden", "a hidden folder's question is answered hidden at once")
        suite.expect(hiddenReply["answer"] is NSNull && board.items.isEmpty, "never shown")
        guard case .refused(let dropped) = admit(notify, mode: .hide) else { return suite.expect(false, "a hidden folder's notice goes") }
        let droppedOK: Bool? = flag(object(dropped)["ok"])
        suite.expect(droppedOK == true && board.items.isEmpty, "a hidden folder's notice is taken and dropped")

        guard case .shown(let muted) = admit(ask, mode: .mute, id: "m") else { return suite.expect(false, "a muted question shows") }
        let mutedDeadline: Date? = muted.deadline
        let expectedDeadline: Date = now.addingTimeInterval(60)
        suite.expect(muted.muted && mutedDeadline == expectedDeadline, "a muted folder's question shows, marked muted, until its deadline")
        suite.expect(muted.options == ["yes", "no"], "with its yes and no")
        guard case .shown(let plain) = admit(notify, previews: false, id: "p") else { return suite.expect(false, "a notice shows") }
        let plainHeading: String = plain.heading(FeatureStrings.notchClaudeSessions(.enUS))
        suite.expect(plain.text == nil && plain.title == nil, "with previews off, a notice keeps no words")
        suite.expect(plainHeading == "Notice from CI" && !plain.muted, "only who sent it")
        suite.expect(plain.kind == .notice(.error), "and its level")

        board = IslandNoticeBoard()
        for index in 0..<8 { _ = admit(IslandProtocol.Request(hook: .ask, source: "s\(index)", text: "q")) }
        guard case .refused(let busy) = admit(IslandProtocol.Request(hook: .ask, source: "x", text: "q")) else {
            return suite.expect(false, "a ninth question is refused")
        }
        suite.expect(object(busy)["reason"] as? String == "busy", "busy when eight wait")
        var flood: [IslandNoticeBoard.Admission] = []
        for _ in 0..<11 { flood.append(admit(IslandProtocol.Request(hook: .notify, source: "loop", text: "again"))) }
        if case .refused(let limited) = flood.last {
            let limitedReply = object(limited)
            let limitedReason: String? = str(limitedReply["reason"])
            let limitedOK: Bool? = flag(limitedReply["ok"])
            suite.expect(limitedReason == "rate-limited" && limitedOK == false, "a runaway loop is held back after ten")
        } else {
            suite.expect(false, "the eleventh in a minute is refused")
        }
    }

    // MARK: Command

    static func parse(_ arguments: String..., parent: OpenbarCommand.Parent? = .init(name: "/bin/zsh", arguments: ["-zsh"]))
        -> Result<OpenbarCommand.Invocation, OpenbarCommand.UsageError> {
        OpenbarCommand.parse(arguments, cwd: "/work/app", home: "/Users/me", parent: { parent })
    }

    static func arguments(_ suite: TestSuite) {
        guard case .success(let notify) = parse("notify", "Deploy", "done", "--title", "CI", "--project=~/code/shop", "--level", "success", "--json")
        else { return suite.expect(false, "a full notify parses") }
        let parsed: IslandProtocol.Request? = notify.request
        suite.expect(notify.command == .notify && notify.json, "notify with --json")
        suite.expect(parsed?.text == "Deploy done", "words join")
        suite.expect(parsed?.title == "CI" && parsed?.source == "CI", "the title names the source")
        suite.expect(parsed?.project == "/Users/me/code/shop", "~ is home: \(String(describing: parsed))")
        suite.expect(parsed?.level == .success, "the level")
        guard case .success(let ask) = parse("ask", "--options", "Staging, Production ,cancel", "Where to?", "--timeout", "60",
                                             "--default", "CANCEL", "--project", "sub/dir", "--source", "deploy.sh")
        else { return suite.expect(false, "a full ask parses") }
        let asked: IslandProtocol.Request? = ask.request
        let askedOptions: [String]? = asked?.options
        suite.expect(ask.command == .ask && askedOptions == ["Staging", "Production", "cancel"], "options")
        suite.expect(asked?.timeout == 60 && ask.fallback == "cancel", "timeout, a default in the option's own spelling")
        suite.expect(asked?.project == "/work/app/sub/dir" && asked?.source == "deploy.sh", "a relative folder, a source")
        if case .success(let literal) = parse("notify", "--", "--json", "-x") {
            suite.expect(literal.request?.text == "--json -x" && !literal.json, "after --, everything is text")
        } else { suite.expect(false, "-- parses") }
        if case .success(let minus) = parse("notify", "-5", "degrees", "-h") {
            suite.expect(minus.request?.text == "-5 degrees -h", "only -- starts an option")
        } else { suite.expect(false, "text starting with - parses") }
        if case .success(let typed) = parse("ask", "Ship?") {
            suite.expect(typed.request?.source == "Terminal" && typed.request?.isYesNo == true, "typed in a shell, the source is Terminal")
        } else { suite.expect(false, "a bare ask parses") }
        for (arguments, label) in [
            (["shout", "x"], "an unknown command"), (["notify"], "no text"), (["notify", "  "], "blank text"),
            (["notify", "x", "--loud"], "an unknown option"), (["notify", "x", "--options", "a,b"], "options on a notice"),
            (["notify", "x", "--timeout", "5"], "a timeout on a notice"), (["notify", "x", "--level", "loud"], "a bad level"), (["notify", "x", "--level", "SUCCESS"], "a level in capitals"),
            (["notify", "x", "--title"], "a missing value"), (["ask", "x", "--options", "a,,b"], "an empty option"),
            (["ask", "x", "--options", "a,A"], "a repeated option"), (["ask", "x", "--options", "1,2,3,4,5,6,7"], "seven options"),
            (["ask", "x", "--timeout", "0"], "a zero timeout"), (["ask", "x", "--timeout", "86401"], "too long a timeout"),
            (["ask", "x", "--timeout", "5m"], "a timeout with units"), (["ask", "x", "--default", "maybe"], "a default not offered"),
            (["mcp", "extra"], "mcp with arguments"), (["ask", "x", "--project", " "], "a blank folder"),
        ] {
            if case .success = OpenbarCommand.parse(arguments, cwd: "/w", home: "/h", parent: { nil }) {
                suite.expect(false, "\(label) is a usage error")
            } else {
                suite.expect(true, label)
            }
        }
        for (arguments, command) in [(["--help"], OpenbarCommand.Invocation.Command.help), (["help"], .help), (["-V"], .version),
                                     (["mcp"], .mcp), (["ask", "x", "--help"], .help), ([], .help)] {
            if case .success(let invocation) = OpenbarCommand.parse(arguments, cwd: "/w", home: "/h", parent: { nil }) {
                suite.expect(invocation.command == command, "\(arguments) runs \(command)")
            } else { suite.expect(false, "\(arguments) parses") }
        }

        typealias Parent = OpenbarCommand.Parent
        suite.expect(OpenbarCommand.defaultSource(Parent(name: "/bin/bash", arguments: ["/bin/bash", "./deploy.sh", "prod"])) == "deploy.sh",
                     "a script run by a shell names itself")
        suite.expect(OpenbarCommand.defaultSource(Parent(name: "-zsh", arguments: ["-zsh"])) == "Terminal", "a login shell is the Terminal")
        suite.expect(OpenbarCommand.defaultSource(Parent(name: "bash", arguments: ["bash", "-c", "openbar notify x"])) == "Terminal",
                     "bash -c runs a line, not a file")
        suite.expect(OpenbarCommand.defaultSource(Parent(name: "/usr/bin/python3.12", arguments: ["python3.12", "-u", "/x/nightly.py"])) == "nightly.py",
                     "a Python script names itself")
        suite.expect(OpenbarCommand.defaultSource(Parent(name: "/usr/bin/make", arguments: ["make", "deploy"])) == "make",
                     "any other program names itself")
        suite.expect(OpenbarCommand.defaultSource(nil) == "Terminal", "nothing known: the Terminal")
        let joined: [(Parent, String)] = [
            (Parent(name: "bash", arguments: ["bash", "-lc", "openbar notify x; true"]), "Terminal"),
            (Parent(name: "sh", arguments: ["sh", "-ec", "openbar notify x"]), "Terminal"),
            (Parent(name: "node", arguments: ["node", "-e", "run('openbar')"]), "node"),
            (Parent(name: "bash", arguments: ["bash", "-l", "./deploy.sh"]), "deploy.sh"),
        ]
        for (parent, expected) in joined {
            suite.expect(OpenbarCommand.defaultSource(parent) == expected, "flags run together with -c, and node -e, run a line: \(parent)")
        }
        var procargs: [UInt8] = withUnsafeBytes(of: Int32(3)) { Array($0) }
        procargs.append(contentsOf: Array("/bin/bash".utf8))
        procargs.append(contentsOf: [0, 0, 0] as [UInt8])
        for word in ["bash", "./d.sh", "a b", "HOME=/x"] {
            procargs.append(contentsOf: Array(word.utf8))
            procargs.append(0)
        }
        suite.expect(Parent.parse(procargs: procargs) == Parent(name: "bash", arguments: ["bash", "./d.sh", "a b"]),
                     "the kernel's argument list is read up to argc")
        suite.expect(Parent.current() != nil, "the test's own parent can be read")
    }

    static func exitCodes(_ suite: TestSuite) {
        let yesNo = IslandProtocol.Request(hook: .ask, source: "s", text: "q")
        let choices = IslandProtocol.Request(hook: .ask, source: "s", text: "q", options: ["a", "no"])
        let notify = IslandProtocol.Request(hook: .notify, source: "s", text: "t")
        func out(_ outcome: IslandClient.Outcome, _ request: IslandProtocol.Request, fallback: String? = nil, json: Bool = false)
            -> OpenbarCommand.Output {
            OpenbarCommand.output(outcome, request: request, fallback: fallback, json: json, yesNo: request.isYesNo)
        }
        func reply(_ json: String) -> IslandClient.Outcome {
            .reply(object(Data(json.utf8)).compactMapValues(AnyHashableJSON.init))
        }
        suite.expect(out(reply(#"{"ok":true}"#), notify) == .init(code: 0), "a notice taken: 0, nothing printed")
        suite.expect(out(.noIsland, notify).code == 2 && out(.noIsland, notify).stderr != nil, "no island: 2")
        suite.expect(out(.lateness, notify).code == 2, "an island that never answers a notice: 2")
        suite.expect(out(reply(#"{"ok":false,"reason":"rate-limited"}"#), notify).code == 5, "a notice refused: 5")
        suite.expect(out(reply(#"{"answer":"yes"}"#), yesNo) == .init(stdout: "yes", code: 0), "yes: printed, 0")
        suite.expect(out(reply(#"{"answer":"no"}"#), yesNo) == .init(stdout: "no", code: 1), "no: printed, 1")
        suite.expect(out(reply(#"{"answer":"no"}"#), choices) == .init(stdout: "no", code: 0), "an option called no in a choice: 0")
        suite.expect(OpenbarCommand.output(reply(#"{"answer":"No"}"#), request: yesNo, fallback: nil, json: false, yesNo: true).code == 1,
                     "a No in any case exits 1")
        if case .success(let given) = parse("ask", "q", "--options", "No,Yes"), case .success(let plain) = parse("ask", "q"),
           case .success(let other) = parse("ask", "q", "--options", "yes,no,later") {
            suite.expect(given.yesNo && plain.yesNo && !other.yesNo,
                         "Yes and No in any case and order are the yes/no question, so the red No never goes ahead")
        } else { suite.expect(false, "all parse") }
        suite.expect(out(reply(#"{"answer":null,"reason":"dismissed"}"#), yesNo) == .init(code: 1), "dismissed: 1, nothing printed")
        suite.expect(out(reply(#"{"answer":null,"reason":"timeout"}"#), yesNo).code == 3, "timed out: 3")
        suite.expect(out(.lateness, yesNo).code == 3, "no answer by the command's own deadline: 3")
        suite.expect(out(reply(#"{"answer":null,"reason":"timeout"}"#), choices, fallback: "a") == .init(stdout: "a", code: 0),
                     "a default stands in for the answer")
        suite.expect(out(reply(#"{"answer":null,"reason":"timeout"}"#), yesNo, fallback: "no") == .init(stdout: "no", code: 1),
                     "a default of no exits as no would")
        suite.expect(out(reply(#"{"answer":null,"reason":"hidden"}"#), yesNo).code == 4, "a hidden folder: 4")
        for reason in ["busy", "rate-limited", "invalid", "unsupported"] {
            suite.expect(out(reply(#"{"answer":null,"reason":"\#(reason)"}"#), yesNo).code == 5, "\(reason): 5")
        }
        suite.expect(out(.noIsland, yesNo).code == 2, "no island to ask: 2")
        suite.expect(out(reply(#"{"answer":"yes"}"#), yesNo, json: true) == .init(stdout: #"{"answer":"yes"}"#, code: 0),
                     "--json prints the island's answer")
        suite.expect(out(.noIsland, yesNo, json: true) == .init(stdout: #"{"answer":null,"reason":"no-island"}"#, code: 2)
                     && out(.noIsland, notify, json: true) == .init(stdout: #"{"ok":false,"reason":"no-island"}"#, code: 2),
                     "--json says when no island listens, and keeps the code")
        suite.expect(out(reply(#"{"answer":null,"reason":"timeout"}"#), choices, fallback: "a", json: true).stdout
                     == #"{"answer":"a","default":true,"reason":"timeout"}"#, "--json marks a default")
        suite.expect(out(reply(#"{"answer":null,"reason":"hidden"}"#), yesNo, json: true).stderr == nil, "--json writes no message")
    }

    // MARK: MCP

    static func mcp(_ suite: TestSuite) {
        let lock = NSLock()
        var sent: [[String: Any]] = []
        var next: IslandClient.Outcome = .noIsland
        let server = OpenbarMCP(socket: "/nowhere", cwd: "/work/shop", home: "/Users/me") { data, _, _ in
            lock.withLock {
                sent.append(object(data))
                return next
            }
        }
        func call(_ line: String) -> [String: Any]? {
            let group = DispatchGroup()
            var response: [String: Any]?
            server.handle(line, group: group) { data in lock.withLock { response = object(data) } }
            group.wait()
            return lock.withLock { response }
        }
        let initialized = call(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"claude-code","version":"2"}}}"#)
        let result = initialized?["result"] as? [String: Any]
        let version: String? = result?["protocolVersion"] as? String
        let capabilities: [String: Any]? = result?["capabilities"] as? [String: Any]
        let serverInfo: [String: Any]? = result?["serverInfo"] as? [String: Any]
        let serverName: String? = serverInfo?["name"] as? String
        let initializedID: Int? = initialized?["id"] as? Int
        suite.expect(version == "2025-06-18", "initialize keeps a version it knows: \(String(describing: initialized))")
        suite.expect(capabilities?["tools"] != nil && serverName == "openbar" && initializedID == 1, "and offers tools")
        let newer = call(#"{"jsonrpc":"2.0","id":"x","method":"initialize","params":{"protocolVersion":"2099-01-01"}}"#)
        let newerVersion: String? = str(dict(newer?["result"])["protocolVersion"])
        let newerID: String? = str(newer?["id"])
        suite.expect(newerVersion == OpenbarMCP.versions[0] && newerID == "x", "an unknown version gets the newest, with a string id kept")
        suite.expect(call(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil, "a notification gets no answer")
        let ping = dict(call(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#)?["result"])
        suite.expect(ping.isEmpty, "ping")
        let listed = dict(call(#"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#)?["result"])
        let tools: [[String: Any]] = listed["tools"] as? [[String: Any]] ?? []
        let toolNames: [String] = tools.compactMap { str($0["name"]) }
        let required: [[String]] = tools.map { dict($0["inputSchema"])["required"] as? [String] ?? [] }
        suite.expect(toolNames == ["notify", "ask"], "two tools")
        suite.expect(required == [["text"], ["text"]], "each needing text")
        func code(_ line: String) -> Int? { int(dict(call(line)?["error"])["code"]) }
        suite.expect(code(#"{"jsonrpc":"2.0","id":4,"method":"resources/list"}"#) == -32601, "an unknown method")
        suite.expect(code("{nope") == -32700, "a line that isn't JSON")
        suite.expect(code(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"shout","arguments":{}}}"#) == -32602,
                     "an unknown tool")

        func tool(_ name: String, _ arguments: String, _ outcome: IslandClient.Outcome) -> [String: Any] {
            lock.withLock { next = outcome }
            let response = call(#"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"\#(name)","arguments":\#(arguments)}}"#)
            return response?["result"] as? [String: Any] ?? [:]
        }
        func reply(_ json: String) -> IslandClient.Outcome { .reply(object(Data(json.utf8)).compactMapValues(AnyHashableJSON.init)) }
        func text(_ result: [String: Any]) -> String? { ((result["content"] as? [[String: Any]])?.first)?["text"] as? String }

        let shown = tool("notify", #"{"text":"Build finished","level":"success","title":"Build"}"#, reply(#"{"ok":true}"#))
        let request = lock.withLock { sent.last } ?? [:]
        let event = request["event"] as? [String: Any] ?? [:]
        let shownOK: Bool? = flag(dict(shown["structuredContent"])["ok"])
        suite.expect(shownOK == true && shown["isError"] == nil, "notify shows: \(shown)")
        let sentHook: String? = request["hook"] as? String
        let sentSource: String? = event["source"] as? String
        let sentProject: String? = event["project"] as? String
        let sentLevel: String? = event["level"] as? String
        suite.expect(sentHook == "notify" && sentSource == "claude-code", "the client names the source: \(request)")
        suite.expect(sentProject == "/work/shop" && sentLevel == "success", "and its folder is the project")
        let answered = tool("ask", #"{"text":"Deploy?","options":["staging","prod"],"timeout":30}"#, reply(#"{"answer":"prod"}"#))
        let answeredText: String? = text(answered)
        let answeredChoice: String? = str(dict(answered["structuredContent"])["answer"])
        suite.expect(answeredText == "prod" && answeredChoice == "prod", "ask returns the choice")
        let asked = (lock.withLock { sent.last }?["event"] as? [String: Any]) ?? [:]
        let askedOptions: [String] = asked["options"] as? [String] ?? []
        suite.expect(askedOptions == ["staging", "prod"], "ask sends its choices")
        suite.expect(int(asked["timeout"]) == 30, "and its time")
        let late = tool("ask", #"{"text":"Deploy?"}"#, reply(#"{"answer":null,"reason":"timeout"}"#))
        let lateReason: String? = str(dict(late["structuredContent"])["reason"])
        suite.expect(lateReason == "timeout" && late["isError"] == nil, "a timeout is an answer of its own, not an error")
        let fallback = tool("ask", #"{"text":"Deploy?","default":"no"}"#, reply(#"{"answer":null,"reason":"timeout"}"#))
        let fallbackText: String? = text(fallback)
        let fallbackFlag: Bool? = flag(dict(fallback["structuredContent"])["default"])
        suite.expect(fallbackText == "no" && fallbackFlag == true, "the default stands in")
        let away = tool("notify", #"{"text":"x"}"#, .noIsland)
        let awayText: String = text(away) ?? ""
        suite.expect(flag(away["isError"]) == true && awayText.contains("isn't running"), "no island is an error")
        let before = lock.withLock { sent.count }
        let bad = tool("ask", #"{"text":"x","options":["a","A"]}"#, .noIsland)
        let sentAfter = lock.withLock { sent.count }
        suite.expect(flag(bad["isError"]) == true && sentAfter == before, "bad arguments never reach the island")
        for bad in [#"{"text":"x","timeout":true}"#, #"{"text":"x","timeout":2.5}"#, #"{"text":"x","timeout":0}"#] {
            suite.expect(tool("ask", bad, .noIsland)["isError"] as? Bool == true, "\(bad) is refused before the island")
        }
        let missing = tool("notify", #"{}"#, .noIsland)
        suite.expect(missing["isError"] as? Bool == true, "text is required")
        let hidden = tool("ask", #"{"text":"x","project":"~/p"}"#, reply(#"{"answer":null,"reason":"hidden"}"#))
        let hiddenEvent = (lock.withLock { sent.last }?["event"] as? [String: Any]) ?? [:]
        let hiddenReason: String? = str(dict(hidden["structuredContent"])["reason"])
        let hiddenProject: String? = str(hiddenEvent["project"])
        suite.expect(hiddenReason == "hidden" && hiddenProject == "/Users/me/p", "a hidden folder, and ~ in a project")

        // A pending ask does not hold up the next request.
        let slow = OpenbarMCP(socket: "/nowhere", cwd: "/w", home: "/h") { _, _, _ in
            usleep(400_000)
            return .reply(["answer": .string("yes")])
        }
        let group = DispatchGroup()
        var order: [Int] = []
        slow.handle(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"ask","arguments":{"text":"q"}}}"#, group: group) { _ in
            lock.withLock { order.append(1) }
        }
        slow.handle(#"{"jsonrpc":"2.0","id":2,"method":"ping"}"#, group: group) { _ in lock.withLock { order.append(2) } }
        group.wait()
        usleep(500_000)
        suite.expect(lock.withLock { order } == [2, 1], "ping answers while an ask waits")
    }

    // MARK: Socket

    static func socket(_ suite: TestSuite) {
        let folder = "/tmp/ob-notice-\(getpid())"
        let path = folder + "/island.sock"
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let queue = DispatchQueue(label: "test.island-notices")
        let lock = NSLock()
        var held: [ClaudeHookServer.Connection] = []
        var limiter = IslandProtocol.RateLimiter()
        var board = IslandNoticeBoard()
        let server = ClaudeHookServer(path: path, queue: queue) { payload, connection in
            guard IslandProtocol.isExternal(payload) else { return connection.finish() }
            guard case .request(let request) = IslandProtocol.decode(payload) else {
                if case .refused(let reason, let detail) = IslandProtocol.decode(payload) {
                    connection.finish(IslandProtocol.refusal(IslandProtocol.hook(of: payload), reason, detail: detail))
                }
                return
            }
            switch IslandNoticeBoard.admit(request, now: Date(), limiter: &limiter, board: &board, folderMode: { _ in nil },
                                           previews: true) {
            case .refused(let reply): connection.finish(reply)
            case .shown(let notice):
                if !notice.isQuestion { return connection.finish(IslandProtocol.notifyReply()) }
                lock.withLock { held.append(connection) }
                if notice.text == "answer me" {
                    queue.asyncAfter(deadline: .now() + 0.2) { connection.finish(IslandProtocol.answerReply("no")) }
                }
            }
        }
        suite.expect(queue.sync { server.start() }, "a test island listens")

        let notify = IslandProtocol.encode(IslandProtocol.Request(hook: .notify, source: "t", text: "hi"))
        suite.expect(IslandClient.send(notify, to: path, wait: 2) == .reply(["ok": .bool(true)]), "a notice is taken")
        let ask = IslandProtocol.encode(IslandProtocol.Request(hook: .ask, pid: getpid(), source: "t", text: "answer me"))
        suite.expect(IslandClient.send(ask, to: path, wait: 3) == .reply(["answer": .string("no")]), "a question gets its answer")
        let silent = IslandProtocol.encode(IslandProtocol.Request(hook: .ask, source: "t", text: "never"))
        suite.expect(IslandClient.send(silent, to: path, wait: 0.3) == .lateness, "the command's own deadline ends a silent wait")
        usleep(100_000)
        suite.expect(lock.withLock { held.last }?.peerIsGone == false, "the asker, this process, is still there")
        let broken = Data(#"{"openbar":"external","v":1,"hook":"ask","event":{"source":"t"}}"#.utf8)
        if case .reply(let refusal) = IslandClient.send(broken, to: path, wait: 2) {
            suite.expect(refusal["reason"] == .string("invalid") && refusal["detail"] == .string("text"), "a broken request says why")
        } else { suite.expect(false, "a broken request is answered") }
        suite.expect(IslandClient.send(notify, to: folder + "/none.sock", wait: 1) == .noIsland, "no socket: no island")
        let closing = ClaudeHookServer(path: folder + "/closing.sock", queue: queue) { _, connection in connection.finish() }
        _ = queue.sync { closing.start() }
        suite.expect(IslandClient.send(ask, to: folder + "/closing.sock", wait: 1) == .noIsland,
                     "an island closing without a word counts as none")
        var info = stat()
        suite.expect(stat(path, &info) == 0 && info.st_mode & 0o077 == 0, "the socket is its owner's alone")

        // Another user is turned away by the island's uid check, before a
        // single byte is read (getpeereid, ClaudeHookServer.isOwner).
        var pair: [Int32] = [0, 0]
        suite.expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0, "a socket pair")
        suite.expect(ClaudeHookServer.isOwner(pair[0]) && !ClaudeHookServer.isOwner(pair[0], owner: getuid() &+ 1),
                     "the same user passes the uid check, any other user fails it")
        close(pair[0]); close(pair[1])

        queue.sync {
            lock.withLock { held.forEach { $0.finish() } }
            server.stop()
            closing.stop()
        }

        let support = URL(fileURLWithPath: "/Users/me/Library/Application Support")
        suite.expect(IslandClient.socketPath(environment: [:], bundleID: "com.openbar.app", support: support,
                                             home: URL(fileURLWithPath: "/Users/me"))
                     == "/Users/me/Library/Application Support/com.openbar.app/claude-hooks.sock",
                     "the command finds the app's socket")
        let longName = String(repeating: "x", count: 80)
        let deep = URL(fileURLWithPath: "/Users/\(longName)/Library/Application Support")
        suite.expect(IslandClient.socketPath(environment: [:], bundleID: "com.openbar.app.dev", support: deep,
                                             home: URL(fileURLWithPath: "/Users/me")) == "/Users/me/.openbar/com.openbar.app.dev.sock",
                     "and the short one beside the home when that path is too long")
        suite.expect(IslandClient.socketPath(environment: ["OPENBAR_SOCKET": "/tmp/x.sock"]) == "/tmp/x.sock", "OPENBAR_SOCKET first")
    }

    // MARK: Install

    static func install(_ suite: TestSuite) {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: "ob-cli-\(getpid())").path
        defer { try? manager.removeItem(atPath: root) }
        let app = root + "/Openbar.app"
        try? manager.createDirectory(atPath: app + "/Contents/Helpers", withIntermediateDirectories: true)
        manager.createFile(atPath: app + "/Contents/Helpers/openbar", contents: Data("#!/bin/sh\n".utf8),
                           attributes: [.posixPermissions: 0o755])
        let local = "\(root)/usr-local-bin"
        let brew = "\(root)/opt-homebrew-bin"
        try? manager.createDirectory(atPath: local, withIntermediateDirectories: true)
        try? manager.createDirectory(atPath: brew, withIntermediateDirectories: true)
        let bundled = CommandLineTool.bundled(in: URL(fileURLWithPath: app))
        suite.expect(bundled == app + "/Contents/Helpers/openbar", "the command inside the app is found")
        suite.expect(CommandLineTool.bundled(in: URL(fileURLWithPath: root)) == nil, "a bundle without it has none")
        suite.expect(CommandLineTool.state(bundled: nil) == .missing, "nothing to install")
        let folders = [local, brew]
        suite.expect(CommandLineTool.state(bundled: bundled, folders: folders) == .notInstalled, "not installed at first")
        var asked: [String] = []
        let never: (String) -> CommandLineTool.Failure? = { asked.append($0); return nil }
        suite.expect(CommandLineTool.install(bundled: bundled, folders: folders, privileged: never) == .success(local + "/openbar")
                     && asked.isEmpty, "a writable folder takes the link without a password")
        suite.expect(CommandLineTool.state(bundled: bundled, folders: folders) == .installed(local + "/openbar")
                     && (try? manager.destinationOfSymbolicLink(atPath: local + "/openbar")) == bundled, "and it leads to the app")
        suite.expect(CommandLineTool.install(bundled: bundled, folders: folders, privileged: never) == .success(local + "/openbar"),
                     "installing again replaces our own link")
        suite.expect(CommandLineTool.uninstall(folders: folders, privileged: never) == nil
                     && !CommandLineTool.exists(local + "/openbar"), "uninstall takes it away")

        manager.createFile(atPath: local + "/openbar", contents: Data("someone else's".utf8))
        suite.expect(CommandLineTool.install(bundled: bundled, folders: folders, privileged: never) == .failure(.occupied(local + "/openbar")),
                     "another openbar is never replaced")
        suite.expect(CommandLineTool.state(bundled: bundled, folders: folders) == .occupied(local + "/openbar"), "and says so")
        suite.expect(CommandLineTool.uninstall(folders: folders, privileged: never) == nil && CommandLineTool.exists(local + "/openbar"),
                     "nor taken away")
        try? manager.removeItem(atPath: local + "/openbar")

        // Homebrew's cask link counts as installed, from any Openbar copy.
        try? manager.createSymbolicLink(atPath: brew + "/openbar", withDestinationPath: bundled ?? "")
        suite.expect(CommandLineTool.state(bundled: bundled, folders: folders) == .installed(brew + "/openbar"), "a cask's link counts")
        try? manager.removeItem(atPath: brew + "/openbar")

        let locked = root + "/locked"
        try? manager.createDirectory(atPath: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
        asked = []
        let cancel: (String) -> CommandLineTool.Failure? = { asked.append($0); return .cancelled }
        suite.expect(CommandLineTool.install(bundled: bundled, folders: [locked], privileged: cancel) == .failure(.cancelled)
                     && asked.first?.contains("/bin/ln -sfn") == true && asked.first?.contains("'\(locked)/openbar'") == true,
                     "an unwritable folder asks for a password, and a Cancel says so: \(asked)")
        suite.expect(CommandLineTool.install(bundled: nil, folders: folders, privileged: never) == .failure(.missing), "no command, no link")
        suite.expect(CommandLineTool.quoted("it's") == #"'it'\''s'"#, "quoting for the shell")
        let gone = "\(root)/Gone.app/Contents/Helpers/openbar"
        try? manager.createSymbolicLink(atPath: "\(local)/openbar", withDestinationPath: gone)
        suite.expect(CommandLineTool.state(bundled: bundled, folders: folders) == .notInstalled,
                     "a link into an app since moved runs nothing, so it isn't installed")
        suite.expect(CommandLineTool.install(bundled: bundled, folders: [local], privileged: never) == .success(local + "/openbar")
                     && (try? manager.destinationOfSymbolicLink(atPath: local + "/openbar")) == bundled, "and Install mends it")
        try? manager.removeItem(atPath: local + "/openbar")
        suite.expect(CommandLineTool.installFolders == ["/usr/local/bin"] && CommandLineTool.ownsLink("/usr/local/bin/openbar")
                     && !CommandLineTool.ownsLink("/opt/homebrew/bin/openbar"), "Settings never writes into Homebrew's folder")
        suite.expect(CommandLineTool.isOurs(destination: "/Applications/Openbar (Developer).app/Contents/Helpers/openbar")
                     && !CommandLineTool.isOurs(destination: "/usr/local/Cellar/openbar/1.0/bin/openbar"), "what counts as ours")
    }
}
