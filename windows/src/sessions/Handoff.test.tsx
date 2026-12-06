// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import { awayLines, awayMark } from "./away";
import { activityText, openCount } from "./format";
import { HandoffBlock, InlineCode, OpenMark, openText } from "./Handoff";
import { presentedSnapshot } from "./presentation";
import { countItems } from "./SessionsStrip";
import { NoticeDetail } from "../island/NoticeDetail";
import { demoSnapshot } from "./demo";
import type { Handoff, Session } from "./types";

const base = (): Session => ({ ...demoSnapshot().sessions.find((s) => s.id === "d4")!, phase: "finished" });

const handoff = (over: Partial<Handoff> = {}): Handoff => ({
  changed: [
    { path: "src/a.ts", added: 3, removed: 1 },
    { path: "src/b.ts", added: 2, removed: 0 },
  ],
  changedCount: 2,
  added: 5,
  removed: 1,
  checks: [
    { kind: "typecheck", label: "bun run typecheck", outcome: "passed", exitCode: 0 },
    { kind: "test", label: "bun run test", outcome: "failed", exitCode: 1 },
  ],
  open: [
    { source: "check", text: "bun run test" },
    { source: "reply", text: "Deploy to staging" },
  ],
  openCount: 2,
  replyRead: true,
  ...over,
});

describe("handoff block (#404)", () => {
  it("shows the files, each check with its result and the open count", () => {
    const html = renderToStaticMarkup(<HandoffBlock session={{ ...base(), handoff: handoff() }} />);
    expect(html).toContain("Handoff");
    expect(html).toContain("2 files");
    expect(html).toContain("+5");
    expect(html).toContain("Typecheck");
    expect(html).toContain('aria-label="bun run typecheck passed"');
    expect(html).toContain('aria-label="bun run test failed"');
    expect(html).toContain("2 open");
    expect(html).not.toContain("Nothing checked");
  });

  it("says nothing was checked when no check ran", () => {
    const html = renderToStaticMarkup(
      <HandoffBlock session={{ ...base(), handoff: handoff({ checks: [], open: [], openCount: 0 }) }} />,
    );
    expect(html).toContain("Nothing checked");
    expect(html).not.toContain("open");
  });

  it("stays once the page is opened and the session turns idle", () => {
    const html = renderToStaticMarkup(<HandoffBlock session={{ ...base(), phase: "idle", handoff: handoff() }} />);
    expect(html).toContain("2 files");
  });

  it("is absent while the session works and when the turn left nothing", () => {
    expect(
      renderToStaticMarkup(<HandoffBlock session={{ ...base(), phase: "generating", handoff: handoff() }} />),
    ).toBe("");
    expect(renderToStaticMarkup(<HandoffBlock session={{ ...base(), handoff: undefined }} />)).toBe("");
  });

  it("names open items by kind with previews off", () => {
    const off = handoff({
      changed: [{ added: 3, removed: 1 }],
      checks: [{ kind: "test", outcome: "failed", exitCode: 1 }],
      open: [{ source: "check" }, { source: "task" }],
      replyRead: false,
    });
    expect(openText(off.open[0]!, off, 0)).toEqual({ text: "Tests failed", command: undefined });
    expect(openText(off.open[1]!, off, 1)).toEqual({ text: "A task not done yet" });
    const html = renderToStaticMarkup(<HandoffBlock session={{ ...base(), handoff: off }} />);
    expect(html).not.toContain("bun run");
    expect(html).toContain("Tests");
  });

  it("says a failed check's command with previews on", () => {
    const h = handoff();
    expect(openText(h.open[0]!, h, 0)).toEqual({ text: "Tests failed", command: "bun run test" });
    expect(openText(h.open[1]!, h, 1)).toEqual({ text: "Deploy to staging" });
  });

  it("shows the whole session's files and checks without the open chip", () => {
    const session = { ...base(), handoff: handoff(), sessionHandoff: handoff({ changedCount: 7 }) };
    const html = renderToStaticMarkup(<HandoffBlock session={session} whole />);
    expect(html).toContain("Whole session");
    expect(html).toContain("7 files");
    expect(html).not.toContain("2 open");
  });
});

