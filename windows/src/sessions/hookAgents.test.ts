// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import { describe, expect, it } from "vitest";
import { CLASSIC, characterOf, FAVOURED_SHELL } from "./clawd/costume";
import { basePose, clippedPixels, color, letters } from "./clawd/sprite";
import { approvalNote } from "../settings/hooks";
import {
  ANTIGRAVITY_TINT,
  HERMES_TINT,
  CLAUDE_TINT,
  GEMINI_TINT,
  GROK_TINT,
  OPENCODE_TINT,
  providerTint,
  QWEN_TINT,
  DROID_TINT,
  CLINE_TINT,
  KIMI_TINT,
  KIRO_TINT,
  OPENCLAW_TINT,
  AMP_TINT,
  DEEPSEEK_TINT,
  CODEBUDDY_TINT,
  COMMANDCODE_TINT,
  MINIMAX_TINT,
  OHMYPI_TINT,
  MIMO_TINT,
  QODER_TINT,
  KILO_TINT,
  TRAE_TINT,
  GOOSE_TINT,
  AIDER_TINT,
  ZCODE_TINT,
} from "./format";
import { MARK_SCALE, markOf } from "./glyphs";
import { countItems, stripAgents } from "./SessionsStrip";
import { S } from "./strings";
import {
  HOOK_AGENTS,
  isHookAgent,
  NEVER_ANSWERED,
  PROVIDER_NAMES,
  PROVIDERS,
  SHORT_NAMES,
  workingOf,
  type Counts,
} from "./types";

const counts = (working: number, others: Partial<Counts> = {}): Counts => ({
  working,
  workingCodex: 0,
  waiting: 0,
  finished: 0,
  ...others,
});

describe("Gemini CLI, Copilot CLI, OpenCode and Cursor in Sessions", () => {
  it("counts each agent's work apart, Claude's being what no other claims", () => {
    const c = counts(4, { workingGemini: 1, workingOpencode: 2 });
    expect(PROVIDERS.map((p) => workingOf(c, p))).toEqual([
      1, 0, 1, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    ]);
    expect(workingOf(counts(1, { workingCursor: 5 }), "cursor")).toBe(1);
    expect(workingOf(counts(-1, { workingGemini: -3 }), "gemini")).toBe(0);
  });

  it("gives each agent its own count in its color, and stacks the first two marks", () => {
    const c = counts(3, { workingGemini: 1, workingOpencode: 1 });
    expect(countItems(c).map((i) => i.tint)).toEqual([CLAUDE_TINT, GEMINI_TINT, OPENCODE_TINT]);
    expect(stripAgents(c)).toEqual(["claude", "gemini"]);
    expect(stripAgents(counts(1, { workingCursor: 1 }))).toEqual(["cursor"]);
  });

  it("draws every agent as itself", () => {
    expect(new Set(PROVIDERS.map(characterOf)).size).toBe(PROVIDERS.length);
    // TRAE CLI wears Trae's mark and color: one pair for both (#317).
    expect(new Set(PROVIDERS.map(markOf)).size).toBe(PROVIDERS.length - 1);
    expect(new Set(PROVIDERS.map(providerTint)).size).toBe(PROVIDERS.length - 1);
    for (const p of PROVIDERS) {
      expect(MARK_SCALE[p]).toBeGreaterThan(1);
      expect(FAVOURED_SHELL[characterOf(p)]).toBeTruthy();
    }
    expect(characterOf("claude")).toBe("clawd");
    expect(characterOf("unknown")).toBe("clawd");
  });

  it("sends the person to the agent for what the island can't answer", () => {
    expect(HOOK_AGENTS.every(isHookAgent) && !isHookAgent("codex")).toBe(true);
    expect(S.answerIn("gemini")).toBe("Answer this one in Gemini CLI.");
    expect(S.answerIn("copilot")).toBe("Answer this one in Copilot CLI.");
    expect(S.answerIn("codex")).toBe(S.answerInTerminal);
    // An agent whose own releases take no answer from outside says so plainly (#417).
    expect(S.answerIn("cursor")).toBe("Only Cursor can answer this.");
    expect([...NEVER_ANSWERED].sort()).toEqual(["amp", "antigravity", "cursor", "devin", "pi", "trae", "vibe"]);
    expect(NEVER_ANSWERED.every(isHookAgent)).toBe(true);
    expect(S.replyPlaceholderFor("copilot")).toBe("Reply to Copilot CLI…");
    expect(S.replyPlaceholderFor("codex")).toBe(S.replyPlaceholderCodex);
    expect(S.replyIn("cursor")).toBe("Reply in Cursor");
    expect(S.previewsOffFor("claude")).toBe(S.previewsOff);
    expect(S.previewsOffFor("codex")).toBe(S.previewsOffCodex);
    expect(S.previewsOffFor("gemini")).toBe("Turn on previews in Settings to see what Gemini CLI wrote.");
    expect(S.previewsOffFor("cursor")).not.toContain("Claude");
    // Under a question's card: the agent the answer goes to.
    expect(S.questionHintFor("claude")).toBe(S.questionHint);
    expect(S.questionHintFor("codex")).toBe(S.codexQuestionHint);
    expect(S.questionHintFor("hermes")).toBe(
      "Your answer goes straight to Hermes. Enter sends what you wrote, and Ctrl+N skips the question.",
    );
  });
});

