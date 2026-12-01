// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Only in a plain browser with ?sidelab: the closed island on a side edge in
// several designs side by side, with the real Clawds and the real notch and
// capsule outlines, for choosing a direction. ?sidelab=<variant> shows one.

import { useLocale } from "../../i18n";

import { useMemo, type CSSProperties, type ReactNode } from "react";
import { Clawd } from "../../sessions/clawd/Clawd";
import { characterOf, resolvedCostume } from "../../sessions/clawd/costume";
import { motionForPhase, type SessionPhase } from "../../sessions/clawd/sprite";
import { FINISHED_TINT, providerTint, WAITING_TINT } from "../../sessions/format";
import { HandFill, MARK_SCALE, markOf } from "../../sessions/glyphs";
import type { Provider } from "../../sessions/types";
import { edgeLayoutGeometry, edgePath, outlineGeometry, stripEnds, type Silhouette } from "../geometry";
import "./sidelab.css";

// MARK: Scenes

interface LabSession {
  id: string;
  provider: Provider;
  phase: SessionPhase;
  minutes: number;
}

interface Scene {
  key: string;
  label: string;
  sessions?: LabSession[];
  music?: boolean;
  timer?: { left: number; total: number };
  calendar?: { title: string; inMinutes: number; color: string };
  battery?: number;
}

const SCENES: Scene[] = [
  {
    key: "one",
    label: "1 agent pracuje",
    sessions: [{ id: "lab-a1", provider: "claude", phase: "runningTool", minutes: 4 }],
  },
  {
    key: "mix",
    label: "3 sesje, 2 agentów",
    sessions: [
      { id: "lab-b1", provider: "claude", phase: "generating", minutes: 12 },
      { id: "lab-b2", provider: "codex", phase: "runningTool", minutes: 3 },
      { id: "lab-b3", provider: "claude", phase: "runningTool", minutes: 1 },
    ],
  },
  {
    key: "ask",
    label: "Prośba o zgodę",
    sessions: [
      { id: "lab-c1", provider: "claude", phase: "waitingPermission", minutes: 0 },
      { id: "lab-c2", provider: "gemini", phase: "generating", minutes: 6 },
    ],
  },
  {
    key: "done",
    label: "Gotowe",
    sessions: [{ id: "lab-d1", provider: "codex", phase: "finished", minutes: 0 }],
  },
  { key: "music", label: "Muzyka", music: true },
  { key: "timer", label: "Timer", timer: { left: 754, total: 1500 } },
  { key: "calendar", label: "Kalendarz", calendar: { title: "Daily standup", inMinutes: 8, color: "#5AC8FA" } },
  { key: "rest", label: "Spoczynek", battery: 82 },
];

const isWaiting = (s: LabSession) => s.phase === "waitingPermission" || s.phase === "waitingInput";
const tintOf = (s: LabSession) =>
  isWaiting(s) ? WAITING_TINT : s.phase === "finished" ? FINISHED_TINT : providerTint(s.provider);
/** The session the strip speaks for: a waiting one first, then the newest at work. */
const lead = (list: LabSession[]) => list.find(isWaiting) ?? list[0]!;

const STARTED = Date.now();

function Figure({ s, size, bubbles = true }: { s: LabSession; size: number; bubbles?: boolean }) {
  const character = characterOf(s.provider);
  const costume = useMemo(() => resolvedCostume(s.id, null, null, character), [s.id, character]);
  return (
    <Clawd
      character={character}
      costume={costume}
      motion={motionForPhase(s.phase)}
      seed={s.id}
      since={STARTED - s.minutes * 60000}
      cheer={s.phase === "finished" ? STARTED : null}
      bubbles={bubbles}
      width={size}
      height={Math.round(size * 0.92)}
    />
  );
}

function Mark({ s, size }: { s: LabSession; size: number }) {
  if (isWaiting(s)) return <HandFill size={size} style={{ color: WAITING_TINT }} />;
  const M = markOf(s.provider);
  return <M size={Math.round(size * MARK_SCALE[s.provider])} working={s.phase !== "finished"} />;
}

function Cover({ size, radius }: { size: number; radius: number }) {
  return <span className="sl-cover" style={{ width: size, height: size, borderRadius: radius }} />;
}

function Bars({
  count,
  height,
  color = "#fff",
  gap = 2,
  width = 3,
}: {
  count: number;
  height: number;
  color?: string;
  gap?: number;
  width?: number;
}) {
  return (
    <span className="sl-bars" style={{ height, gap }}>
      {Array.from({ length: count }, (_, i) => (
        <span key={i} style={{ width, background: color, animationDelay: `${-i * 0.23}s` }} />
      ))}
    </span>
  );
}

