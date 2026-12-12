// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Agent teams under their lead (#311).

import { renderToStaticMarkup } from "react-dom/server";
import { expect, it, vi } from "vitest";
import { SessionsList } from "../SessionsList";
import { useSessions } from "../store";
import { PermissionCard } from "../PermissionCard";
import { demoTeamSession, demoTeamSnapshot } from "./demo";
import {
  askerOf,
  markTint,
  markWearsOwnColor,
  orderedMembers,
  stateTint,
  teamActivity,
  teamLine,
  teamOf,
  teammateTint,
  withTeams,
} from "./team";
import { TeamSection } from "./TeamSection";

vi.mock("../store", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../store")>();
  const store = actual.useSessions;
  return {
    ...actual,
    useSessions: Object.assign(
      (select: (state: ReturnType<typeof store.getState>) => unknown) => select(store.getState()),
      store,
    ),
  };
});

it("joins the teams the backend sends apart onto their sessions", () => {
  const raw = demoTeamSnapshot("work");
  expect(raw.sessions.find((s) => s.id === "team-lead")?.team).toBeUndefined();
  const joined = withTeams(raw);
  expect(joined.sessions.find((s) => s.id === "team-lead")?.team?.members).toHaveLength(3);
  expect(joined.sessions.find((s) => s.id === "solo")?.team).toBeUndefined();
  // No teams: the snapshot is handed on as it came.
  const plain = { ...raw, teams: undefined };
  expect(withTeams(plain)).toBe(plain);
});

it("puts teammates that want the person first", () => {
  const order = (kind: Parameters<typeof demoTeamSession>[0]) =>
    orderedMembers(teamOf(demoTeamSession(kind))!).map((m) => `${m.name}:${m.state}`);
  expect(order("ask")[0]).toBe("researcher:waiting");
  expect(order("fail")).toEqual(["tester:failed", "researcher:working", "writer:shutDown"]);
});

it("says what the team is at on the lead's line", () => {
  const work = demoTeamSession("work");
  expect(teamLine(work, work.team!)).toBe("Team · 2 of 7 tasks");
  const none = demoTeamSession("notasks");
  expect(teamLine(none, none.team!)).toBe("Team · 3 teammates");
  expect(teamActivity(work, "In background")).toBe("Team · 2 of 7 tasks");
  const done = demoTeamSession("done");
  expect(teamActivity(done, "Done")).toBe("Done · Team · 7 of 7 tasks");
  const ask = demoTeamSession("ask");
  expect(teamActivity(ask, "Needs permission")).toBe("Needs permission · researcher wants to run npm test");
  // A session without a team keeps its own line.
  expect(teamActivity({ ...work, team: undefined }, "In background")).toBeNull();
});

it("knows which teammate asks, held by the island or in the lead's terminal", () => {
  expect(askerOf(demoTeamSession("ask"))?.name).toBe("researcher");
  expect(askerOf(demoTeamSession("pane"))?.name).toBe("researcher");
  // The lead's own ask is nobody's from the team.
  const own = demoTeamSession("ask");
  expect(askerOf({ ...own, permission: { ...own.permission!, requestId: "own" } })).toBeNull();
  expect(askerOf(demoTeamSession("work"))).toBeNull();
});

it("draws the team under its lead, the state in words as well as color", () => {
  useSessions.setState((s) => ({
    snapshot: withTeams(demoTeamSnapshot("fail")),
    prefs: { ...s.prefs, grouping: "none" },
  }));
  const html = renderToStaticMarkup(<SessionsList />);
  expect(html).toContain("tm-tree");
  expect(html.match(/class="tm-row /g)).toHaveLength(3);
  expect(html).toContain("Team · 3 of 7 tasks");
  expect(html).toContain('aria-label="tester, qa-runner, Failed, Run the test suite"');
  expect(html).toContain("Shut down");
  expect(html).toContain("Left the team");
});

it("lists teammates and the team's tasks with owners on the lead's page", () => {
  const session = demoTeamSession("work");
  const html = renderToStaticMarkup(<TeamSection session={session} now={Date.now() / 1000} />);
  expect(html.match(/class="tp-member /g)).toHaveLength(3);
  expect(html.match(/class="tp-task /g)).toHaveLength(7);
  expect(html).toContain("tp-owner-dot");
  expect(html).toContain("Nobody yet");
  // Teammates inside the lead are reached through it.
  expect(html).toContain("To reach a teammate inside the lead, reply to the lead.");
  expect(html).not.toContain("tp-action");
  const pane = renderToStaticMarkup(<TeamSection session={demoTeamSession("pane")} now={Date.now() / 1000} />);
  expect(pane.match(/class="tp-action"/g)?.length).toBe(6);
  expect(pane).not.toContain("inside the lead");
});

it("names the teammate on its permission card", () => {
  const ask = renderToStaticMarkup(<PermissionCard session={demoTeamSession("ask")} onOpen={() => {}} />);
  expect(ask).toContain("tp-asker-name");
  expect(ask).toMatch(/researcher<\/span> asks/);
  const pane = renderToStaticMarkup(<PermissionCard session={demoTeamSession("pane")} onOpen={() => {}} />);
  expect(pane).toContain("Answer it in the lead’s terminal.");
  expect(pane).toContain("Bash");
});

it("paints a working teammate's mark in its own color, the other states in theirs", () => {
  expect(markWearsOwnColor("working")).toBe(true);
  for (const state of ["idle", "waiting", "failed", "shutDown"] as const) {
    expect(markWearsOwnColor(state)).toBe(false);
    expect(markTint(state, "blue")).toBe(stateTint(state));
  }
  expect(markTint("working", "blue")).toBe(teammateTint("blue"));
  expect(markTint("working", "blue")).not.toBe(stateTint("working"));
  // No color of its own: Claude's, as its name has.
  expect(markTint("working", undefined)).toBe(teammateTint(undefined));

  useSessions.setState((s) => ({
    snapshot: withTeams(demoTeamSnapshot("work")),
    prefs: { ...s.prefs, grouping: "none" },
  }));
  const html = renderToStaticMarkup(<SessionsList />);
  const marks = [...html.matchAll(/class="tm-state is-(\w+)" style="--tm-state:([^"]+)"/g)].map(
    (m) => `${m[1]}:${m[2]}`,
  );
  expect(marks).toEqual([
    `working:${teammateTint("blue")}`,
    `working:${teammateTint("green")}`,
    `idle:${stateTint("idle")}`,
  ]);
  // The lead's page marks its teammates the same way.
  const page = renderToStaticMarkup(<TeamSection session={demoTeamSession("work")} now={Date.now() / 1000} />);
  const pageMarks = [...page.matchAll(/class="tm-state is-(\w+)" style="--tm-state:([^"]+)"/g)].map(
    (m) => `${m[1]}:${m[2]}`,
  );
  expect(pageMarks).toEqual(marks);
});
