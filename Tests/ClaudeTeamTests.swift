// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Claude Code agent teams under their lead (#311). Mirrors
/// windows/src-tauri/src/sessions/teams.rs and the team tests in engine.rs.
enum ClaudeTeamTests {
    static func run(_ suite: TestSuite) {
        suite.run("teams files") { files(suite) }
        suite.run("teams hooks") { hooks(suite) }
        suite.run("teams in-process") { inProcess(suite) }
        suite.run("teams asks and failures") { asks(suite) }
        suite.run("teams shut down and gone") { gone(suite) }
        suite.run("teams in panes") { panes(suite) }
        suite.run("teams on the row") { rows(suite) }
    }

    typealias E = ClaudeSessionEngineTests
    static let lead = "2464b545-a278-4cf1-ace9-da71d6afa79a"
    static let configJSON = """
    {"name":"session-2464b545","leadAgentId":"team-lead@session-2464b545","leadSessionId":"\(lead)",
     "members":[
      {"agentId":"team-lead@session-2464b545","name":"team-lead","agentType":"team-lead","tmuxPaneId":"leader","backendType":"in-process"},
      {"agentId":"researcher@session-2464b545","name":"researcher","agentType":"general-purpose","color":"blue","tmuxPaneId":"in-process","backendType":"in-process"},
      {"agentId":"tester@session-2464b545","name":"tester","agentType":"qa-runner","color":"green","tmuxPaneId":"%2","backendType":"tmux","isActive":false}]}
    """

    static func config(_ members: [(String, ClaudeTeammate.Pane?)]) -> ClaudeTeams.Config {
        ClaudeTeams.Config(name: "session-s1", members: members.map {
            ClaudeTeams.Member(name: $0.0, agentType: "general-purpose", color: "blue", pane: $0.1, active: nil)
        })
    }

    static func mate(_ engine: ClaudeSessionEngine, _ seconds: TimeInterval, _ name: String) -> ClaudeTeammate? {
        E.only(engine, seconds)?.team?.members.first { $0.name == name }
    }

