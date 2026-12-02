// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// A sample agent team for designing in a plain browser (#311):
//   ?sessions&team[=work|ask|pane|fail|notasks|done]   one state of the team
//   ?sessions&team=play                                  the team moving through them

import type { Permission, Session, Snapshot, TaskItem, Team, Teammate } from "../types";

const SUBJECTS = [
  "Map the public API",
  "Run the test suite",
  "Write the release notes",
  "Update the changelog",
  "Review the diff",
  "Fix the flaky upload test",
  "Tag the release",
];

function lead(t: number, over: Partial<Session>): Session {
  return {
    id: "team-lead",
    provider: "claude",
    pid: 4242,
    project: "release-train",
    cwd: "C:\\Users\\vors\\Projekty\\release-train",
    name: "release-train",
    title: "Ship 2.4 with the team",
    host: "windowsTerminal",
    acceptsReplies: true,
    phase: "background",
    phaseSince: t - 95,
    turnStarted: t - 95,
    branch: "release/2.4",
    model: "claude-sonnet-4-6",
    timeline: [],
    subagents: [],
    tokens: { input: 1200, cacheWrite: 30000, cacheRead: 420000, output: 9200 },
    cost: 1.12,
    hooked: true,
    chat: [],
    services: 0,
    ...over,
  } as Session;
}

function other(t: number): Session {
  return {
    id: "solo",
    provider: "claude",
    pid: 5151,
    project: "docs-site",
    cwd: "C:\\Users\\vors\\Projekty\\docs-site",
    name: "docs-site",
    title: "Fix broken anchors",
    host: "windowsTerminal",
    acceptsReplies: true,
    phase: "generating",
    phaseSince: t - 20,
    turnStarted: t - 20,
    timeline: [],
    subagents: [],
    tokens: { input: 800, cacheWrite: 9000, cacheRead: 60000, output: 1500 },
    cost: 0.21,
    hooked: true,
    chat: [],
    services: 0,
  } as Session;
}

function mate(
  name: string,
  color: string,
  state: Teammate["state"],
  since: number,
  over: Partial<Teammate> = {},
): Teammate {
  return { name, agentType: "general-purpose", color, state, since, ...over };
}

function tasks(states: TaskItem["state"][], owners: (string | undefined)[]) {
  const items: TaskItem[] = SUBJECTS.map((title, i) => ({ title, state: states[i] ?? "pending", owner: owners[i] }));
  const done = items.filter((i) => i.state === "done").length;
  return { done, total: items.length, current: items.find((i) => i.state === "current")?.title, items };
}

const ASK: Permission = {
  requestId: "team-r1",
  tool: "Bash",
  summary: "npm test",
  detail: "npm test",
  offersAlways: true,
  since: 0,
  questions: [],
  fitsOnALine: true,
};

export type TeamCase = "work" | "ask" | "pane" | "fail" | "notasks" | "done" | "shutdown";

export function demoTeamSession(kind: TeamCase, t = Date.now() / 1000): Session {
  const own = ["researcher", "tester", "writer"];
  switch (kind) {
    case "work":
      return lead(t, {
        team: team([
          mate("researcher", "blue", "working", t - 40, { task: SUBJECTS[0] }),
          mate("tester", "green", "working", t - 31, { task: SUBJECTS[1], agentType: "qa-runner" }),
          mate("writer", "yellow", "idle", t - 12),
        ]),
        tasks: tasks(
          ["current", "current", "done", "done", "pending", "pending", "pending"],
          [...own, "writer", "writer"],
        ),
      });
    case "ask":
      return lead(t, {
        phase: "waitingPermission",
        phaseSince: t - 6,
        permission: { ...ASK, since: t - 6 },
        team: team([
          mate("researcher", "blue", "waiting", t - 6, { task: SUBJECTS[0], asks: "Bash", requestId: "team-r1" }),
          mate("tester", "green", "working", t - 31, { task: SUBJECTS[1], agentType: "qa-runner" }),
          mate("writer", "yellow", "idle", t - 12),
        ]),
        tasks: tasks(
          ["current", "current", "done", "done", "pending", "pending", "pending"],
          [...own, "writer", "writer"],
        ),
      });
    case "pane":
      return lead(t, {
        phase: "waitingPermission",
        phaseSince: t - 4,
        waitingFor: "permission prompt",
        host: "tmux",
        team: team([
          mate("researcher", "blue", "waiting", t - 4, { task: SUBJECTS[0], asks: "Bash", pane: "tmux" }),
          mate("tester", "green", "working", t - 31, { task: SUBJECTS[1], pane: "tmux" }),
          mate("writer", "yellow", "working", t - 18, { task: SUBJECTS[2], pane: "tmux" }),
        ]),
        tasks: tasks(["current", "current", "current", "pending", "pending", "pending", "pending"], own),
      });
    case "fail":
      return lead(t, {
        team: team([
          mate("tester", "green", "failed", t - 9, { task: SUBJECTS[1], agentType: "qa-runner" }),
          mate("researcher", "blue", "working", t - 40, { task: SUBJECTS[0] }),
          mate("writer", "yellow", "shutDown", t - 20),
        ]),
        tasks: tasks(
          ["current", "current", "done", "done", "done", "pending", "pending"],
          [...own, "writer", "writer"],
        ),
      });
    case "notasks":
      return lead(t, {
        model: "claude-opus-5-5",
        team: team([
          mate("frontend", "purple", "working", t - 50, { activity: "Edit src/checkout/Summary.tsx" }),
          mate("backend", "cyan", "working", t - 44, { activity: "Bash: cargo test -p payments" }),
          mate("reviewer", "pink", "idle", t - 8, { agentType: "code-reviewer" }),
        ]),
      });
    case "done":
      return lead(t, {
        phase: "finished",
        phaseSince: t - 15,
        team: team([
          mate("researcher", "blue", "idle", t - 40),
          mate("tester", "green", "idle", t - 31, { agentType: "qa-runner" }),
          mate("writer", "yellow", "idle", t - 25),
        ]),
        tasks: tasks(Array(7).fill("done"), [...own, "writer", "writer", "tester", "researcher"]),
      });
    case "shutdown":
      return lead(t, {
        team: team([
          mate("researcher", "blue", "working", t - 40, { task: SUBJECTS[4] }),
          mate("tester", "green", "shutDown", t - 9),
          mate("writer", "yellow", "shutDown", t - 20),
        ]),
        tasks: tasks(
          ["done", "done", "done", "done", "current", "pending", "pending"],
          [...own, "writer", "researcher"],
        ),
      });
  }
}

function team(members: Teammate[]): Team {
  return { name: "session-2464b545", members };
}

export function demoTeamSnapshot(kind: TeamCase): Snapshot {
  const t = Date.now() / 1000;
  const lead = demoTeamSession(kind, t);
  // Sent apart from the sessions, as the backend does.
  const { team, ...session } = lead;
  return {
    sessions: [session as Session, other(t)],
    teams: team ? { [lead.id]: team } : undefined,
    counts: { waiting: kind === "ask" || kind === "pane" ? 1 : 0, working: 2, limited: 0, finished: 0 },
    previews: true,
    hooksInstalled: true,
  } as Snapshot;
}

/** The team moving on its own, a step every 2.4 s, to watch the motion. */
export const PLAY: TeamCase[] = ["work", "ask", "work", "fail", "shutdown", "done"];