function Ring({
  value,
  size,
  stroke = 2.5,
  color,
  children,
}: {
  value: number;
  size: number;
  stroke?: number;
  color: string;
  children?: ReactNode;
}) {
  const r = (size - stroke) / 2;
  return (
    <span className="sl-ring" style={{ width: size, height: size }}>
      <svg width={size} height={size} aria-hidden>
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke={color}
          strokeOpacity={0.22}
          strokeWidth={stroke}
        />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke={color}
          strokeWidth={stroke}
          strokeLinecap="round"
          pathLength={1}
          strokeDasharray={`${value} 1`}
          transform={`rotate(-90 ${size / 2} ${size / 2})`}
        />
      </svg>
      {children ? <span className="sl-ring-in">{children}</span> : null}
    </span>
  );
}

const mmss = (sec: number) => [Math.floor(sec / 60), String(sec % 60).padStart(2, "0")] as const;

function BatteryGlyph({ level, width = 18 }: { level: number; width?: number }) {
  return (
    <span className="sl-battery" style={{ width, height: Math.round(width * 0.5) }}>
      <span style={{ width: `${level}%`, background: level < 20 ? "#FF6B5E" : "#fff" }} />
    </span>
  );
}

// MARK: Variants

interface Drawn {
  /** Across the edge. */
  thickness: number;
  /** Along the edge, content only (a notch's ears come on top). */
  length: number;
  content: ReactNode;
  /** A shape of its own instead of the notch/capsule outline. */
  custom?: (box: { width: number; height: number }) => ReactNode;
  /** A thin line along the inner side, in this color, `progress` of the way. */
  edgeLine?: { color: string; progress: number };
  /** The outline drawn in this color instead of the usual grey. */
  stroke?: string;
}

type Variant = { key: string; name: string; blurb: string; draw: (scene: Scene) => Drawn };

/** 1 · Totem: one Clawd per session, stacked; no counts. */
const totem: Variant = {
  key: "totem",
  name: "1 · Totem",
  blurb: "Figurka na każdą sesję, jedna pod drugą. Czekająca świeci na bursztynowo.",
  draw(scene) {
    const t = 38;
    if (scene.sessions) {
      const shown = scene.sessions.slice(0, 3);
      const more = scene.sessions.length - shown.length;
      return {
        thickness: t,
        length: 14 + shown.length * 30 + (shown.length - 1) * 6 + (more > 0 ? 22 : 0) + 14,
        content: (
          <div className="sl-col" style={{ gap: 6 }}>
            {shown.map((s) => (
              <span
                key={s.id}
                className={`sl-totem-slot${isWaiting(s) ? " is-waiting" : ""}${s.phase === "finished" ? " is-done" : ""}`}
              >
                <Figure s={s} size={30} />
              </span>
            ))}
            {more > 0 ? <span className="sl-more">+{more}</span> : null}
          </div>
        ),
      };
    }
    if (scene.music)
      return {
        thickness: t,
        length: 88,
        content: (
          <div className="sl-col" style={{ gap: 10 }}>
            <Cover size={26} radius={7} />
            <Bars count={4} height={16} width={3} />
          </div>
        ),
      };
    if (scene.timer) {
      const [m, s] = mmss(scene.timer.left);
      return {
        thickness: t,
        length: 74,
        content: (
          <div className="sl-col" style={{ gap: 4 }}>
            <Ring value={scene.timer.left / scene.timer.total} size={28} color="#FF9F0A">
              <b style={{ fontSize: 12 }}>{m}</b>
            </Ring>
            <span className="sl-sub">{s}</span>
          </div>
        ),
      };
    }
    if (scene.calendar)
      return {
        thickness: t,
        length: 76,
        content: (
          <div className="sl-col" style={{ gap: 3 }}>
            <span className="sl-dot" style={{ background: scene.calendar.color }} />
            <b style={{ fontSize: 16 }}>{scene.calendar.inMinutes}</b>
            <span className="sl-sub">min</span>
          </div>
        ),
      };
    return {
      thickness: t,
      length: 62,
      content: (
        <div className="sl-col" style={{ gap: 5 }}>
          <BatteryGlyph level={scene.battery ?? 80} />
          <span className="sl-sub">{scene.battery}</span>
        </div>
      ),
    };
  },
};