describe("Pi, Mistral Vibe and Devin CLI in Sessions (#220)", () => {
  it("counts, names and draws each of the three as itself", () => {
    const c = counts(5, { workingPi: 1, workingVibe: 2, workingDevin: 1 });
    expect(["pi", "vibe", "devin"].map((p) => workingOf(c, p as never))).toEqual([1, 2, 1]);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.slice(4, 7)).toEqual(["pi", "vibe", "devin"]);
    expect(stripAgents(counts(2, { workingVibe: 1, workingDevin: 1 }))).toEqual(["vibe", "devin"]);
    expect(characterOf("pi")).toBe("pi");
    expect(characterOf("devin")).toBe("devin");
  });

  it("says where each one's requests and replies go", () => {
    expect(S.answerIn("pi")).toBe("Only Pi can answer this.");
    expect(S.answerIn("vibe")).toBe("Only Mistral Vibe can answer this.");
    expect(S.answerIn("devin")).toBe("Only Devin CLI can answer this.");
    expect(S.replyPlaceholderFor("vibe")).toBe("Reply to Mistral Vibe…");
  });
});

describe("Google Antigravity in Sessions (#247)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingAntigravity: 2 });
    expect(workingOf(c, "antigravity")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-23)).toBe("antigravity");
    expect(PROVIDER_NAMES.antigravity).toBe("Google Antigravity");
    expect(SHORT_NAMES.antigravity).toBe("Antigravity");
    expect(stripAgents(counts(2, { workingAntigravity: 1, workingDevin: 1 }))).toEqual(["devin", "antigravity"]);
    expect(characterOf("antigravity")).toBe("antigravity");
    expect(providerTint("antigravity")).toBe(ANTIGRAVITY_TINT);
  });

  it("sends its requests and replies to Antigravity", () => {
    expect(S.answerIn("antigravity")).toBe("Only Google Antigravity can answer this.");
    expect(S.replyIn("antigravity")).toBe("Reply in Google Antigravity");
  });
});

describe("Grok CLI in Sessions (#243)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingGrok: 2 });
    expect(workingOf(c, "grok")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS).toContain("grok");
    expect(isHookAgent("grok")).toBe(true);
    expect(PROVIDER_NAMES.grok).toBe("Grok CLI");
    expect(SHORT_NAMES.grok).toBe("Grok");
    expect(stripAgents(counts(2, { workingAntigravity: 1, workingGrok: 1 }))).toEqual(["antigravity", "grok"]);
    expect(characterOf("grok")).toBe("grok");
    expect(FAVOURED_SHELL.grok).toBe("moss");
    expect(providerTint("grok")).toBe(GROK_TINT);
    expect(MARK_SCALE.grok).toBe(1.15);
    expect(markOf("grok")).not.toBe(markOf("claude"));
  });

  it("sends what the island can't answer to Grok CLI", () => {
    expect(S.answerIn("grok")).toBe("Answer this one in Grok CLI.");
    expect(S.replyPlaceholderFor("grok")).toBe("Reply to Grok CLI…");
  });
});

