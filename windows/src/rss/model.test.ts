// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

import { describe, expect, it } from "vitest";
import { visibleModules } from "../island/modules";
import { DEFAULT_SETTINGS, sectionEnabled } from "../island/settings";
import { demoFeeds, demoItems } from "./demo";
import { ago, displayName, iconUrl, timeline, unread } from "./model";

describe("RSS page", () => {
  const now = Date.UTC(2026, 10, 28, 12);
  const feeds = demoFeeds();
  const items = demoItems(now);

  it("lists every feed's posts newest first, or one feed's", () => {
    const all = timeline(items, feeds);
    expect(all.map((i) => i.date)).toEqual([...all.map((i) => i.date)].sort((a, b) => b - a));
    expect(timeline(items, feeds, "b").every((i) => i.feed === "b")).toBe(true);
    expect(timeline(items, feeds.slice(0, 2)).some((i) => i.feed === "c")).toBe(false);
  });

  it("counts what is not read yet", () => {
    expect(unread(items, [items[0]!.id]).map((i) => i.id)).not.toContain(items[0]!.id);
    expect(unread(items, []).length).toBe(items.length);
  });

  it("names a feed by the person's name, its title, or its host", () => {
    expect(displayName(feeds[1])).toBe("Morning news");
    expect(displayName(feeds[0])).toBe("Example Engineering");
    expect(displayName({ ...feeds[0]!, title: "", name: " " })).toBe("blog.example.com");
    expect(iconUrl({ ...feeds[0]!, icon: undefined })).toBe("https://blog.example.com/favicon.ico");
  });

  it("says how long ago in the island's language", () => {
    expect(ago(now - 5 * 60_000, now, "en-US")).toBe("5 min. ago");
    expect(ago(now - 3 * 3_600_000, now, "en-US")).toBe("3 hr. ago");
    expect(ago(now - 2 * 86_400_000, now, "en-US")).toBe("2 days ago");
    expect(ago(now - 86_400_000, now, "en-US")).toBe("yesterday");
    expect(ago(now - 5 * 60_000, now, "de")).toBe("vor 5 Min.");
    expect(ago(now + 2 * 3_600_000, now, "en-US")).toBe("now");
  });

  it("is off until turned on, then takes its place among the sections", () => {
    expect(sectionEnabled(DEFAULT_SETTINGS, "rss")).toBe(false);
    const on = { ...DEFAULT_SETTINGS, sections: { ...DEFAULT_SETTINGS.sections, rss: true } };
    expect(sectionEnabled(on, "rss")).toBe(true);
    expect(visibleModules([], [], (id) => sectionEnabled(on, id))).toContain("rss");
    expect(visibleModules([], [], (id) => sectionEnabled(DEFAULT_SETTINGS, id))).not.toContain("rss");
  });
});
