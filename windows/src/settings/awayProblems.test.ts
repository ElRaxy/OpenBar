import { describe, expect, it } from "vitest";
import { problemText } from "./AwayChannels";
import { problemText as botProblem } from "./BotChannel";

describe("away channel problems", () => {
  it("puts each code from the app into words, and passes anything else on", () => {
    expect(problemText("discord", "incomplete")).toContain("credential store");
    expect(problemText("discord", "incomplete")).toContain("Discord bot above");
    expect(problemText("discord", "failed")).toContain("Discord");
    expect(problemText("discord", "failed")).toContain("didn't go through");
    expect(problemText("discord", "storeFailed")).toContain("credential store");
    expect(problemText("discord", "noKeyring")).toContain("KWallet");
    // A save that failed for a reason the app put in words itself.
    expect(problemText("discord", "Notifications away from the computer aren’t available here.")).toBe(
      "Notifications away from the computer aren’t available here.",
    );
  });

  it("never shows a send failure for a channel that only lacks its address", () => {
    expect(problemText("discord", "incomplete")).not.toContain("didn't go through");
    expect(problemText("discord", "storeFailed")).not.toContain("didn't go through");
  });

  it("words the bot's own problems, a token the store can't give back and a blocked chat among them", () => {
    expect(botProblem("tokenUnreadable")).toContain("credential store");
    expect(botProblem("blocked")).toContain("blocked");
    expect(botProblem("offline")).not.toBe(botProblem("blocked"));
  });
});

describe("bot problems (#497)", () => {
  const codes = [
    "invalidToken",
    "credentialFailed",
    "tokenUnreadable",
    "offline",
    "conflict",
    "revoked",
    "blocked",
    "codeExpired",
    "tooManyTries",
    "intentOff",
    "missingAccess",
    "sharedChannel",
  ];

  it("says too many tries only for too many tries, and names a code it doesn't know", () => {
    const tooMany = botProblem("tooManyTries");
    expect(tooMany).toContain("Too many wrong codes");
    for (const code of codes.filter((c) => c !== "tooManyTries")) {
      expect(botProblem(code), code).not.toBe(tooMany);
      expect(botProblem(code, "discord"), code).not.toBe(tooMany);
    }
    expect(botProblem("somethingNew")).toContain("(somethingNew)");
    expect(botProblem("somethingNew", "discord")).not.toContain("Too many");
  });

  it("gives every code its own line on either channel", () => {
    for (const channel of ["telegram", "discord"] as const) {
      const lines = codes.map((code) => botProblem(code, channel));
      expect(new Set(lines).size, channel).toBe(codes.length);
    }
  });

  it("tells Discord's setup problems in plain words", () => {
    expect(botProblem("intentOff", "discord")).toContain("Message Content Intent");
    expect(botProblem("intentOff", "discord")).toContain("Developer Portal");
    expect(botProblem("missingAccess", "discord")).toContain("Add to server");
    expect(botProblem("sharedChannel", "discord")).toContain("Another computer");
  });

  it("speaks of Discord, not Telegram or BotFather, where the two differ", () => {
    for (const code of ["invalidToken", "offline", "revoked", "blocked"]) {
      const line = botProblem(code, "discord");
      expect(line, code).not.toMatch(/Telegram|BotFather/);
      expect(botProblem(code, "telegram"), code).not.toBe(line);
    }
    expect(botProblem("offline", "discord")).toContain("Discord");
    expect(botProblem("invalidToken", "discord")).toContain("Developer Portal");
    // The rest say the same on both.
    expect(botProblem("codeExpired", "discord")).toBe(botProblem("codeExpired"));
    expect(botProblem("tokenUnreadable", "discord")).toBe(botProblem("tokenUnreadable"));
  });
});