describe("inline code in open items (#404)", () => {
  it("sets backtick spans in mono and leaves an odd backtick alone", () => {
    expect(renderToStaticMarkup(<InlineCode text="Fix `npm test` now" />)).toContain(
      '<code class="s-handoff-code is-mono">npm test</code>',
    );
    expect(renderToStaticMarkup(<InlineCode text="it`s fine" />)).toBe("it`s fine");
  });
});

describe("open mark (#404)", () => {
  it("counts only a finished session's open items", () => {
    expect(openCount({ ...base(), handoff: handoff() })).toBe(2);
    expect(openCount({ ...base(), phase: "idle", handoff: handoff() })).toBe(0);
    expect(openCount({ ...base(), handoff: handoff({ open: [], openCount: 0 }) })).toBe(0);
    expect(renderToStaticMarkup(<OpenMark session={{ ...base(), handoff: handoff() }} />)).toContain("2 open");
    expect(renderToStaticMarkup(<OpenMark session={{ ...base(), handoff: undefined }} />)).toBe("");
  });

  it("leaves a clean turn reading Done", () => {
    const session = { ...base(), handoff: handoff({ open: [], openCount: 0 }) };
    expect(activityText(session, "x").startsWith("Done")).toBe(true);
    expect(renderToStaticMarkup(<OpenMark session={session} />)).toBe("");
  });

  it("adds the open items to the strip's counts", () => {
    const snapshot = demoSnapshot();
    snapshot.sessions = snapshot.sessions.map((s) => (s.id === "d4" ? { ...s, handoff: handoff() } : s));
    const counts = presentedSnapshot({ snapshot, autoAllow: {} }).counts;
    expect(counts.open).toBe(2);
    expect(countItems(counts).at(-1)?.n).toBe(2);
    const hidden = demoSnapshot();
    hidden.sessions = hidden.sessions.map((s) =>
      s.id === "d4" ? { ...s, handoff: handoff(), quiet: { mode: "hide" as const, byFolder: false } } : s,
    );
    expect(presentedSnapshot({ snapshot: hidden, autoAllow: {} }).counts.open ?? 0).toBe(0);
    const clean = demoSnapshot();
    expect(presentedSnapshot({ snapshot: clean, autoAllow: {} }).counts.open ?? 0).toBe(0);
  });

  it("puts the open count on a tile whose turn stopped on an error", () => {
    const now = Date.now() / 1000;
    const before = { ...base(), phase: "generating" as const, phaseSince: now - 600 };
    const mark = awayMark([before], now - 300);
    const after = { ...base(), handoff: handoff(), failedAt: now - 10, phaseSince: now - 10, lastActive: now - 10 };
    const line = awayLines(mark, [after])[0];
    expect(line?.outcome).toBe("error");
    expect(line?.open).toBe(2);
  });

  it("draws the notice's open count in its own colour", () => {
    const html = renderToStaticMarkup(
      <NoticeDetail notice={{ detail: "Done after 4m · 2 open", accent: { text: "2 open", color: "#FFC747" } }} />,
    );
    expect(html).toBe('Done after 4m · <span style="color:#FFC747;font-weight:600">2 open</span>');
    expect(renderToStaticMarkup(<NoticeDetail notice={{ detail: "Done after 4m" }} />)).toBe("Done after 4m");
  });

  it("keeps the open count on the away tile once the session went idle", () => {
    const now = Date.now() / 1000;
    const before = { ...base(), phase: "generating" as const, phaseSince: now - 600 };
    const mark = awayMark([before], now - 300);
    const after = { ...base(), phase: "idle" as const, handoff: handoff(), phaseSince: now - 10, lastActive: now - 10 };
    expect(awayLines(mark, [after])[0]?.open).toBe(2);
  });

  it("puts the open count on the away card's finished tile", () => {
    const now = Date.now() / 1000;
    const before = { ...base(), phase: "generating" as const, phaseSince: now - 600 };
    const mark = awayMark([before], now - 300);
    const after = { ...base(), handoff: handoff(), phaseSince: now - 10, lastActive: now - 10 };
    expect(awayLines(mark, [after])[0]?.open).toBe(2);
  });
});
