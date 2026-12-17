// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { openCount } from "./format";
import { isHidden } from "./quiet";
import { codexServer, type Session, type Snapshot } from "./types";

type AutoAllow = Record<string, boolean>;

/** Starts still to come or to answer: waiting, missed, or that failed (#512). */
export function scheduledCount(snapshot: Pick<Snapshot, "scheduled">): number {
  return (snapshot.scheduled ?? []).filter((s) => s.state !== "starting").length;
}

/** Include the brief status-only frames before/after the actual request. */
export function hidesAutoApproval(session: Session, autoAllow: AutoAllow): boolean {
  return (
    !!autoAllow[session.id] &&
    codexServer(session) &&
    session.phase === "waitingPermission" &&
    session.waitingFor !== "terminal" &&
    !session.permission?.questions.length &&
    !session.permission?.command?.requiresInspection
  );
}

// Selectors must return stable references until their inputs change.
interface Presented {
  /** Every session, hidden ones too. */
  all: Snapshot;
  /** Without the ones the person hid (#310), as the list shows them. */
  listed?: Snapshot;
}
const cache = new WeakMap<Snapshot, WeakMap<AutoAllow, Presented>>();

/**
 * Keep authoritative requests intact; present automatic approvals as blue
 * work. The sessions the person hid are left out unless `showHidden` asks.
 */
export function presentedSnapshot({
  snapshot,
  autoAllow,
  showHidden = false,
}: {
  snapshot: Snapshot;
  autoAllow: AutoAllow;
  showHidden?: boolean;
}): Snapshot {
  let byMode = cache.get(snapshot);
  let entry = byMode?.get(autoAllow);
  if (!entry) {
    entry = { all: present(snapshot, autoAllow) };
    if (!byMode) {
      byMode = new WeakMap();
      cache.set(snapshot, byMode);
    }
    byMode.set(autoAllow, entry);
  }
  if (showHidden) return entry.all;
  if (!entry.listed) {
    const sessions = entry.all.sessions.filter((session) => !isHidden(session));
    entry.listed = sessions.length === entry.all.sessions.length ? entry.all : { ...entry.all, sessions };
  }
  return entry.listed;
}

function present(snapshot: Snapshot, autoAllow: AutoAllow): Snapshot {
  // Hidden sessions stay out of the count, as they do from `finished` (ClaudeSessionCounts).
  const open = snapshot.sessions.reduce((sum, session) => sum + (isHidden(session) ? 0 : openCount(session)), 0);
  if (open !== (snapshot.counts.open ?? 0)) snapshot = { ...snapshot, counts: { ...snapshot.counts, open } };
  // The clock on the closed island while anything waits to start (#512).
  const scheduled = scheduledCount(snapshot);
  if (scheduled !== (snapshot.counts.scheduled ?? 0))
    snapshot = { ...snapshot, counts: { ...snapshot.counts, scheduled } };
  let hidden = 0;
  const sessions = snapshot.sessions.map((session) => {
    if (!hidesAutoApproval(session, autoAllow)) return session;
    hidden++;
    return {
      ...session,
      phase: "generating" as const,
      phaseSince: session.turnStarted ?? session.phaseSince,
      permission: undefined,
      laterAsks: undefined,
      waitingFor: undefined,
    };
  });
  return hidden
    ? {
        ...snapshot,
        sessions,
        counts: {
          ...snapshot.counts,
          waiting: Math.max(0, snapshot.counts.waiting - hidden),
          working: snapshot.counts.working + hidden,
          workingCodex: snapshot.counts.workingCodex + hidden,
        },
      }
    : snapshot;
}