/** 2 · Window: one big Clawd framed, a ring of its phase, the rest as a count. */
const window_: Variant = {
  key: "window",
  name: "2 · Okienko",
  blurb: "Jedna duża figurka w ramce, obwódka w kolorze fazy, reszta sesji jako licznik.",
  draw(scene) {
    const t = 46;
    const frame = (inner: ReactNode, color: string, pulse = false, under?: ReactNode) => (
      <div className="sl-col" style={{ gap: 7 }}>
        <span className={`sl-window${pulse ? " is-pulse" : ""}`} style={{ "--ring": color } as CSSProperties}>
          {inner}
        </span>
        {under}
      </div>
    );
    if (scene.sessions) {
      const l = lead(scene.sessions);
      const rest = scene.sessions.length - 1;
      return {
        thickness: t,
        length: 16 + 36 + (rest > 0 ? 7 + 18 : 0) + 16,
        content: frame(
          <Figure s={l} size={30} bubbles={false} />,
          tintOf(l),
          isWaiting(l),
          rest > 0 ? (
            <span className="sl-pill" style={{ color: providerTint(scene.sessions[1]!.provider) }}>
              +{rest}
            </span>
          ) : null,
        ),
      };
    }
    if (scene.music)
      return {
        thickness: t,
        length: 16 + 36 + 9 + 16,
        content: frame(
          <Cover size={36} radius={10} />,
          "rgba(255,255,255,0.0)",
          false,
          <span className="sl-progress" style={{ width: 24 }}>
            <span style={{ width: "34%" }} />
          </span>,
        ),
      };
    if (scene.timer) {
      const [m, s] = mmss(scene.timer.left);
      return {
        thickness: t,
        length: 16 + 36 + 16,
        content: frame(
          <span className="sl-stack-num">
            <b>{m}</b>
            <i>{s}</i>
          </span>,
          "#FF9F0A",
        ),
      };
    }
    if (scene.calendar)
      return {
        thickness: t,
        length: 16 + 36 + 16,
        content: frame(
          <span className="sl-stack-num">
            <b>{scene.calendar.inMinutes}</b>
            <i>min</i>
          </span>,
          scene.calendar.color,
        ),
      };
    return {
      thickness: t,
      length: 16 + 36 + 16,
      content: frame(
        <span className="sl-stack-num">
          <BatteryGlyph level={scene.battery ?? 80} width={16} />
          <i style={{ marginTop: 3 }}>{scene.battery}</i>
        </span>,
        "rgba(255,255,255,0.18)",
      ),
    };
  },
};

/** 3 · Peek: a thin rail on the edge; figures lean out of the screen's edge. */
const peek: Variant = {
  key: "peek",
  name: "3 · Zza krawędzi",
  blurb: "Cienka szyna przy krawędzi; figurki wyglądają zza ekranu, a przy pracy wychodzą cała.",
  draw(scene) {
    const rail = 7;
    const items: { key: string; depth: number; node: ReactNode; glow?: string }[] = [];
    if (scene.sessions) {
      for (const s of scene.sessions.slice(0, 3)) {
        const out = s.phase === "finished" || s.phase === "idle" ? 22 : 36;
        items.push({
          key: s.id,
          depth: out,
          node: <Figure s={s} size={30} bubbles={false} />,
          glow: isWaiting(s) ? WAITING_TINT : undefined,
        });
      }
    } else if (scene.music) {
      items.push({ key: "m", depth: 36, node: <Cover size={24} radius={6} /> });
    } else if (scene.timer) {
      const [m] = mmss(scene.timer.left);
      items.push({
        key: "t",
        depth: 36,
        node: (
          <Ring value={scene.timer.left / scene.timer.total} size={26} color="#FF9F0A">
            <b style={{ fontSize: 11 }}>{m}</b>
          </Ring>
        ),
      });
    } else if (scene.calendar) {
      items.push({
        key: "c",
        depth: 36,
        node: (
          <span className="sl-col" style={{ gap: 1 }}>
            <b style={{ fontSize: 13, color: scene.calendar.color }}>{scene.calendar.inMinutes}</b>
            <span className="sl-sub" style={{ fontSize: 9 }}>
              min
            </span>
          </span>
        ),
      });
    } else {
      items.push({ key: "b", depth: 22, node: <BatteryGlyph level={scene.battery ?? 80} width={14} /> });
    }
    const slot = 38;
    const gap = 4;
    const length = items.length * slot + (items.length - 1) * gap + 24;
    return {
      thickness: 40,
      length,
      content: null,
      custom: (box) => {
        const y0 = (box.height - length) / 2 + 12;
        const bumps = items.map((it, i) => ({ ...it, y: y0 + i * (slot + gap) + slot / 2 }));
        // Each bump is a small notch turned onto the edge: flat against it, its ears blending into the rail.
        return (
          <>
            <svg className="sl-shape" width={box.width} height={box.height} aria-hidden>
              <rect
                x={box.width - rail}
                y={(box.height - length) / 2}
                width={rail + 2}
                height={length}
                rx={rail / 2}
                fill="#000"
              />
              {bumps.map((b) => (
                <path key={b.key} d={bumpPath(box.width, b.y, slot, b.depth, rail)} fill="#000" />
              ))}
            </svg>
            {bumps.map((b) => (
              <span
                key={b.key}
                className={`sl-peek-item${b.glow ? " is-waiting" : ""}`}
                style={{ top: b.y - 15, right: b.depth - 34, width: 30, height: 30 }}
              >
                {b.node}
              </span>
            ))}
          </>
        );
      },
    };
  },
};

