// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { readFileSync, readdirSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { describe, expect, it } from "vitest";
import { resolve } from "../shared/prefs";
import { applyIslandStyle } from "./islandStyle";

const src = join(__dirname, "..");
const read = (path: string) => readFileSync(join(src, path), "utf8");
const stripComments = (css: string) => css.replace(/\/\*[\s\S]*?\*\//g, "");

function cssFiles(dir: string): string[] {
  return readdirSync(dir).flatMap((name) => {
    const path = join(dir, name);
    if (statSync(path).isDirectory()) return cssFiles(path);
    return name.endsWith(".css") ? [path] : [];
  });
}

/** The classes island-style.css dresses in glass. */
function dressedClasses(): string[] {
  const css = stripComments(read("shared/island-style.css"));
  const names = new Set<string>();
  for (const block of css.matchAll(/:where\(([^{]*?)\)\s*(?::hover\s*)?\{/g)) {
    // Simple items only: a descendant item names an ancestor, not a dressed class.
    for (const item of block[1].split(",").map((part) => part.trim())) {
      const first = /^\.([a-z][\w-]*)/.exec(item);
      if (first && !/\s/.test(item)) names.add(first[1]);
    }
  }
  return [...names];
}

describe("island style preference", () => {
  it("defaults to Glass and keeps Classic", () => {
    expect(resolve({}).island.sectionTileStyle).toBe("glass");
    expect(resolve({ island: { sectionTileStyle: "classic" } }).island.sectionTileStyle).toBe("classic");
  });

  it("reads an unknown or mistyped style as the default", () => {
    expect(resolve({ island: { sectionTileStyle: "liquid" as never } }).island.sectionTileStyle).toBe("glass");
    expect(resolve({ island: { sectionTileStyle: 1 as never } }).island.sectionTileStyle).toBe("glass");
    expect(resolve({ island: { sectionTileStyle: null as never } }).island.sectionTileStyle).toBe("glass");
  });

  it("shows names and shortcuts only when switched on", () => {
    expect(resolve({}).island.showSectionTileLabels).toBe(false);
    expect(resolve({ island: { showSectionTileLabels: true } }).island.showSectionTileLabels).toBe(true);
    expect(resolve({ island: { showSectionTileLabels: "yes" as never } }).island.showSectionTileLabels).toBe(false);
  });

  it("puts the style on the document so the whole island follows it", () => {
    const root = { dataset: {} as DOMStringMap } as HTMLElement;
    applyIslandStyle("classic", root);
    expect(root.dataset.islandStyle).toBe("classic");
    applyIslandStyle("glass", root);
    expect(root.dataset.islandStyle).toBe("glass");
  });
});

describe("island style sheet", () => {
  it("is loaded wherever the card colors are", () => {
    expect(read("shared/panel-colors.css")).toContain('@import "./island-style.css";');
  });

  it("carries no specificity, so a component's own state shadow always wins", () => {
    const css = stripComments(read("shared/island-style.css"));
    for (const rule of css.matchAll(/([^{}]+)\{[^{}]*\}/g)) {
      const selector = rule[1].trim();
      if (selector.startsWith(":root") || selector.startsWith("[data-island-style")) continue;
      // The whole selector is one :where(...), with nothing outside it.
      expect(selector, selector).toMatch(/^:where\([\s\S]*\)$/);
      let depth = 0;
      for (const [index, char] of [...selector].entries()) {
        if (char === "(") depth++;
        if (char === ")") depth--;
        if (depth === 0 && index > ":where".length) expect(index, selector).toBe(selector.length - 1);
      }
    }
  });

  it("draws no sheen a component fill would hide", () => {
    expect(stripComments(read("shared/island-style.css"))).not.toMatch(/background(-image)?\s*:/);
  });

  it("is empty in Classic: every glass token has a no-op default", () => {
    const css = stripComments(read("shared/island-style.css"));
    const root = /:root\s*\{([^}]*)\}/.exec(css)?.[1] ?? "";
    for (const token of ["--n-glass", "--n-glass-hover", "--n-glass-inner", "--n-glass-inner-hover"]) {
      expect(root).toMatch(new RegExp(`${token}:\\s*0 0 #0000;`));
    }
  });

  // A component shadow on a dressed class replaces the glass, which carries no
  // specificity; listing a glass token first keeps the rim beside its state ring.
  it("keeps the glass under every component shadow on a dressed surface", () => {
    const dressed = dressedClasses();
    expect(dressed).toContain("s-row");
    const misses: string[] = [];
    for (const file of cssFiles(src)) {
      const name = relative(src, file);
      if (name === "shared/island-style.css" || name.startsWith("settings/")) continue;
      const css = stripComments(readFileSync(file, "utf8"));
      for (const rule of css.matchAll(/([^{}]+)\{([^{}]*)\}/g)) {
        const selector = rule[1].trim();
        const shadow = /box-shadow\s*:([^;]*)/.exec(rule[2])?.[1];
        if (!shadow || /none/.test(shadow) || /::?(before|after)/.test(selector)) continue;
        const last = selector.split(",").map((part) => part.trim().split(/\s+/).at(-1) ?? "");
        if (!last.some((part) => dressed.some((cls) => new RegExp(`\\.${cls}(?![\\w-])`).test(part)))) continue;
        if (!/var\(--n-glass/.test(shadow)) misses.push(`${name}: ${selector}`);
      }
    }
    expect(misses).toEqual([]);
  });
});