describe("ZCode in Sessions (#245)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingZcode: 2 });
    expect(workingOf(c, "zcode")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-21)).toBe("zcode");
    expect(PROVIDERS.at(-21)).toBe("zcode");
    expect(isHookAgent("zcode")).toBe(true);
    expect(PROVIDER_NAMES.zcode).toBe("ZCode");
    expect(SHORT_NAMES.zcode).toBe("ZCode");
    expect(stripAgents(counts(2, { workingGrok: 1, workingZcode: 1 }))).toEqual(["grok", "zcode"]);
    expect(characterOf("zcode")).toBe("zcode");
    expect(FAVOURED_SHELL.zcode).toBe("rose");
    expect(providerTint("zcode")).toBe(ZCODE_TINT);
    expect(MARK_SCALE.zcode).toBe(1.1);
    expect(markOf("zcode")).not.toBe(markOf("grok"));
  });

  it("sends what the island can't answer to ZCode", () => {
    expect(S.answerIn("zcode")).toBe("Answer this one in ZCode.");
    expect(S.replyPlaceholderFor("zcode")).toBe("Reply to ZCode…");
  });
});

describe("Hermes in Sessions (#244)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingHermes: 2 });
    expect(workingOf(c, "hermes")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-20)).toBe("hermes");
    expect(PROVIDERS.at(-20)).toBe("hermes");
    expect(isHookAgent("hermes")).toBe(true);
    expect(PROVIDER_NAMES.hermes).toBe("Hermes");
    expect(SHORT_NAMES.hermes).toBe("Hermes");
    expect(stripAgents(counts(2, { workingZcode: 1, workingHermes: 1 }))).toEqual(["zcode", "hermes"]);
    expect(characterOf("hermes")).toBe("hermes");
    expect(FAVOURED_SHELL.hermes).toBe("amber");
    expect(providerTint("hermes")).toBe(HERMES_TINT);
    expect(markOf("hermes")).not.toBe(markOf("zcode"));
  });

  it("sends what the island can't answer to Hermes", () => {
    expect(S.answerIn("hermes")).toBe("Answer this one in Hermes.");
    expect(S.replyPlaceholderFor("hermes")).toBe("Reply to Hermes…");
  });
});

describe("Qwen Code in Sessions (#239)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingQwen: 2 });
    expect(workingOf(c, "qwen")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-19)).toBe("qwen");
    expect(PROVIDERS.at(-19)).toBe("qwen");
    expect(isHookAgent("qwen")).toBe(true);
    expect(PROVIDER_NAMES.qwen).toBe("Qwen Code");
    expect(SHORT_NAMES.qwen).toBe("Qwen");
    expect(stripAgents(counts(2, { workingHermes: 1, workingQwen: 1 }))).toEqual(["hermes", "qwen"]);
    expect(characterOf("qwen")).toBe("qwen");
    expect(FAVOURED_SHELL.qwen).toBe("iris");
    expect(providerTint("qwen")).toBe(QWEN_TINT);
    expect(markOf("qwen")).not.toBe(markOf("hermes"));
    expect(MARK_SCALE.qwen).toBe(1.1);
  });

  it("sends what the island can't answer to Qwen Code", () => {
    expect(S.answerIn("qwen")).toBe("Answer this one in Qwen Code.");
    expect(S.replyPlaceholderFor("qwen")).toBe("Reply to Qwen Code…");
  });
});

describe("Factory Droid in Sessions (#242)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingDroid: 2 });
    expect(workingOf(c, "droid")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-18)).toBe("droid");
    expect(PROVIDERS.at(-18)).toBe("droid");
    expect(isHookAgent("droid")).toBe(true);
    expect(PROVIDER_NAMES.droid).toBe("Factory Droid");
    expect(SHORT_NAMES.droid).toBe("Droid");
    expect(stripAgents(counts(2, { workingQwen: 1, workingDroid: 1 }))).toEqual(["qwen", "droid"]);
    expect(characterOf("droid")).toBe("droid");
    expect(FAVOURED_SHELL.droid).toBe("coral");
    expect(providerTint("droid")).toBe(DROID_TINT);
    expect(markOf("droid")).not.toBe(markOf("qwen"));
    expect(MARK_SCALE.droid).toBe(1.05);
  });

  it("sends what the island can't answer to Factory Droid", () => {
    expect(S.answerIn("droid")).toBe("Answer this one in Factory Droid.");
    expect(S.replyPlaceholderFor("droid")).toBe("Reply to Factory Droid…");
  });
});