    static func files(_ suite: TestSuite) {
        suite.expect(ClaudeTeams.teamName(lead) == "session-2464b545", "the team is named as Claude Code names it")
        suite.expect(ClaudeTeams.teamName("AB_d") == "session-ab-d", "anything not a letter or digit becomes a dash")
        let home = URL(fileURLWithPath: "/h/.claude")
        suite.expect(ClaudeTeams.configURL(claude: home, sessionID: lead).path == "/h/.claude/teams/session-2464b545/config.json",
                     "the config sits under the team's name")
        suite.expect(ClaudeTeams.tasksFolder(claude: home, sessionID: lead).path == "/h/.claude/tasks/session-2464b545",
                     "so does its task list")
        let config = ClaudeTeams.config(Data(configJSON.utf8), sessionID: lead)
        suite.expect(config?.members.map(\.name) == ["researcher", "tester"], "the lead is left out")
        suite.expect(config?.members.first?.pane == nil && config?.members.last?.pane == .tmux, "where each one runs")
        suite.expect(config?.members.last?.agentType == "qa-runner" && config?.members.last?.active == false,
                     "its agent type and whether it is active")
        suite.expect(ClaudeTeams.config(Data(configJSON.utf8), sessionID: "someone-else") == nil, "another lead's team is not this one's")
        suite.expect(ClaudeTeams.config(Data("{".utf8), sessionID: lead) == nil, "a broken file is nothing")
        let ask = ClaudeTeams.workerAsk("researcher needs permission for Bash")
        suite.expect(ask?.name == "researcher" && ask?.tool == "Bash", "the lead's notice names who asks for what")
        suite.expect(ClaudeTeams.workerAsk("Claude needs your permission") == nil, "the lead's own notice names nobody")
        let args = ["/u/.local/share/claude/versions/2.1.318", "--agent-id", "researcher@session-35a5ab0f", "--agent-name",
                    "researcher", "--team-name", "session-35a5ab0f", "--agent-color", "blue", "--parent-session-id",
                    "35a5ab0f-8169-45f3-9ab3-941c5bbc3be6"]
        suite.expect(ClaudeTeams.paneArgs(args) == ClaudeTeams.PaneArgs(name: "researcher", team: "session-35a5ab0f",
                                                                          leadSession: "35a5ab0f-8169-45f3-9ab3-941c5bbc3be6"),
                     "a pane teammate's process names it, its team and its lead")
        suite.expect(ClaudeTeams.paneArgs(["claude", "--agent-id", "tester@session-1", "--parent-session-id", "lead"])?.team == "session-1",
                     "the agent id alone is enough")
        suite.expect(ClaudeTeams.paneArgs(["claude", "--resume", "x"]) == nil, "any other claude is not a teammate")
        let mate = ClaudeSubagent(id: "aresearcher-4e7318a99cc837d6", type: ClaudeSubagent.untyped, started: E.t0)
        suite.expect(ClaudeTeams.isTeammate(mate, name: "researcher") && !ClaudeTeams.isTeammate(mate, name: "research"),
                     "an in-process teammate is known by its id")
        let failed = Data("""
        {"type":"user","message":{"role":"user","content":"go"}}
        {"type":"assistant","isApiErrorMessage":true,"message":{"role":"assistant","stop_reason":"stop_sequence"}}
        """.utf8)
        suite.expect(ClaudeTeams.lastTurnFailed(failed), "a transcript that ends on the error failed")
        suite.expect(!ClaudeTeams.lastTurnFailed(failed + Data("\n{\"type\":\"user\"}".utf8)), "one asked again since did not")
        let tasks = ClaudeTranscriptReader.tasks([
            Data(#"{"id":"1","subject":"Map the API","owner":"researcher","status":"in_progress"}"#.utf8),
            Data(#"{"id":"2","subject":"Run the tests","status":"pending"}"#.utf8),
        ], policy: ClaudeContentPolicy(previews: true))
        suite.expect(tasks?.items.map(\.owner) == ["researcher", nil], "each task keeps who took it")
        suite.expect(ClaudeTeams.task(of: tasks, name: "researcher") == "Map the API", "a teammate is on the task it owns")
    }

    static func hooks(_ suite: TestSuite) {
        suite.expect(Array(ClaudeHookInstaller.events.suffix(3)) == ["TeammateIdle", "TaskCreated", "TaskCompleted"],
                     "the team events are installed with the others")
        let base = #""session_id":"s1","transcript_path":"/x/s1.jsonl","cwd":"/a""#
        func decode(_ json: String) -> ClaudeHookFact.Event? {
            ClaudeHookMessage.decode(Data(json.utf8), requestID: "r1", now: E.t0, policy: ClaudeContentPolicy(previews: false))?.fact.event
        }
        suite.expect(decode("{\(base),\"hook_event_name\":\"TeammateIdle\",\"teammate_name\":\"researcher\"}") == .teammateIdle(name: "researcher"),
                     "a teammate going to rest")
        suite.expect(decode("{\(base),\"hook_event_name\":\"TaskCompleted\",\"task_id\":\"1\",\"task_subject\":\"x\"}") == .teamTasks,
                     "a task done")
        suite.expect(decode("{\(base),\"hook_event_name\":\"Notification\",\"notification_type\":\"worker_permission_prompt\",\"message\":\"researcher needs permission for Bash\"}")
                     == .workerAsk(name: "researcher", tool: "Bash"), "a pane teammate's ask, named")
        suite.expect(decode("{\(base),\"hook_event_name\":\"Notification\",\"notification_type\":\"permission_prompt\",\"message\":\"Claude needs your permission\"}")
                     == .notification(type: "permission_prompt"), "any other notice keeps its words out")
        // The hook never answers them: only a permission is held.
        let idle = Data("{\(base),\"hook_event_name\":\"TaskCreated\",\"task_id\":\"1\",\"task_subject\":\"x\"}".utf8)
        suite.expect(!ClaudeHookMessage.isPermissionRequest(idle), "a team event is let go at once")
    }

    static func inProcess(_ suite: TestSuite) {
        let engine = ClaudeSessionEngine()
        engine.ingest(records: [E.record(status: .busy)], now: E.at(0))
        engine.ingest(team: config([("researcher", nil), ("tester", nil)]), for: "s1", now: E.at(0))
        let id = "aresearcher-4e7318a99cc837d6"
        engine.ingest(hook: E.hook(.subagentStarted(id: id, type: "researcher"), 1), now: E.at(1))
        suite.expect(mate(engine, 2, "researcher")?.state == .working, "it works once it starts")
        suite.expect(mate(engine, 2, "tester")?.state == .idle, "one not started rests")
        suite.expect(E.only(engine, 2)?.subagents.isEmpty == true, "teammates are not listed among subagents")
        engine.ingest(hook: E.hook(.subagentStopped(id: id), 3), now: E.at(3))
        suite.expect(mate(engine, 3.5, "researcher")?.state == .idle, "its turn ends")
        engine.ingest(hook: E.hook(.subagentStarted(id: id, type: "researcher"), 4), now: E.at(4))
        suite.expect(mate(engine, 4.5, "researcher")?.state == .working, "it takes up its next message under the same id")
        engine.ingest(sessionID: "s1", facts: [.subagentEnded(id: id, at: E.at(3))], now: E.at(5))
        suite.expect(mate(engine, 5, "researcher")?.state == .working, "the end of the run before, read late, does not stop it")
        suite.expect(mate(engine, 5, "researcher")?.since == E.at(4.5), "dated from when it went back to work")
    }

    static func asks(_ suite: TestSuite) {
        let engine = ClaudeSessionEngine()
        engine.ingest(records: [E.record(status: .busy)], now: E.at(0))
        engine.ingest(team: config([("researcher", nil), ("tester", nil)]), for: "s1", now: E.at(0))
        let id = "aresearcher-0123456789abcdef"
        engine.ingest(hook: E.hook(.subagentStarted(id: id, type: "researcher"), 1), now: E.at(1))
        let ask = ClaudePermission(requestID: "r1", tool: "Bash", summary: "npm test", offersAlways: true, since: E.at(2))
        engine.ingest(hook: E.hook(.permissionRequested(ask), 2, agent: id), now: E.at(2))
        let researcher = mate(engine, 2.5, "researcher")
        suite.expect(researcher?.state == .waiting && researcher?.requestID == "r1" && researcher?.asks == "Bash",
                     "a teammate's held ask names it")
        engine.resolvePermission(requestID: "r1")
        suite.expect(mate(engine, 3, "researcher")?.state == .working, "answered, it goes on")
        let tester = "atester-6787aa00bb11cc22"
        engine.ingest(hook: E.hook(.subagentStarted(id: tester, type: "tester"), 3), now: E.at(3))
        engine.ingest(sessionID: "s1", facts: [.subagentEnded(id: tester, at: E.at(4)), .subagentFailed(id: tester, at: E.at(4))], now: E.at(4))
        suite.expect(mate(engine, 4.5, "tester")?.state == .failed, "a request that failed fires no hook: the transcript says so")
    }

    static func gone(_ suite: TestSuite) {
        let engine = ClaudeSessionEngine()
        engine.ingest(records: [E.record(status: .busy)], now: E.at(0))
        engine.ingest(team: config([("researcher", nil), ("writer", nil)]), for: "s1", now: E.at(0))
        engine.ingest(team: config([("researcher", nil)]), for: "s1", now: E.at(5))
        suite.expect(mate(engine, 6, "writer")?.state == .shutDown, "one that left the config shut down")
        engine.ingest(team: nil, for: "s1", now: E.at(7))
        suite.expect(E.only(engine, 8)?.team == nil, "the team's folder gone, no teammate is left")
        let alone = ClaudeSessionEngine()
        alone.ingest(records: [E.record(status: .idle)], now: E.at(0))
        alone.ingest(team: config([]), for: "s1", now: E.at(0))
        suite.expect(E.only(alone, 1)?.team == nil, "a team with only its lead shows nothing")
    }

    static func panes(_ suite: TestSuite) {
        let engine = ClaudeSessionEngine()
        engine.ingest(records: [E.record(status: .idle)], now: E.at(0))
        engine.ingest(team: config([("researcher", .tmux), ("writer", .tmux)]), for: "s1", now: E.at(0))
        engine.ingest(hook: E.hook(.promptSubmitted, 0.5), now: E.at(0.5))
        engine.ingest(hook: E.hook(.stopped(lastText: nil), 1), now: E.at(1))
        engine.ingest(paneHook: .toolStarted(E.tool("t9", 2)), lead: "s1", name: "researcher")
        suite.expect(E.only(engine, 2.5)?.phase == .background, "its teammate still works, so the lead is not done")
        suite.expect(mate(engine, 2.5, "researcher")?.state == .working && mate(engine, 2.5, "writer")?.state == .idle,
                     "each pane teammate by its own hooks")
        // The notice comes before the registry says the lead waits.
        engine.ingest(hook: E.hook(.workerAsk(name: "researcher", tool: "Bash"), 3), now: E.at(3))
        _ = E.only(engine, 3)
        engine.ingest(records: [E.record(status: .waiting, waitingFor: ClaudeSessionRecord.permissionPrompt, changed: 4)], now: E.at(4))
        let waiting = mate(engine, 4.5, "researcher")
        suite.expect(E.only(engine, 4.5)?.phase == .waitingPermission && waiting?.state == .waiting && waiting?.asks == "Bash"
                     && waiting?.requestID == nil, "its ask waits in the lead's terminal, and only there can it be answered")
        engine.ingest(records: [E.record(status: .idle, changed: 5)], now: E.at(5))
        engine.ingest(paneHook: .toolFinished(id: "t9", failed: false), lead: "s1", name: "researcher")
        engine.ingest(paneHook: .stopped(lastText: nil), lead: "s1", name: "researcher")
        engine.ingest(paneHook: .sessionEnded, lead: "s1", name: "writer")
        suite.expect(mate(engine, 6, "researcher")?.state == .idle && mate(engine, 6, "writer")?.state == .shutDown,
                     "answered, it rests; the one that ended shut down")
        engine.ingest(paneHook: .toolFinished(id: "t10", failed: false), lead: "s1", name: "researcher")
        engine.paneFailed(lead: "s1", name: "researcher", failed: true)
        suite.expect(mate(engine, 7, "researcher")?.state == .failed, "failing mid-turn: no hook after, the transcript says so")
    }

    static func rows(_ suite: TestSuite) {
        let text = NotchClaudeSessionStrings.enUS
        let engine = ClaudeSessionEngine(policy: ClaudeContentPolicy(previews: true))
        engine.ingest(records: [E.record(status: .busy)], now: E.at(0))
        engine.ingest(team: config([("researcher", nil)]), for: "s1", now: E.at(0))
        engine.ingest(sessionID: "s1", facts: [.tasks(ClaudeTaskProgress.from(owned: [
            ("Map the API", "", .current, "researcher"), ("Notes", "", .done, nil), ("Tag", "", .pending, nil),
        ], previews: true)!)], now: E.at(0))
        guard let session = E.only(engine, 1), let team = session.team else {
            return suite.expect(false, "the lead carries its team")
        }
        suite.expect(NotchClaudeTeam.line(session, team: team, text: text) == "Team · 1 of 3 tasks", "how far the team's list is")
        var none = session
        none.tasks = nil
        suite.expect(NotchClaudeTeam.line(none, team: team, text: text) == "Team · 1 teammate", "a team without a list counts its teammates")
        suite.expect(NotchClaudeTeam.activity(session, phaseName: "In background", text: text) == "Team · 1 of 3 tasks",
                     "the lead's line while its team works")
        suite.expect(team.members.first?.task == "Map the API", "the teammate's task")
        suite.expect(NotchClaudeTeam.markWearsOwnColor(.working), "working wears the teammate's color, not Claude's")
        suite.expect([.idle, .waiting, .failed, .shutDown].allSatisfy { !NotchClaudeTeam.markWearsOwnColor($0) },
                     "the other states keep their own color")
    }
}
