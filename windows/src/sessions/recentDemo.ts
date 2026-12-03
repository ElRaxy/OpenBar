// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Sample ended sessions for designing Recent in a plain browser (?sessions&recent).

import type { RecentSession } from "./recent";

export function demoRecent(): RecentSession[] {
  const now = Date.now() / 1000;
  const h = 3600;
  const d = 86_400;
  const at = (ago: number, project: string, over: Partial<RecentSession> & Pick<RecentSession, "id">) => {
    const provider = over.provider ?? "claude";
    return {
      key: `${provider}:${over.id}`,
      provider,
      home: provider === "claude" ? "C:\\Users\\vors\\.claude" : "C:\\Users\\vors\\.codex",
      cwd: `C:\\Users\\vors\\Projekty\\${project}`,
      project,
      startedAt: now - ago - 40 * 60,
      endedAt: now - ago,
      ending: "finished",
      folder: "ok",
      canBackground: provider === "claude",
      canFork: true,
      ...over,
    } satisfies RecentSession;
  };
  return [
    at(2 * h, "checkout-api", { id: "c1", title: "Stripe webhooks", branch: "feat/stripe-webhooks" }),
    at(26 * h, "checkout-api", { id: "c2", title: "Fix CI cache", branch: "main", ending: "stopped" }),
    at(5 * d, "checkout-api", { id: "c3", provider: "codex", title: "Refund flow", branch: "feat/refunds" }),
    at(3 * h, "landing-page", {
      id: "l1",
      title: "Pricing section",
      branch: "feat/landing-page",
      ending: "limit",
      resetsAt: now + 2 * h,
    }),
    at(2 * d, "landing-page", {
      id: "l2",
      title: "Hero video",
      cwd: "C:\\Users\\vors\\Projekty\\landing-page\\.claude\\worktrees\\hero-video",
      branch: "worktree-hero-video",
      folder: "worktreeGone",
    }),
    at(50 * 60, "openbar", {
      id: "o1",
      provider: "codex",
      title: "Island edges",
      branch: "fix/island-edges",
      canBackground: true,
    }),
    at(4 * d, "openbar", { id: "o2", branch: "feat/recent-sessions", accountLabel: "Work" }),
    at(9 * d, "notes", { id: "n1", title: "Weekly summary", ending: "unknown" }),
  ];
}

/** Browser samples have no app behind them: the command a person would type. */
export function demoCommand(session: RecentSession): string {
  const quoted = `'${session.cwd.replaceAll("'", "''")}'`;
  return `Set-Location -LiteralPath ${quoted}; ${session.provider === "claude" ? "claude --resume" : "codex resume"} ${session.id}`;
}