/** A bump `depth` deep out of the right edge at `x`, `span` long, centred on `y`;
 * concave shoulders blend it into the rail, as a notch's ears blend into the edge. */
function bumpPath(x: number, y: number, span: number, depth: number, rail: number): string {
  const half = span / 2;
  const f = 6; // shoulder
  const r = Math.min(12, (depth - rail) / 1.2);
  const top = y - half;
  const bot = y + half;
  const inner = x - depth;
  const base = x - rail;
  return [
    `M ${x + 2} ${top - f}`,
    `L ${base} ${top - f}`,
    `Q ${base} ${top} ${base - f} ${top}`,
    `L ${inner + r} ${top}`,
    `Q ${inner} ${top} ${inner} ${top + r}`,
    `L ${inner} ${bot - r}`,
    `Q ${inner} ${bot} ${inner + r} ${bot}`,
    `L ${base - f} ${bot}`,
    `Q ${base} ${bot} ${base} ${bot + f}`,
    `L ${x + 2} ${bot + f}`,
    "Z",
  ].join(" ");
}

/** 4 · Card: a figure and a short status written along the edge. */
const card: Variant = {
  key: "card",
  name: "4 · Karta pionowa",
  blurb: "Figurka i krótki status pisany wzdłuż krawędzi. Pasek postępu biegnie po wewnętrznej stronie.",
  draw(scene) {
    const t = 34;
    const text = (main: string, tint: string, rest: string) => (
      <span className="sl-vtext">
        <b style={{ color: tint }}>{main}</b>
        <span>{rest}</span>
      </span>
    );
    const len = (s: string) => Math.ceil(s.length * 7.3);
    if (scene.sessions) {
      const l = lead(scene.sessions);
      const many = scene.sessions.length > 1;
      const name = l.provider === "codex" ? "Codex" : l.provider === "gemini" ? "Gemini" : "Claude";
      const what = isWaiting(l) ? "czeka na zgodę" : l.phase === "finished" ? "skończył" : `pracuje · ${l.minutes} min`;
      const extra = many ? ` +${scene.sessions.length - 1}` : "";
      return {
        thickness: t,
        length: 14 + 28 + 8 + len(name + what + extra) + 16,
        edgeLine: isWaiting(l) ? { color: WAITING_TINT, progress: 1 } : undefined,
        content: (
          <div className="sl-col" style={{ gap: 8, justifyContent: "flex-start" }}>
            <Figure s={l} size={28} bubbles={false} />
            {text(name, tintOf(l), ` ${what}${extra}`)}
          </div>
        ),
      };
    }
    if (scene.music)
      return {
        thickness: t,
        length: 14 + 24 + 8 + len("Midnight City · M83") + 16,
        edgeLine: { color: "#fff", progress: 0.34 },
        content: (
          <div className="sl-col" style={{ gap: 8, justifyContent: "flex-start" }}>
            <Cover size={24} radius={6} />
            {text("Midnight City", "#fff", " · M83")}
          </div>
        ),
      };
    if (scene.timer) {
      const [m, s] = mmss(scene.timer.left);
      return {
        thickness: t,
        length: 14 + 18 + 8 + len("Pomodoro 12:34") + 16,
        edgeLine: { color: "#FF9F0A", progress: scene.timer.left / scene.timer.total },
        content: (
          <div className="sl-col" style={{ gap: 8, justifyContent: "flex-start" }}>
            <span className="sl-dot is-big" style={{ background: "#FF9F0A" }} />
            {text(`${m}:${s}`, "#FF9F0A", " Pomodoro")}
          </div>
        ),
      };
    }
    if (scene.calendar)
      return {
        thickness: t,
        length: 14 + 12 + 8 + len("Daily standup za 8 min") + 16,
        content: (
          <div className="sl-col" style={{ gap: 8, justifyContent: "flex-start" }}>
            <span className="sl-dot is-big" style={{ background: scene.calendar.color }} />
            {text(scene.calendar.title, "#fff", ` za ${scene.calendar.inMinutes} min`)}
          </div>
        ),
      };
    return {
      thickness: t,
      length: 14 + 10 + 8 + len("82%") + 16,
      content: (
        <div className="sl-col" style={{ gap: 8, justifyContent: "flex-start" }}>
          <BatteryGlyph level={scene.battery ?? 80} width={16} />
          {text(`${scene.battery}%`, "#fff", "")}
        </div>
      ),
    };
  },
};