describe("Cline in Sessions (#241)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingCline: 2 });
    expect(workingOf(c, "cline")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-17)).toBe("cline");
    expect(PROVIDERS.at(-17)).toBe("cline");
    expect(isHookAgent("cline")).toBe(true);
    expect(PROVIDER_NAMES.cline).toBe("Cline");
    expect(SHORT_NAMES.cline).toBe("Cline");
    expect(stripAgents(counts(2, { workingDroid: 1, workingCline: 1 }))).toEqual(["droid", "cline"]);
    expect(characterOf("cline")).toBe("cline");
    expect(FAVOURED_SHELL.cline).toBe("teal");
    expect(providerTint("cline")).toBe(CLINE_TINT);
    expect(markOf("cline")).not.toBe(markOf("droid"));
    expect(MARK_SCALE.cline).toBe(1.1);
  });

  it("names the editor its extension runs in", () => {
    expect(S.agentInEditor("Cline", "VS Code")).toBe("Cline in VS Code");
    expect(S.replyIn("cline")).toBe("Reply in Cline");
  });
});

describe("Kimi Code in Sessions (#240)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingKimi: 2 });
    expect(workingOf(c, "kimi")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-16)).toBe("kimi");
    expect(PROVIDERS.at(-16)).toBe("kimi");
    expect(isHookAgent("kimi")).toBe(true);
    expect(PROVIDER_NAMES.kimi).toBe("Kimi Code");
    expect(SHORT_NAMES.kimi).toBe("Kimi");
    expect(stripAgents(counts(2, { workingCline: 1, workingKimi: 1 }))).toEqual(["cline", "kimi"]);
    expect(characterOf("kimi")).toBe("kimi");
    expect(FAVOURED_SHELL.kimi).toBe("sky");
    expect(providerTint("kimi")).toBe(KIMI_TINT);
    expect(markOf("kimi")).not.toBe(markOf("cline"));
    expect(MARK_SCALE.kimi).toBe(1.1);
  });

  it("sends what the island can't answer to Kimi Code", () => {
    expect(S.answerIn("kimi")).toBe("Answer this one in Kimi Code.");
    expect(S.replyPlaceholderFor("kimi")).toBe("Reply to Kimi Code…");
    expect(S.replyIn("kimi")).toBe("Reply in Kimi Code");
  });
});

describe("Kiro CLI in Sessions (#238)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingKiro: 2 });
    expect(workingOf(c, "kiro")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-15)).toBe("kiro");
    expect(PROVIDERS.at(-15)).toBe("kiro");
    expect(isHookAgent("kiro")).toBe(true);
    expect(PROVIDER_NAMES.kiro).toBe("Kiro CLI");
    expect(SHORT_NAMES.kiro).toBe("Kiro");
    expect(stripAgents(counts(2, { workingKimi: 1, workingKiro: 1 }))).toEqual(["kimi", "kiro"]);
    expect(characterOf("kiro")).toBe("kiro");
    expect(FAVOURED_SHELL.kiro).toBe("orchid");
    expect(providerTint("kiro")).toBe(KIRO_TINT);
    expect(markOf("kiro")).not.toBe(markOf("kimi"));
    expect(MARK_SCALE.kiro).toBe(1.1);
  });

  it("sends what the island can't answer to Kiro CLI", () => {
    expect(S.answerIn("kiro")).toBe("Answer this one in Kiro CLI.");
    expect(S.replyPlaceholderFor("kiro")).toBe("Reply to Kiro CLI…");
  });
});

describe("OpenClaw in Sessions (#316)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingOpenclaw: 2 });
    expect(workingOf(c, "openclaw")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS).toContain("openclaw");
    expect(PROVIDERS).toContain("openclaw");
    expect(isHookAgent("openclaw")).toBe(true);
    expect(PROVIDER_NAMES.openclaw).toBe("OpenClaw");
    expect(SHORT_NAMES.openclaw).toBe("OpenClaw");
    expect(stripAgents(counts(2, { workingKiro: 1, workingOpenclaw: 1 }))).toEqual(["kiro", "openclaw"]);
    expect(characterOf("openclaw")).toBe("openclaw");
    expect(FAVOURED_SHELL.openclaw).toBe("coral");
    expect(providerTint("openclaw")).toBe(OPENCLAW_TINT);
    expect(markOf("openclaw")).not.toBe(markOf("kiro"));
    expect(MARK_SCALE.openclaw).toBe(1.1);
  });

  it("names OpenClaw where an answer or a reply has to go there", () => {
    expect(S.answerIn("openclaw")).toBe("Answer this one in OpenClaw.");
    expect(S.replyPlaceholderFor("openclaw")).toBe("Reply to OpenClaw…");
  });
});

