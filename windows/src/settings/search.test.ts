// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Openbar contributors

import { describe, expect, it } from "vitest";
import { t } from "../i18n";
import { searchSettings, type SettingsPageId } from "./search";
import { T } from "./strings";

const pages: { id: SettingsPageId; label: string }[] = [
  { id: "layout", label: T.nav.layout },
  { id: "content", label: T.nav.content },
];

const titles = (query: string) => searchSettings(query, pages).map((result) => `${result.page}: ${result.title}`);

describe("settings search: island style", () => {
  it("finds the island style by its name and by either style", () => {
    for (const query of ["island style", "glass", "classic"]) {
      expect(titles(query)[0]).toBe(`layout: ${T.layout.sectionTileStyle}`);
    }
  });

  it("finds the style by what its caption says it covers", () => {
    expect(titles("cards and buttons")).toContain(`layout: ${T.layout.sectionTileStyle}`);
  });

  it("finds the section names switch on the Layout page, next to the style", () => {
    expect(titles("section names")).toEqual([`layout: ${T.content.showSectionTileLabels}`]);
    expect(titles("glass")).toContain(`layout: ${T.content.showSectionTileLabels}`);
  });

  it("points a result at the title it reveals", () => {
    const [result] = searchSettings("island style", pages);
    expect(result).toMatchObject({ page: "layout", target: T.layout.sectionTileStyle });
  });
});

describe("settings search: notifications away from the computer", () => {
  it("finds the section by Telegram, BotFather, Discord, webhook and phone", () => {
    const title = t("windows.settings.sessions.phoneTitle");
    for (const query of ["Telegram", "botfather", "Discord", "webhook", "phone"]) {
      const hit = searchSettings(query, pages).find((r) => r.title === title);
      expect(hit, query).toBeDefined();
      expect(hit?.page, query).toBe("content");
      // It opens the Sessions part of Content and lands on the section's own title.
      expect(hit?.target, query).toBe(title);
      expect(hit?.expander, query).toBe(t("module.sessions"));
    }
  });
});
