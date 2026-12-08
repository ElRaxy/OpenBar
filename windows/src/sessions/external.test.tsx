// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

/// <reference types="node" />

import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, expect, it, vi } from "vitest";
import { DEFAULT_SESSION_PREFS } from "../shared/prefs";
import { demoExternal, demoSnapshot } from "./demo";
import {
  age,
  arrivals,
  byline,
  choiceLabel,
  countdown,
  heading,
  orderExternal,
  placeExternal,
  useExternal,
  type ExternalItem,
} from "./external";
import { externalAttracts, externalSound, isFresh } from "./externalAttention";
import { ExternalRow } from "./ExternalRows";
import { SessionsList } from "./SessionsList";
import { useSessions } from "./store";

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
vi.mock("./external", async (importOriginal) => {
  const actual = await importOriginal<typeof import("./external")>();
  const store = actual.useExternal;
  return {
    ...actual,
    useExternal: Object.assign(
      (select: (state: ReturnType<typeof store.getState>) => unknown) => select(store.getState()),
      store,
    ),
  };
});

const T = 1_800_000_000;
const notice = (over: Partial<ExternalItem> = {}): ExternalItem => ({
  id: "n1",
  kind: "notice",
  source: "CI",
  text: "Deploy done",
  private: false,
  level: "info",
  options: [],
  yesNo: false,
  at: T,
  ...over,
});
const question = (over: Partial<ExternalItem> = {}): ExternalItem =>
  notice({
    id: "q1",
    kind: "question",
    text: "Ship it?",
    options: ["yes", "no"],
    yesNo: true,
    deadline: T + 300,
    ...over,
  });

beforeEach(() => {
  useExternal.setState({ items: [] });
  useSessions.setState((s) => ({
    snapshot: { ...demoSnapshot(), sessions: [] },
    prefs: { ...s.prefs, grouping: "none" },
  }));
});

it("names a row by its title or source, and only its source with previews off", () => {
  expect(heading(notice())).toBe("CI");
  expect(heading(notice({ title: "Deploy" }))).toBe("Deploy");
  expect(byline(notice({ title: "Deploy" }))).toBe("CI");
  expect(byline(notice({ title: "CI" }))).toBeNull();
  expect(heading(notice({ private: true, text: "" }))).toBe("Notice from CI");
  expect(heading(question({ private: true, text: "" }))).toBe("Question from CI");
  expect(byline(notice({ private: true }))).toBeNull();
});

it("tells the age of a notice and the time a question has left", () => {
  expect(age(T, T + 30)).toBe("now");
  expect(age(T, T + 125)).toBe("2m");
  expect(age(T, T + 7300)).toBe("2h");
  expect(countdown(T + 300, T)).toBe("5:00");
  expect(countdown(T + 300, T + 241.2)).toBe("0:59");
  expect(countdown(T + 3723, T)).toBe("1:02:03");
  expect(countdown(T, T + 9)).toBe("0:00");
});

it("puts questions first, then notices newest first, and files them under their project", () => {
  const items = [
    notice({ id: "old", at: T - 50 }),
    question({ id: "q2", at: T - 5 }),
    notice({ id: "new", at: T, projectName: "shop", project: "/w/shop" }),
    question({ id: "q1", at: T - 10, projectName: "shop", project: "/w/shop" }),
  ];
  expect(orderExternal(items).map((i) => i.id)).toEqual(["q1", "q2", "new", "old"]);
  const flat = placeExternal(items, "none", ["project::shop"]);
  expect(flat.top.map((i) => i.id)).toEqual(["q1", "q2", "new", "old"]);
  const grouped = placeExternal(items, "project", ["project::shop"]);
  expect(grouped.top.map((i) => i.id)).toEqual(["q2", "old"]);
  expect(grouped.inGroup.get("project::shop")?.map((i) => i.id)).toEqual(["q1", "new"]);
  // A project with no sessions showing stays on top.
  expect(placeExternal(items, "project", []).top).toHaveLength(4);
  expect(placeExternal(items, "agent", ["project::shop"]).top).toHaveLength(4);
});

it("announces only what is new and fresh", () => {
  const a = notice({ id: "a" });
  const b = notice({ id: "b" });
  expect(arrivals([a], [a, b])).toEqual([b]);
  expect(arrivals([a, b], [a])).toEqual([]);
  expect(isFresh(a, T + 3)).toBe(true);
  expect(isFresh(a, T + 60)).toBe(false);
});

