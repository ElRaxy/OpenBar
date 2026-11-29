// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// How full a session's context is (#308): a small ring on its row, the
// figures and a warning on its page. Nothing is drawn where the agent tells
// no figure, and no limit is guessed.

import { getLanguage } from "../../i18n";
import { compactNumber } from "../format";
import { S } from "../strings";
import { useSessions } from "../store";
import { PROVIDER_NAMES, type ContextUse, type Session } from "../types";

/** Where the ring turns amber, and where it turns red and the page warns. */
export const CONTEXT_WARN = 0.75;
export const CONTEXT_DANGER = 0.9;

export type ContextLevel = "ok" | "warn" | "danger";

/** How much of the limit is used, 0 to 1, or null when there is no limit to measure against. */
export function contextShare(context: ContextUse | undefined): number | null {
  if (!context || !context.limit || context.limit <= 0 || context.used <= 0) return null;
  return Math.min(1, context.used / context.limit);
}

export function contextLevel(share: number): ContextLevel {
  return share >= CONTEXT_DANGER ? "danger" : share >= CONTEXT_WARN ? "warn" : "ok";
}

/** "142K / 200K · 71%". */
export function contextFigures(context: ContextUse): string | null {
  const share = contextShare(context);
  if (share === null || !context.limit) return null;
  return `${compactNumber(context.used)} / ${compactNumber(context.limit)} · ${Math.round(share * 100)}%`;
}

function clock(at: number): string {
  try {
    return new Intl.DateTimeFormat(getLanguage(), { hour: "numeric", minute: "2-digit" }).format(new Date(at * 1000));
  } catch {
    return new Date(at * 1000).toLocaleTimeString();
  }
}

/** The ring on the row's first line, beside the model and the task count. */
export function ContextRing({ session }: { session: Session }) {
  const show = useSessions((s) => s.prefs.contextUse);
  const share = show ? contextShare(session.context) : null;
  if (share === null) return null;
  const percent = Math.round(share * 100);
  const label = S.context(percent);
  return (
    <span className={`p-context is-${contextLevel(share)}`} role="img" aria-label={label} title={label}>
      <svg viewBox="0 0 16 16" width="13" height="13" aria-hidden>
        <circle cx="8" cy="8" r="6" className="p-context-track" />
        <circle
          cx="8"
          cy="8"
          r="6"
          className="p-context-fill"
          pathLength="1"
          strokeDasharray={`${share} 1`}
          transform="rotate(-90 8 8)"
        />
      </svg>
    </span>
  );
}

/** On the session's page: the figures, a warning near the limit, and the last compaction. */
export function ContextNote({ session }: { session: Session }) {
  const show = useSessions((s) => s.prefs.contextUse);
  const context = session.context;
  const share = show ? contextShare(context) : null;
  if (!context || share === null) return null;
  const level = contextLevel(share);
  return (
    <div className={`p-context-note is-${level}`}>
      <span>
        <span className="p-context-name">{S.contextLabel}</span> {contextFigures(context)}
      </span>
      {level === "danger" ? <span>{S.contextSoon(PROVIDER_NAMES[session.provider])}</span> : null}
      {context.compactedAt ? <span>{S.compactedAt(clock(context.compactedAt))}</span> : null}
    </div>
  );
}
