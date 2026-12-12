// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// A Claude Code agent team under its lead (#311): which teammates show
// first, their colors, and the words for their states.

import { shellForAgentColor, SHELL_RGB } from "../clawd/costume";
import { CLAUDE_TINT, LIMITED_TINT, WAITING_TINT } from "../format";
import type { Session, Snapshot, Team, Teammate, TeammateState } from "../types";
import { TS } from "./strings";

/** The session's team, when it has at least one teammate. */
export function teamOf(session: Session): Team | null {
  return session.team && session.team.members.length > 0 ? session.team : null;
}

/** Waiting on the person first, then failed, working, resting, gone. */
const ORDER: Record<TeammateState, number> = { waiting: 0, failed: 1, working: 2, idle: 3, shutDown: 4 };

export function orderedMembers(team: Team): Teammate[] {
  return [...team.members].sort(
    (a, b) => ORDER[a.state] - ORDER[b.state] || a.since - b.since || a.name.localeCompare(b.name),
  );
}

/** The teammate's own color, as Claude Code paints its name. */
export function teammateTint(color?: string): string {
  const shell = shellForAgentColor(color);
  if (!shell) return CLAUDE_TINT;
  return "#" + SHELL_RGB[shell].map((v) => v.toString(16).padStart(2, "0")).join("");
}

/** The state's color; resting and gone stay gray, so only what matters lights up. */
export function stateTint(state: TeammateState): string {
  switch (state) {
    case "waiting":
      return WAITING_TINT;
    case "failed":
      return LIMITED_TINT;
    case "working":
      return CLAUDE_TINT;
    case "idle":
      return "#ffffff80";
    case "shutDown":
      return "#ffffff4d";
  }
}

/** Whether a state's mark wears the teammate's own color. Working does, like
 * the name beside it, so a blue teammate never reads "Working" in Claude's
 * orange; waiting and failed keep theirs, resting and gone stay gray. */
export function markWearsOwnColor(state: TeammateState): boolean {
  return state === "working";
}

/** The color of a teammate's state mark: its own while working, the state's otherwise. */
export function markTint(state: TeammateState, color?: string): string {
  return markWearsOwnColor(state) ? teammateTint(color) : stateTint(state);
}

export function stateLabel(state: TeammateState): string {
  switch (state) {
    case "working":
      return TS.working;
    case "idle":
      return TS.idle;
    case "waiting":
      return TS.waiting;
    case "failed":
      return TS.failed;
    case "shutDown":
      return TS.shutDown;
  }
}

/** The general-purpose agent says nothing a name doesn't; any other type is worth its chip. */
export function shownType(mate: Teammate): string | null {
  return mate.agentType && mate.agentType !== "general-purpose" ? mate.agentType : null;
}

/** "Team · 3 of 7 tasks", or "Team · 3 teammates" when the team keeps no list. */
export function teamLine(session: Session, team: Team): string {
  const t = session.tasks;
  if (t && t.total > 0) return TS.teamTasks(t.done, t.total);
  return TS.teamMembers(team.members.filter((m) => m.state !== "shutDown").length);
}

/** What a teammate is on, in a few words: its task, or what it asks. */
export function teammateDetail(mate: Teammate): string {
  if (mate.state === "waiting" && mate.asks) return TS.asks(mate.asks);
  if (mate.state === "failed") return mate.task ?? TS.failedDetail;
  if (mate.state === "shutDown") return TS.shutDownDetail;
  if (mate.state === "idle") return mate.task ?? TS.free;
  return mate.task ?? mate.activity ?? TS.onIt;
}

/** One line for a screen reader: who, what kind, how far, on what. */
export function teammateLabel(mate: Teammate): string {
  return [mate.name, shownType(mate), stateLabel(mate.state), teammateDetail(mate)].filter(Boolean).join(", ");
}

/** The teammate an ask on the lead comes from: named by the hook, or the one
 *  waiting while the lead's terminal holds a teammate's dialog. */
export function askerOf(session: Session): Teammate | null {
  const team = teamOf(session);
  if (!team) return null;
  const request = session.permission?.requestId;
  if (request) return team.members.find((m) => m.requestId === request) ?? null;
  if (session.phase !== "waitingPermission") return null;
  return team.members.find((m) => m.state === "waiting" && !m.requestId) ?? null;
}

/** The sessions with their teams joined on, as the backend sends them apart. */
export function withTeams(snapshot: Snapshot): Snapshot {
  const teams = snapshot.teams;
  if (!teams || Object.keys(teams).length === 0) return snapshot;
  return { ...snapshot, sessions: snapshot.sessions.map((s) => (teams[s.id] ? { ...s, team: teams[s.id] } : s)) };
}

/** The lead's second line while it leads a team (null: the usual one). */
export function teamActivity(session: Session, phaseLabel: string): string | null {
  const team = teamOf(session);
  if (!team) return null;
  const asker = askerOf(session);
  const p = session.permission;
  if (asker && session.phase === "waitingPermission") {
    const what = p ? (p.fitsOnALine ? p.detail : (p.summary ?? p.tool)) : (asker.asks ?? "");
    return `${phaseLabel} · ${TS.wantsToRun(asker.name, what)}`;
  }
  switch (session.phase) {
    case "generating":
    case "runningTool":
    case "background":
      return teamLine(session, team);
    case "finished":
    case "idle":
      return `${phaseLabel} · ${teamLine(session, team)}`;
    default:
      return null;
  }
}