it("sounds like a finished turn or a question, and keeps quiet when muted or in quiet hours", () => {
  const prefs = { ...DEFAULT_SESSION_PREFS, soundFinished: "chime", soundQuestion: "", soundVolume: 80 };
  const at = new Date(2026, 11, 7, 12, 0);
  expect(externalSound(notice(), prefs, at, null, false)).toBe("chime");
  expect(externalSound(question(), prefs, at, null, false)).toBe("");
  expect(externalSound(notice(), prefs, at, null, true)).toBeNull();
  expect(externalSound(notice(), { ...prefs, soundFinished: "none" }, at, null, false)).toBeNull();
  expect(externalSound(notice(), { ...prefs, soundVolume: 0 }, at, null, false)).toBeNull();
  expect(externalSound(notice(), { ...prefs, soundMutedUntil: at.getTime() / 1000 + 60 }, at, null, false)).toBeNull();
  expect(externalSound(notice({ quiet: { mode: "mute", byFolder: true } }), prefs, at, null, false)).toBeNull();
  const night = {
    ...prefs,
    quietHours: true,
    quietFrom: "11:00",
    quietTo: "13:00",
    quietDays: [0, 1, 2, 3, 4, 5, 6],
    quietAsksThrough: true,
  };
  expect(externalSound(question(), night, at, null, false)).toBeNull();
  expect(externalAttracts(question(), night, at, null)).toBe(false);
  expect(externalAttracts(question(), prefs, at, null)).toBe(true);
});

it("shows a question's choices, No before Yes, in the person's words", () => {
  const html = renderToStaticMarkup(<ExternalRow item={question({ projectName: "shop" })} now={T + 1} />);
  expect(html).toContain("is-waiting");
  expect(html.indexOf("is-deny")).toBeLessThan(html.indexOf("is-allow"));
  expect(html).toContain(">No<");
  expect(html).toContain(">Yes<");
  expect(html).toContain("4:59");
  expect(html).toContain("shop");
  expect(choiceLabel(question(), "no")).toBe("No");
  expect(choiceLabel(question({ yesNo: false, options: ["no", "later"] }), "no")).toBe("no");
  const plain = renderToStaticMarkup(
    <ExternalRow item={question({ options: ["staging", "prod"], yesNo: false })} now={T} />,
  );
  expect(plain.match(/is-plain/g)).toHaveLength(2);
  expect(
    renderToStaticMarkup(<ExternalRow item={question({ projectName: "shop" })} now={T} inProject />),
  ).not.toContain("s-tag");
});

it("renders the text as text, never as markup", () => {
  const html = renderToStaticMarkup(
    <ExternalRow item={notice({ text: "<b>x</b><script>alert(1)</script>" })} now={T} />,
  );
  expect(html).not.toContain("<script>");
  expect(html).toContain("&lt;script&gt;");
});

it("hides the text with previews off and marks a muted folder", () => {
  const html = renderToStaticMarkup(
    <ExternalRow item={notice({ private: true, text: "", quiet: { mode: "mute", byFolder: true } })} now={T} />,
  );
  expect(html).toContain("Notice from CI");
  expect(html).not.toContain("s-ext-text");
  expect(html).toContain("s-quiet-mark");
});

it("lists notices even with no session running", () => {
  useExternal.setState({ items: demoExternal() });
  const html = renderToStaticMarkup(<SessionsList />);
  expect(html).toContain("s-ext");
  expect(html).not.toContain("n-empty");
  useExternal.setState({ items: [] });
  expect(renderToStaticMarkup(<SessionsList />)).toContain("n-empty");
});

it("counts waiting questions in the closed island, not muted ones", async () => {
  const { waitingQuestions, withQuestions } = await import("./external");
  const counts = { working: 1, workingCodex: 0, waiting: 2, finished: 0 };
  const items = [question(), question({ id: "q2", quiet: { mode: "mute", byFolder: true } }), notice()];
  expect(waitingQuestions(items)).toBe(1);
  expect(withQuestions(counts, 1).waiting).toBe(3);
  expect(withQuestions(counts, 0)).toBe(counts);
});
