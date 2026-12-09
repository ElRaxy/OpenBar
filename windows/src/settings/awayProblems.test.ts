import { describe, expect, it } from "vitest";
import { problemText } from "./AwayChannels";

describe("away channel problems", () => {
  it("puts each code from the app into words, and passes anything else on", () => {
    expect(problemText("discord", "incomplete")).toContain("https://");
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
});