/** 5 · Clean glyph: today's marks and counts, grouped in the middle, no figures. */
const glyph: Variant = {
  key: "glyph",
  name: "5 · Czysty znak",
  blurb: "Bez figurek: znaki agentów i liczby zebrane na środku, obrys w kolorze stanu.",
  draw(scene) {
    const t = 28;
    if (scene.sessions) {
      const groups: { s: LabSession; n: number }[] = [];
      for (const s of scene.sessions) {
        const key = isWaiting(s) ? "wait" : s.provider;
        const g = groups.find((x) => (isWaiting(x.s) ? "wait" : x.s.provider) === key);
        if (g) g.n++;
        else groups.push({ s, n: 1 });
      }
      groups.sort((a, b) => Number(isWaiting(b.s)) - Number(isWaiting(a.s)));
      return {
        thickness: t,
        length: 12 + groups.length * 36 + (groups.length - 1) * 9 + 12,
        stroke: tintOf(groups[0]!.s),
        content: (
          <div className="sl-col" style={{ gap: 0 }}>
            {groups.map((g, i) => (
              <span key={i} className="sl-glyph-group">
                {i > 0 ? <span className="sl-sep" /> : null}
                <Mark s={g.s} size={15} />
                <b style={{ color: tintOf(g.s) }}>{g.n}</b>
              </span>
            ))}
          </div>
        ),
      };
    }
    if (scene.music)
      return {
        thickness: t,
        length: 66,
        stroke: "#fff",
        content: (
          <div className="sl-col" style={{ gap: 8 }}>
            <Cover size={18} radius={5} />
            <Bars count={3} height={12} width={2.5} />
          </div>
        ),
      };
    if (scene.timer) {
      const [m, s] = mmss(scene.timer.left);
      return {
        thickness: t,
        length: 56,
        stroke: "#FF9F0A",
        content: (
          <span className="sl-stack-num is-small" style={{ color: "#FF9F0A" }}>
            <b>{m}</b>
            <i>{s}</i>
          </span>
        ),
      };
    }
    if (scene.calendar)
      return {
        thickness: t,
        length: 62,
        stroke: scene.calendar.color,
        content: (
          <div className="sl-col" style={{ gap: 4 }}>
            <span className="sl-dot" style={{ background: scene.calendar.color }} />
            <span className="sl-stack-num is-small">
              <b>{scene.calendar.inMinutes}</b>
              <i>min</i>
            </span>
          </div>
        ),
      };
    return {
      thickness: t,
      length: 52,
      content: (
        <div className="sl-col" style={{ gap: 5 }}>
          <BatteryGlyph level={scene.battery ?? 80} width={15} />
          <span className="sl-sub">{scene.battery}</span>
        </div>
      ),
    };
  },
};