describe("Goose in Sessions (#313)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingGoose: 2 });
    expect(workingOf(c, "goose")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS).toContain("goose");
    expect(PROVIDERS).toContain("goose");
    expect(isHookAgent("goose")).toBe(true);
    expect(PROVIDER_NAMES.goose).toBe("Goose");
    expect(SHORT_NAMES.goose).toBe("Goose");
    expect(stripAgents(counts(2, { workingOpenclaw: 1, workingGoose: 1 }))).toEqual(["openclaw", "goose"]);
    expect(characterOf("goose")).toBe("goose");
    expect(FAVOURED_SHELL.goose).toBe("moss");
    expect(providerTint("goose")).toBe(GOOSE_TINT);
    expect(markOf("goose")).not.toBe(markOf("openclaw"));
    expect(MARK_SCALE.goose).toBe(1.1);
  });

  it("names Goose where an answer or a reply has to go there", () => {
    expect(S.answerIn("goose")).toBe("Answer this one in Goose.");
    expect(S.replyPlaceholderFor("goose")).toBe("Reply to Goose…");
  });
});

describe("Aider in Sessions (#314)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingAider: 2 });
    expect(workingOf(c, "aider")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-12)).toBe("aider");
    expect(PROVIDERS.at(-12)).toBe("aider");
    expect(isHookAgent("aider")).toBe(true);
    expect(PROVIDER_NAMES.aider).toBe("Aider");
    expect(SHORT_NAMES.aider).toBe("Aider");
    expect(stripAgents(counts(2, { workingOpenclaw: 1, workingAider: 1 }))).toEqual(["openclaw", "aider"]);
    expect(characterOf("aider")).toBe("aider");
    expect(FAVOURED_SHELL.aider).toBe("mint");
    expect(providerTint("aider")).toBe(AIDER_TINT);
    expect(markOf("aider")).not.toBe(markOf("cline"));
    expect(MARK_SCALE.aider).toBe(1.05);
  });

  it("sends what the island can't answer to Aider", () => {
    expect(S.answerIn("aider")).toBe("Answer this one in Aider.");
    expect(S.replyPlaceholderFor("aider")).toBe("Reply to Aider…");
  });
});

describe("Amp in Sessions (#312)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingAmp: 2 });
    expect(workingOf(c, "amp")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-11)).toBe("amp");
    expect(PROVIDERS.at(-11)).toBe("amp");
    expect(isHookAgent("amp")).toBe(true);
    expect(PROVIDER_NAMES.amp).toBe("Amp");
    expect(SHORT_NAMES.amp).toBe("Amp");
    expect(stripAgents(counts(2, { workingAider: 1, workingAmp: 1 }))).toEqual(["aider", "amp"]);
    expect(characterOf("amp")).toBe("amp");
    expect(FAVOURED_SHELL.amp).toBe("coral");
    expect(providerTint("amp")).toBe(AMP_TINT);
    expect(markOf("amp")).not.toBe(markOf("openclaw"));
    expect(MARK_SCALE.amp).toBe(1.1);
  });

  it("names Amp where an answer has to go there, and takes replies", () => {
    expect(S.answerIn("amp")).toBe("Only Amp can answer this.");
    expect(S.replyPlaceholderFor("amp")).toBe("Reply to Amp…");
  });
});

describe("DeepSeek Harness in Sessions (#321)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingDeepseek: 2 });
    expect(workingOf(c, "deepseek")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-10)).toBe("deepseek");
    expect(PROVIDERS.at(-10)).toBe("deepseek");
    expect(isHookAgent("deepseek")).toBe(true);
    expect(PROVIDER_NAMES.deepseek).toBe("DeepSeek Harness");
    expect(SHORT_NAMES.deepseek).toBe("DeepSeek");
    expect(stripAgents(counts(2, { workingAmp: 1, workingDeepseek: 1 }))).toEqual(["amp", "deepseek"]);
    expect(characterOf("deepseek")).toBe("deepseek");
    expect(FAVOURED_SHELL.deepseek).toBe("iris");
    expect(providerTint("deepseek")).toBe(DEEPSEEK_TINT);
    expect(markOf("deepseek")).not.toBe(markOf("amp"));
    expect(MARK_SCALE.deepseek).toBe(1.1);
  });

  it("names DeepSeek Harness where an answer or a reply has to go there", () => {
    expect(S.answerIn("deepseek")).toBe("Answer this one in DeepSeek Harness.");
    expect(S.replyPlaceholderFor("deepseek")).toBe("Reply to DeepSeek Harness…");
  });
});

