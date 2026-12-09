import { describe, expect, it } from "vitest";
import { t } from "../i18n";
import { searchSettings } from "./search";

const pages = [{ id: "content" as const, label: "Content" }];

describe("settings search", () => {
  it("finds Notifications away from the computer by Telegram, BotFather, Discord and webhook", () => {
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