/** Today on main, for comparison: the leading wing on top, the trailing one at the bottom. */
const today: Variant = {
  key: "today",
  name: "Dziś (main)",
  blurb: "Obecny wygląd dla porównania.",
  draw(scene) {
    const t = 24;
    const col = (a: ReactNode, b: ReactNode, length = 72) => ({
      thickness: t,
      length,
      content: (
        <div className="sl-col" style={{ justifyContent: "space-between", padding: "13px 0" }}>
          {a}
          {b}
        </div>
      ),
    });
    if (scene.sessions) {
      const l = lead(scene.sessions);
      return col(
        <Mark s={l} size={13} />,
        <span className="sl-today-count" style={{ color: tintOf(l) }}>
          ✦ {scene.sessions.length}
        </span>,
        100,
      );
    }
    if (scene.music) return col(<Cover size={16} radius={4} />, <Bars count={3} height={12} width={2} />);
    if (scene.timer) {
      const [m, s] = mmss(scene.timer.left);
      return col(
        <span className="sl-dot" style={{ background: "#FF9F0A" }} />,
        <span className="sl-stack-num is-small">
          <i>{m}</i>
          <i>{s}</i>
        </span>,
        80,
      );
    }
    if (scene.calendar)
      return col(
        <span className="sl-dot" style={{ background: scene.calendar.color }} />,
        <span className="sl-sub">8m</span>,
      );
    return col(
      <BatteryGlyph level={scene.battery ?? 80} width={13} />,
      <span className="sl-sub">{scene.battery}</span>,
      64,
    );
  },
};

const VARIANTS: Variant[] = [today, totem, window_, peek, card, glyph];

// MARK: Drawing

const SCREEN = { width: 1440, height: 900 };

function Strip({ variant, scene, silhouette }: { variant: Variant; scene: Scene; silhouette: Silhouette }) {
  const drawn = variant.draw(scene);
  const t = drawn.thickness;
  if (drawn.custom) {
    const box = { width: 64, height: drawn.length + 40 };
    return (
      <div className="sl-strip" style={{ width: box.width, height: box.height }}>
        {drawn.custom(box)}
      </div>
    );
  }
  const input = {
    screen: SCREEN,
    devicePixelRatio: 2,
    silhouette,
    layout: "compact" as const,
    notchWidth: 135,
    notchHeight: t,
    barHeight: silhouette === "capsule" ? t + 4 : 24,
  };
  const geometry = edgeLayoutGeometry(input, "right");
  const outline = outlineGeometry(geometry, silhouette);
  const ends = stripEnds(geometry);
  const gap = silhouette === "capsule" ? (geometry.floatingGap ?? 2) : 0;
  const box = { width: t + gap, height: drawn.length + 2 * ends };
  const d = edgePath(outline, box, "right");
  return (
    <div className="sl-strip" style={{ width: box.width, height: box.height }}>
      <svg className="sl-shape" width={box.width} height={box.height} aria-hidden>
        <path
          d={d}
          fill="#000"
          stroke={drawn.stroke ?? "rgba(95,95,100,0.55)"}
          strokeOpacity={drawn.stroke ? 0.75 : 1}
          strokeWidth={drawn.stroke ? 1.5 : 1}
        />
      </svg>
      {drawn.edgeLine ? (
        <span
          className="sl-edgeline"
          style={{
            left: 4,
            top: ends + 12,
            height: Math.max(0, (drawn.length - 24) * drawn.edgeLine.progress),
            background: drawn.edgeLine.color,
          }}
        />
      ) : null}
      <div className="sl-content" style={{ top: ends, height: drawn.length, width: t, left: drawn.edgeLine ? 2 : 0 }}>
        {drawn.content}
      </div>
    </div>
  );
}

function Cell({
  variant,
  scene,
  silhouette,
  light,
}: {
  variant: Variant;
  scene: Scene;
  silhouette: Silhouette;
  light: boolean;
}) {
  return (
    <div className={`sl-screen${light ? " is-light" : ""}`}>
      <Strip variant={variant} scene={scene} silhouette={silhouette} />
    </div>
  );
}

export function SideLab() {
  useLocale();
  const params = new URLSearchParams(location.search);
  const only = params.get("sidelab");
  const shape = (params.get("shape") as Silhouette | null) ?? null;
  const variants = VARIANTS.filter((v) => !only || v.key === only);
  const shapes: Silhouette[] = shape ? [shape] : ["notch", "capsule"];
  return (
    <div className="sidelab">
      {variants.map((v) => (
        <section key={v.key} className="sl-board" data-variant={v.key}>
          <header>
            <h2>{v.name}</h2>
            <p>{v.blurb}</p>
          </header>
          {shapes.map((silhouette) => (
            <div key={silhouette} className="sl-row">
              <span className="sl-row-label">{silhouette === "notch" ? "Notch" : "Kapsuła"}</span>
              {SCENES.map((scene, i) => (
                <figure key={scene.key}>
                  <Cell variant={v} scene={scene} silhouette={silhouette} light={i % 4 === 3} />
                  <figcaption>{scene.label}</figcaption>
                </figure>
              ))}
            </div>
          ))}
        </section>
      ))}
    </div>
  );
}
