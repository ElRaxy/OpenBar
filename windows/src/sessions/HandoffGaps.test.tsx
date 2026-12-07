// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { renderToStaticMarkup } from "react-dom/server";
import { afterEach, describe, expect, it, vi } from "vitest";
import { applyLanguage } from "../i18n";
import { demoSnapshot } from "./demo";
import { HandoffBlock, TurnDiffPage } from "./Handoff";
import { S } from "./strings";
import { useSessions } from "./store";
import { SessionsList } from "./SessionsList";
import type { FileDiff, Handoff, Session } from "./types";

// Server rendering asks Zustand for its initial snapshot; read the test state.
vi.mock("./store", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./store")>();
  const store = actual.useSessions;
  return {
    ...actual,
    useSessions: Object.assign(
      (select: (state: ReturnType<typeof store.getState>) => unknown) => select(store.getState()),
      store,
    ),
  };
});

const base = (): Session => ({ ...demoSnapshot().sessions.find((s) => s.id === "d4")!, phase: "finished" });
const diff: FileDiff = {
  path: "src/a.ts",
  change: "update",
  everyMatch: false,
  added: 3,
  removed: 1,
  hidden: 0,
  lines: [
    { kind: "removed", text: "old", number: 1 },
    { kind: "added", text: "new", number: 1 },
  ],
} as FileDiff;

const handoff = (over: Partial<Handoff> = {}): Handoff => ({
  changed: [{ path: "src/a.ts", added: 3, removed: 1 }],
  changedCount: 1,
  added: 3,
  removed: 1,
  checks: [{ kind: "test", label: "bun run test", outcome: "failed", exitCode: 1 }],
  open: [{ source: "check", text: "bun run test" }],
  openCount: 1,
  replyRead: true,
  ...over,
});

const buttons = (html: string) => html.split("<button").length - 1;

afterEach(async () => {
  await applyLanguage("en-US");
});

describe("handoff gaps (#404)", () => {
  it("makes the files chip a button only with diffs to show and a way to show them", () => {
    const withDiffs = { ...base(), handoff: handoff({ diffs: [diff] }) };
    // files + open chips
    expect(buttons(renderToStaticMarkup(<HandoffBlock session={withDiffs} onDiff={() => {}} />))).toBe(2);
    expect(renderToStaticMarkup(<HandoffBlock session={withDiffs} onDiff={() => {}} />)).toContain(
      `title="${S.handoffShowChanges}"`,
    );
    // No onDiff, or no diffs (previews off): only the open chip is a button.
    expect(buttons(renderToStaticMarkup(<HandoffBlock session={withDiffs} />))).toBe(1);
    expect(
      buttons(renderToStaticMarkup(<HandoffBlock session={{ ...base(), handoff: handoff() }} onDiff={() => {}} />)),
    ).toBe(1);
    // The whole session's block never opens diffs and has no open chip.
    const whole = { ...base(), sessionHandoff: handoff({ diffs: [diff] }) };
    expect(buttons(renderToStaticMarkup(<HandoffBlock session={whole} whole onDiff={() => {}} />))).toBe(0);
  });

  it("titles the turn's diff page and counts its lines", () => {
    const html = renderToStaticMarkup(<TurnDiffPage handoff={handoff({ diffs: [diff] })} onBack={() => {}} />);
    expect(html).toContain("Changes in this turn");
    expect(html).toContain("1 file");
    expect(html).toContain("+3");
    expect(html).toContain("−1");
  });

  it("puts the open count after Done on a finished row only", () => {
    const now = Date.now() / 1000;
    const row = (session: Session) => {
      useSessions.setState((s) => ({
        snapshot: { ...demoSnapshot(), sessions: [session] },
        prefs: { ...s.prefs, buddies: false },
        lookedAt: {},
        autoAllow: {},
      }));
      return renderToStaticMarkup(<SessionsList />);
    };
    const done = { ...base(), phaseSince: now - 5, lastActive: now - 5, handoff: handoff() };
    const html = row(done);
    expect(html).toMatch(/Done<span class="s-open-mark">/);
    expect(html).toContain("1 open");
    expect(row({ ...done, phase: "idle" })).not.toContain("s-open-mark");
    expect(row({ ...done, handoff: handoff({ open: [], openCount: 0 }) })).not.toContain("s-open-mark");
  });

  it("counts files and open items in a language with a few-form", async () => {
    await applyLanguage("ru");
    expect([S.handoffFiles(1), S.handoffFiles(3), S.handoffFiles(5)]).toEqual(["1 файл", "3 файла", "5 файлов"]);
    expect(S.handoffOpen(2)).toBe("ещё 2");
  });
});