describe("CodeBuddy in Sessions (#319)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingCodebuddy: 2 });
    expect(workingOf(c, "codebuddy")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-9)).toBe("codebuddy");
    expect(PROVIDERS.at(-9)).toBe("codebuddy");
    expect(isHookAgent("codebuddy")).toBe(true);
    expect(PROVIDER_NAMES.codebuddy).toBe("CodeBuddy");
    expect(SHORT_NAMES.codebuddy).toBe("CodeBuddy");
    expect(stripAgents(counts(2, { workingDeepseek: 1, workingCodebuddy: 1 }))).toEqual(["deepseek", "codebuddy"]);
    expect(characterOf("codebuddy")).toBe("codebuddy");
    expect(FAVOURED_SHELL.codebuddy).toBe("teal");
    expect(providerTint("codebuddy")).toBe(CODEBUDDY_TINT);
    expect(markOf("codebuddy")).not.toBe(markOf("deepseek"));
    expect(MARK_SCALE.codebuddy).toBe(1.1);
  });

  it("names CodeBuddy where an answer or a reply has to go there", () => {
    expect(S.answerIn("codebuddy")).toBe("Answer this one in CodeBuddy.");
    expect(S.replyPlaceholderFor("codebuddy")).toBe("Reply to CodeBuddy…");
  });
});

describe("Command Code in Sessions (#324)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingCommandcode: 2 });
    expect(workingOf(c, "commandcode")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-8)).toBe("commandcode");
    expect(PROVIDERS.at(-8)).toBe("commandcode");
    expect(isHookAgent("commandcode")).toBe(true);
    expect(PROVIDER_NAMES.commandcode).toBe("Command Code");
    expect(SHORT_NAMES.commandcode).toBe("Command Code");
    expect(stripAgents(counts(2, { workingCodebuddy: 1, workingCommandcode: 1 }))).toEqual([
      "codebuddy",
      "commandcode",
    ]);
    expect(characterOf("commandcode")).toBe("commandcode");
    expect(FAVOURED_SHELL.commandcode).toBe("midnight");
    expect(providerTint("commandcode")).toBe(COMMANDCODE_TINT);
    expect(markOf("commandcode")).not.toBe(markOf("codebuddy"));
    expect(MARK_SCALE.commandcode).toBe(1.02);
  });

  it("names Command Code where an answer or a reply has to go there", () => {
    expect(S.answerIn("commandcode")).toBe("Answer this one in Command Code.");
    expect(S.replyPlaceholderFor("commandcode")).toBe("Reply to Command Code…");
  });
});

describe("MiniMax Code CLI in Sessions (#320)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingMinimax: 2 });
    expect(workingOf(c, "minimax")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-7)).toBe("minimax");
    expect(PROVIDERS.at(-7)).toBe("minimax");
    expect(isHookAgent("minimax")).toBe(true);
    expect(PROVIDER_NAMES.minimax).toBe("MiniMax Code CLI");
    expect(SHORT_NAMES.minimax).toBe("MiniMax");
    expect(stripAgents(counts(2, { workingCommandcode: 1, workingMinimax: 1 }))).toEqual(["commandcode", "minimax"]);
    expect(characterOf("minimax")).toBe("minimax");
    expect(FAVOURED_SHELL.minimax).toBe("rose");
    expect(providerTint("minimax")).toBe(MINIMAX_TINT);
    expect(markOf("minimax")).not.toBe(markOf("commandcode"));
    expect(MARK_SCALE.minimax).toBe(1.1);
  });

  it("names MiniMax Code CLI where an answer or a reply has to go there", () => {
    expect(S.answerIn("minimax")).toBe("Answer this one in MiniMax Code CLI.");
    expect(S.replyPlaceholderFor("minimax")).toBe("Reply to MiniMax Code CLI…");
  });
});

