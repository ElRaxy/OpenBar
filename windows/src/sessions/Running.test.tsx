// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";
import { demoSnapshot } from "./demo";
import { RunningMark, RunningSection, runningMark } from "./Running";
import { activityText, sessionPhaseLabel } from "./format";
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

  it("marks the row with the port of a lone server, else how many run", () => {
    const one = session({ running: [{ id: "1:1", command: "npm run dev", ports: [3000], started: 1 }] });
    expect(runningMark(one)).toEqual({ text: ":3000", port: 3000 });
    const two = session({
      running: [
        { id: "1:1", command: "npm run dev", ports: [3000], started: 1 },
        { id: "2:2", command: "vitest --watch", started: 2 },
      ],
    });
    expect(runningMark(two)).toEqual({ text: "2 running" });
    expect(runningMark(session({ running: [{ id: "3:3", command: "vitest --watch", started: 3 }] }))).toEqual({
      text: "1 running",
    });
    expect(runningMark(session())).toBeNull();
    expect(renderToStaticMarkup(<RunningMark session={one} />)).toContain('role="link"');
    expect(renderToStaticMarkup(<RunningMark session={two} />)).not.toContain('role="link"');
  });

  it("leaves the transcript's count out of the row once the mark says it", () => {
    const left = session({ services: 2 });
    expect(activityText(left, left.name, null)).toContain("2");
    const marked = session({ services: 2, running: [{ id: "1:1", command: "npm run dev", started: 1 }] });
    expect(activityText(marked, marked.name, null)).not.toMatch(/left running/i);
  });

  it("gives a guess no Stop, and calls a session whose agent exited Ended", () => {
    const html = renderToStaticMarkup(
      <RunningSection
        session={session({
          ended: 1500,
          running: [{ id: "9:9", command: "node server.js", ports: [8080], started: 1, guess: true }],
        })}
        now={2000}
      />,
    );
    expect(html).toContain("s-running-guess");
    expect(html).toContain('aria-label="Not under its agent');
    expect(html).not.toContain("s-running-stop");
    expect(sessionPhaseLabel(session({ ended: 1500 }))).toBe("Ended");
    expect(sessionPhaseLabel(session())).not.toBe("Ended");
  });
});
