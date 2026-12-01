// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
import { describe, expect, it } from "vitest";
import { wrappedLines } from "./wrapText";

// Every character is 10 px wide; a space too.
const ctx = { measureText: (text: string) => ({ width: text.length * 10 }) as TextMetrics };

describe("wrappedLines", () => {
  it("keeps text that fits on one line", () => {
    expect(wrappedLines(ctx, "Canal St.", 200, 2)).toBe(1);
    expect(wrappedLines(ctx, "", 200, 2)).toBe(1);
  });

  it("breaks at spaces", () => {
    // "aaaa bbbb" is 90 px; at 60 px it takes two lines.
    expect(wrappedLines(ctx, "aaaa bbbb", 60, 3)).toBe(2);
    expect(wrappedLines(ctx, "aa bb cc dd", 50, 4)).toBe(2);
  });

  it("stops counting at the line cap", () => {
    expect(wrappedLines(ctx, "a b c d e f g h", 10, 2)).toBe(2);
  });

  it("breaks a word wider than the line anywhere", () => {
    expect(wrappedLines(ctx, "abcdefghij", 40, 5)).toBe(3);
    expect(wrappedLines(ctx, "ab abcdefghij", 40, 5)).toBe(4);
  });
});
