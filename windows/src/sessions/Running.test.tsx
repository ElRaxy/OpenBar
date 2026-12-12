// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import { demoSnapshot } from "./demo";
import { RunningSection } from "./Running";
import type { Session } from "./types";

const session = (over: Partial<Session> = {}): Session => ({
  ...demoSnapshot().sessions[0]!,
  phase: "idle",
  ...over,
});

describe("what a session left running (#440)", () => {
  it("lists each command with its ports as links, its time and a Stop", () => {
    const html = renderToStaticMarkup(
      <RunningSection
        session={session({
          running: [
            { id: "12:100", command: "npm run dev", ports: [5173, 24678], started: 1000 },
            { id: "40:900", command: "python3 -m http.server 8000", ports: [8000], started: 1900 },
          ],
        })}
        now={2000}
      />,
    );
    expect(html).toContain("Running");
    expect(html).toContain("npm run dev");
    expect(html).toContain('href="http://localhost:5173"');
    expect(html).toContain(":24678");
    expect(html).toContain("16:40");
    expect(html).toContain("1:40");
    expect(html.match(/s-running-stop/g)).toHaveLength(2);
  });

  it("shows nothing while nothing runs", () => {
    expect(renderToStaticMarkup(<RunningSection session={session()} now={0} />)).toBe("");
    expect(renderToStaticMarkup(<RunningSection session={session({ running: [] })} now={0} />)).toBe("");
  });
});