describe("MiMo Code in Sessions (#322)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingMimo: 2 });
    expect(workingOf(c, "mimo")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-6)).toBe("mimo");
    expect(PROVIDERS.at(-6)).toBe("mimo");
    expect(isHookAgent("mimo")).toBe(true);
    expect(PROVIDER_NAMES.mimo).toBe("MiMo Code");
    expect(SHORT_NAMES.mimo).toBe("MiMo");
    expect(stripAgents(counts(2, { workingMinimax: 1, workingMimo: 1 }))).toEqual(["minimax", "mimo"]);
    expect(characterOf("mimo")).toBe("mimo");
    expect(FAVOURED_SHELL.mimo).toBe("amber");
    expect(providerTint("mimo")).toBe(MIMO_TINT);
    expect(markOf("mimo")).not.toBe(markOf("opencode"));
    expect(MARK_SCALE.mimo).toBe(1.05);
  });

  it("names MiMo Code where an answer or a reply has to go there", () => {
    expect(S.answerIn("mimo")).toBe("Answer this one in MiMo Code.");
    expect(S.replyPlaceholderFor("mimo")).toBe("Reply to MiMo Code…");
  });
});

describe("Oh My Pi in Sessions (#323)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingOhmypi: 2 });
    expect(workingOf(c, "ohmypi")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-5)).toBe("ohmypi");
    expect(PROVIDERS.at(-5)).toBe("ohmypi");
    expect(isHookAgent("ohmypi")).toBe(true);
    expect(PROVIDER_NAMES.ohmypi).toBe("Oh My Pi");
    expect(SHORT_NAMES.ohmypi).toBe("Oh My Pi");
    expect(stripAgents(counts(2, { workingPi: 1, workingOhmypi: 1 }))).toEqual(["pi", "ohmypi"]);
    expect(characterOf("ohmypi")).toBe("ohmypi");
    expect(FAVOURED_SHELL.ohmypi).toBe("orchid");
    expect(providerTint("ohmypi")).toBe(OHMYPI_TINT);
    expect(markOf("ohmypi")).not.toBe(markOf("pi"));
    expect(MARK_SCALE.ohmypi).toBe(1.05);
  });

  it("names Oh My Pi where an answer or a reply has to go there", () => {
    expect(S.answerIn("ohmypi")).toBe("Answer this one in Oh My Pi.");
    expect(S.replyPlaceholderFor("ohmypi")).toBe("Reply to Oh My Pi…");
  });
});

describe("Qoder in Sessions (#318)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingQoder: 2 });
    expect(workingOf(c, "qoder")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-4)).toBe("qoder");
    expect(PROVIDERS.at(-4)).toBe("qoder");
    expect(isHookAgent("qoder")).toBe(true);
    expect(PROVIDER_NAMES.qoder).toBe("Qoder");
    expect(SHORT_NAMES.qoder).toBe("Qoder");
    expect(stripAgents(counts(2, { workingCommandcode: 1, workingQoder: 1 }))).toEqual(["commandcode", "qoder"]);
    expect(characterOf("qoder")).toBe("qoder");
    expect(FAVOURED_SHELL.qoder).toBe("mint");
    expect(providerTint("qoder")).toBe(QODER_TINT);
    expect(markOf("qoder")).not.toBe(markOf("commandcode"));
    expect(MARK_SCALE.qoder).toBe(1.1);
  });

  it("names Qoder where an answer or a reply has to go there", () => {
    expect(S.answerIn("qoder")).toBe("Answer this one in Qoder.");
    expect(S.replyPlaceholderFor("qoder")).toBe("Reply to Qoder…");
  });
});

describe("Kilo Code in Sessions (#315)", () => {
  it("counts, names and draws it as itself", () => {
    const c = counts(3, { workingKilo: 2 });
    expect(workingOf(c, "kilo")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-3)).toBe("kilo");
    expect(PROVIDERS.at(-3)).toBe("kilo");
    expect(isHookAgent("kilo")).toBe(true);
    expect(PROVIDER_NAMES.kilo).toBe("Kilo Code");
    expect(SHORT_NAMES.kilo).toBe("Kilo");
    expect(stripAgents(counts(2, { workingQoder: 1, workingKilo: 1 }))).toEqual(["qoder", "kilo"]);
    expect(characterOf("kilo")).toBe("kilo");
    expect(FAVOURED_SHELL.kilo).toBe("amber");
    expect(providerTint("kilo")).toBe(KILO_TINT);
    expect(markOf("kilo")).not.toBe(markOf("opencode"));
    expect(MARK_SCALE.kilo).toBe(1.05);
  });

  it("names Kilo Code where an answer or a reply has to go there", () => {
    expect(S.answerIn("kilo")).toBe("Answer this one in Kilo Code.");
    expect(S.replyPlaceholderFor("kilo")).toBe("Reply to Kilo Code…");
  });
});

describe("Trae and TRAE CLI in Sessions (#317)", () => {
  it("counts, names and draws each as itself", () => {
    const c = counts(4, { workingTrae: 1, workingTraecli: 2 });
    expect(workingOf(c, "trae")).toBe(1);
    expect(workingOf(c, "traecli")).toBe(2);
    expect(workingOf(c, "claude")).toBe(1);
    expect(HOOK_AGENTS.at(-2)).toBe("trae");
    expect(HOOK_AGENTS.at(-1)).toBe("traecli");
    expect(PROVIDERS.at(-2)).toBe("trae");
    expect(PROVIDERS.at(-1)).toBe("traecli");
    expect(isHookAgent("trae") && isHookAgent("traecli")).toBe(true);
    expect(PROVIDER_NAMES.trae).toBe("Trae");
    expect(PROVIDER_NAMES.traecli).toBe("Trae CLI");
    expect(SHORT_NAMES.trae).toBe("Trae");
    expect(SHORT_NAMES.traecli).toBe("Trae CLI");
    expect(stripAgents(counts(2, { workingTrae: 1, workingTraecli: 1 }))).toEqual(["trae", "traecli"]);
    expect(stripAgents(counts(2, { workingKilo: 1, workingTrae: 1 }))).toEqual(["kilo", "trae"]);
    expect(characterOf("trae")).toBe("trae");
    expect(characterOf("traecli")).toBe("traecli");
    expect(FAVOURED_SHELL.trae).toBe("mint");
    expect(FAVOURED_SHELL.traecli).toBe("mint");
    expect(providerTint("trae")).toBe(TRAE_TINT);
    expect(providerTint("traecli")).toBe(TRAE_TINT);
    expect(TRAE_TINT).toBe("#9EFACC");
    // One mark for both, its own.
    expect(markOf("traecli")).toBe(markOf("trae"));
    expect(markOf("trae")).not.toBe(markOf("qoder"));
    expect(MARK_SCALE.trae).toBe(1.1);
    expect(MARK_SCALE.traecli).toBe(1.1);
  });

  it("draws Trae's screen, TRAE CLI's with a cursor, whole and painted", () => {
    const ide = letters(CLASSIC, basePose(), "trae");
    const cli = letters(CLASSIC, basePose(), "traecli");
    expect(cli).not.toEqual(ide);
    expect(cli.filter((l) => l === "A").length - ide.filter((l) => l === "A").length).toBe(2);
    for (const character of ["trae", "traecli"] as const) {
      expect(clippedPixels(CLASSIC, basePose(), character)).toBe(0);
      for (const l of letters(CLASSIC, basePose(), character))
        if (l) expect(color(l, CLASSIC, character)).not.toBeNull();
    }
  });

  it("names Trae where an answer or a reply has to go there", () => {
    expect(S.answerIn("trae")).toBe("Only Trae can answer this.");
    expect(S.answerIn("traecli")).toBe("Answer this one in Trae CLI.");
    expect(S.replyPlaceholderFor("traecli")).toBe("Reply to Trae CLI…");
  });

  it("says how TRAE CLI's hooks get approved, and Codex's", () => {
    const waiting = { kind: "skipped", reason: "needsApproval" } as const;
    expect(approvalNote({ provider: "traecli", state: waiting })).toBe("windows.hooks.approvalNoteTraecli");
    expect(approvalNote({ provider: "codex", state: waiting })).toBe("windows.hooks.approvalNote");
    expect(approvalNote({ provider: "trae", state: waiting })).toBeNull();
    expect(approvalNote({ provider: "traecli", state: { kind: "installed" } })).toBeNull();
  });
});
