// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint, MF DEV and the Openbar contributors

// Settings › Layout's screen: the person's own desktop (wallpaper, taskbar,
// clock) with the island on it at its real size and place. The island is
// dragged, clicked into place or moved with the arrow keys along any edge;
// the edges it can go to light up while it moves. The first visit plays a
// short demo of a hand taking it around the screen.

import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties, type PointerEvent } from "react";
import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { Hand, HandGrab, Move, Play } from "lucide-react";
import { useLocale } from "../i18n";
import { edgeLayoutGeometry, edgePath, outlineGeometry, restingSize } from "../island/geometry";
import type { IslandSettings } from "../island/settings";
import { restingSideSize } from "../island/views/SideStack";
import {
  constrainIslandPosition,
  insetUsableEdge,
  islandEdge,
  placeIsland,
  usableDisplayArea,
  type IslandEdge,
  type IslandPosition,
} from "../island/placement";
import type { Size } from "../island/motion";
import { onLinux } from "../shared/platform";
import { refreshDesktopLook, useDesktopLook, wallpaperLayout, type DesktopLook } from "./desktopLook";
import { demoFrame, demoSeen, edgeAt, markDemoSeen, perimeterOf, pointAt, type DemoFrame } from "./layoutDemo";
import { PreviewTaskbars } from "./PreviewTaskbar";
import { T } from "./strings";
import { Button, Segmented } from "./ui";

type Usable = ReturnType<typeof usableDisplayArea>;

interface Placed {
  position: IslandPosition;
  edge: IslandEdge;
  size: Size;
  left: number;
  top: number;
  path: string;
}

/** The island as it rests at `position`: the same shapes, sizes and gaps as the real one. */
export function placePreviewIsland(
  island: IslandSettings,
  position: IslandPosition,
  screen: Size,
  usable: Usable,
  previous?: IslandEdge,
): Placed {
  const constrained = constrainIslandPosition(position, screen, usable, previous);
  const edge = islandEdge(constrained, screen, usable);
  const side = edge === "left" || edge === "right";
  // A notch stays flat against any edge, a capsule floats off it.
  const geometry = edgeLayoutGeometry(
    {
      screen,
      devicePixelRatio: window.devicePixelRatio || 1,
      silhouette: island.silhouette,
      layout: island.layout,
      notchWidth: island.notchWidth,
      notchHeight: island.notchHeight,
      roundness: island.roundness,
      shoulderWidth: island.shoulderWidth,
      shoulderHeight: island.shoulderHeight,
      capsuleFit: island.capsuleFit,
    },
    edge,
  );
  const outline = edge === "top" ? geometry : outlineGeometry(geometry, island.silhouette);
  const horizontalSize = restingSize(geometry, island.idleContent !== "none");
  // Upright on a side edge, as long as the island's own resting strip there.
  const size = side ? restingSideSize(geometry, island.idleContent, horizontalSize) : horizontalSize;
  const placed = placeIsland(constrained, screen, size, insetUsableEdge(usable, edge, geometry.floatingDrop, screen));
  return { position: constrained, edge, size, left: placed.left, top: placed.top, path: edgePath(outline, size, edge) };
}

const MIDDLES: Record<IslandEdge, IslandPosition> = {
  top: { x: 0.5, y: 0 },
  right: { x: 1, y: 0.5 },
  bottom: { x: 0.5, y: 1 },
  left: { x: 0, y: 0.5 },
};

/** Where on the edges a point of the screen puts the island: its middle under the point, on the nearest edge. */
export function positionUnder(
  point: { x: number; y: number },
  screen: Size,
  usable: Usable,
  sizeOn: (edge: IslandEdge) => Size,
): IslandPosition {
  const width = Math.max(1, usable.right - usable.left);
  const height = Math.max(1, usable.bottom - usable.top);
  const edge = islandEdge({ x: (point.x - usable.left) / width, y: (point.y - usable.top) / height }, screen, usable);
  const size = sizeOn(edge);
  const along = (at: number, start: number, length: number, own: number) =>
    Math.min(1, Math.max(0, (at - start - own / 2) / Math.max(1, length - own)));
  const position =
    edge === "top" || edge === "bottom"
      ? { x: along(point.x, usable.left, width, size.width), y: edge === "top" ? 0 : 1 }
      : { x: edge === "left" ? 0 : 1, y: along(point.y, usable.top, height, size.height) };
  return constrainIslandPosition(position, screen, usable, edge);
}

/** The person's wallpaper as Windows lays it out, or a stand-in away from the app. */
function Wallpaper({ look, screen }: { look: DesktopLook | null; screen: Size }) {
  const [picture, setPicture] = useState<{ width: number; height: number } | null>(null);
  const source = look?.wallpaper ?? null;
  useEffect(() => {
    setPicture(null);
    if (!source) return;
    const image = new Image();
    image.onload = () => setPicture({ width: image.naturalWidth, height: image.naturalHeight });
    image.src = source;
  }, [source]);
  if (look) {
    const layout = wallpaperLayout(look.fit, picture, screen, window.devicePixelRatio || 1);
    return (
      <span
        className="st-island-wallpaper"
        style={{
          backgroundColor: look.color ?? "#000",
          backgroundImage: source ? `url("${source}")` : undefined,
          backgroundSize: layout.size,
          backgroundRepeat: layout.repeat,
          backgroundPosition: layout.position,
        }}
      />
    );
  }
  return (
    <svg className="st-island-wallpaper" viewBox="0 0 1600 900" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
      <defs>
        <radialGradient id="st-wp-sky" cx="0.62" cy="0.38" r="0.9">
          <stop offset="0" stopColor="#2b4fd6" />
          <stop offset="0.45" stopColor="#12236b" />
          <stop offset="1" stopColor="#050916" />
        </radialGradient>
        <linearGradient id="st-wp-fold-a" x1="0" y1="1" x2="1" y2="0">
          <stop offset="0" stopColor="#1a3bd1" stopOpacity="0" />
          <stop offset="0.55" stopColor="#3b6cff" stopOpacity="0.85" />
          <stop offset="1" stopColor="#9ec2ff" stopOpacity="0.9" />
        </linearGradient>
        <linearGradient id="st-wp-fold-b" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stopColor="#0d1f8a" stopOpacity="0.1" />
          <stop offset="0.6" stopColor="#2449e8" stopOpacity="0.75" />
          <stop offset="1" stopColor="#5d8bff" stopOpacity="0.6" />
        </linearGradient>
        <filter id="st-wp-soft" x="-10%" y="-10%" width="120%" height="120%">
          <feGaussianBlur stdDeviation="18" />
        </filter>
      </defs>
      <rect width="1600" height="900" fill="url(#st-wp-sky)" />
      <g filter="url(#st-wp-soft)">
        <path d="M180 900 C520 760 760 820 980 600 S1380 300 1600 260 V900Z" fill="url(#st-wp-fold-b)" />
        <path
          d="M520 900 C760 720 940 700 1100 520 S1420 240 1600 180 V420 C1430 470 1300 640 1120 780 S860 900 760 900Z"
          fill="url(#st-wp-fold-a)"
        />
      </g>
      <path
        d="M640 900 C860 760 1020 700 1160 560 S1440 300 1600 250"
        fill="none"
        stroke="#c6dbff"
        strokeOpacity="0.35"
        strokeWidth="3"
      />
    </svg>
  );
}

/** The four tracks the island slides along, the one it is on brighter. */
function EdgeTracks(props: { island: IslandSettings; screen: Size; usable: Usable; edge: IslandEdge }) {
  const { island, screen, usable, edge } = props;
  const gap = 6;
  const at = (side: IslandEdge) => placePreviewIsland(island, MIDDLES[side], screen, usable, side);
  const top = at("top");
  const bottom = at("bottom");
  // Top and bottom run the screen's width; the sides fit between them, so no two cross at a corner.
  const tracks = (Object.keys(MIDDLES) as IslandEdge[]).map((side) => {
    const placed = side === "top" ? top : side === "bottom" ? bottom : at(side);
    const vertical = side === "left" || side === "right";
    const x = vertical ? placed.left - gap : usable.left + gap;
    const y = vertical ? top.top + top.size.height + 2 * gap : placed.top - gap;
    const width = vertical ? placed.size.width + 2 * gap : usable.right - usable.left - 2 * gap;
    const height = vertical ? Math.max(0, bottom.top - 2 * gap - y) : placed.size.height + 2 * gap;
    return { side, x, y, width, height, radius: Math.min(width, height) / 2 };
  });
  return (
    <svg
      className="st-island-tracks"
      viewBox={`0 0 ${screen.width} ${screen.height}`}
      preserveAspectRatio="none"
      aria-hidden="true"
    >
      {tracks.map((track) => (
        <rect
          key={track.side}
          className={track.side === edge ? "is-current" : undefined}
          x={track.x}
          y={track.y}
          width={track.width}
          height={track.height}
          rx={track.radius}
          vectorEffect="non-scaling-stroke"
        />
      ))}
    </svg>
  );
}

interface Demo {
  home: number;
  elapsed: number;
  frame: DemoFrame;
}

/** A short wait before the demo, so the page has settled when the hand comes in. */
const DEMO_DELAY = 450;

export function PositionPreview({
  island,
  set,
}: {
  island: IslandSettings;
  set: (key: "position", value: IslandPosition) => void;
}) {
  useLocale();
  const look = useDesktopLook((state) => state.look);
  useEffect(() => refreshDesktopLook(), []);
  const reduceMotion = useReducedMotion() ?? false;
  const surface = useRef<HTMLDivElement>(null);
  const lastSave = useRef(0);
  const dragStart = useRef<{ x: number; y: number; position: IslandPosition; width: number; height: number } | null>(
    null,
  );
  const dragEdge = useRef<IslandEdge | null>(null);
  const [dragged, setDragged] = useState<IslandPosition | null>(null);
  const screen = { width: window.screen.width || 1920, height: window.screen.height || 1080 };
  const usable = usableDisplayArea(screen);
  const resting = placePreviewIsland(island, dragged ?? island.position, screen, usable, dragEdge.current ?? undefined);

  // The first visit shows the coach and plays the demo; "Show me how" plays it again.
  const [coach, setCoach] = useState(() => !demoSeen());
  const [demo, setDemo] = useState<Demo | null>(null);
  const [playing, setPlaying] = useState(() => !demoSeen());
  const home = perimeterOf(resting.position, resting.edge);
  const homeRef = useRef(home);
  homeRef.current = home;
  useEffect(() => {
    if (!playing) return;
    if (reduceMotion) {
      // No movement: the lit edges and the coach say it instead.
      markDemoSeen();
      return;
    }
    let frame = 0;
    let elapsed = -DEMO_DELAY;
    let last: number | null = null;
    const start = homeRef.current;
    const tick = (now: number) => {
      // A hidden window stops the clock rather than skipping the demo.
      elapsed += last === null ? 0 : Math.min(50, now - last);
      last = now;
      const shown = demoFrame(start, elapsed);
      setDemo(elapsed < 0 ? null : { home: start, elapsed, frame: shown });
      if (shown.done) {
        markDemoSeen();
        setDemo(null);
        setPlaying(false);
        return;
      }
      frame = requestAnimationFrame(tick);
    };
    frame = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(frame);
  }, [playing, reduceMotion]);

  const stopDemo = () => {
    if (!playing && !demo) return;
    markDemoSeen();
    setPlaying(false);
    setDemo(null);
  };
  const dismissCoach = () => {
    stopDemo();
    markDemoSeen();
    setCoach(false);
  };

  const shown = demo
    ? placePreviewIsland(island, pointAt(demo.frame.p), screen, usable, edgeAt(demo.frame.p))
    : resting;
  const previousShown = useRef({ edge: shown.edge, size: shown.size });
  const smoothPosition =
    !demo &&
    previousShown.current.edge === shown.edge &&
    previousShown.current.size.width === shown.size.width &&
    previousShown.current.size.height === shown.size.height;
  useLayoutEffect(() => {
    previousShown.current = { edge: shown.edge, size: shown.size };
  });

  const sizeOn = (edge: IslandEdge) => placePreviewIsland(island, MIDDLES[edge], screen, usable, edge).size;
  const toScreen = (clientX: number, clientY: number) => {
    const bounds = surface.current?.getBoundingClientRect();
    if (!bounds) return null;
    return {
      x: ((clientX - bounds.left) * screen.width) / bounds.width,
      y: ((clientY - bounds.top) * screen.height) / bounds.height,
    };
  };
  const update = (clientX: number, clientY: number, save: boolean) => {
    const bounds = surface.current?.getBoundingClientRect();
    const start = dragStart.current;
    if (!bounds || !start) return;
    const next = constrainIslandPosition(
      {
        x:
          start.position.x +
          ((clientX - start.x) * screen.width) / bounds.width / Math.max(1, usable.right - usable.left - start.width),
        y:
          start.position.y +
          ((clientY - start.y) * screen.height) /
            bounds.height /
            Math.max(1, usable.bottom - usable.top - start.height),
      },
      screen,
      usable,
      dragEdge.current ?? undefined,
    );
    dragEdge.current = islandEdge(next, screen, usable);
    setDragged(next);
    if (save) set("position", next);
  };
  const beginDrag = (event: PointerEvent, from: IslandPosition, edge: IslandEdge, size: Size) => {
    dragStart.current = { x: event.clientX, y: event.clientY, position: from, width: size.width, height: size.height };
    dragEdge.current = edge;
    surface.current?.setPointerCapture(event.pointerId);
  };
  const endDrag = () => {
    dragStart.current = null;
    dragEdge.current = null;
    setDragged(null);
  };
  /** The arrow keys go around the screen, clockwise or back. */
  const nudge = (key: string, fine: boolean) => {
    const forward: Record<IslandEdge, string> = {
      top: "ArrowRight",
      right: "ArrowDown",
      bottom: "ArrowLeft",
      left: "ArrowUp",
    };
    const back: Record<IslandEdge, string> = {
      top: "ArrowLeft",
      right: "ArrowUp",
      bottom: "ArrowRight",
      left: "ArrowDown",
    };
    const direction = forward[resting.edge] === key ? 1 : back[resting.edge] === key ? -1 : 0;
    if (!direction) return false;
    const p = home + direction * (fine ? 0.02 : 0.1);
    set("position", constrainIslandPosition(pointAt(p), screen, usable, edgeAt(p)));
    return true;
  };

  const percent = (value: number, of: number) => `${(100 * value) / of}%`;
  const hand = demo
    ? (() => {
        const cx = shown.left + shown.size.width / 2;
        const cy = shown.top + shown.size.height / 2;
        const reach = demo.frame.reach;
        return {
          left: percent(cx + (screen.width * 0.56 - cx) * reach, screen.width),
          top: percent(cy + (screen.height * 0.62 - cy) * reach, screen.height),
          opacity: demo.frame.hand,
          grabbing: demo.frame.grabbing,
        };
      })()
    : null;
  const tracksLit = !!demo?.frame.edges || dragged !== null || (coach && reduceMotion);
  const islandStyle: CSSProperties = {
    left: percent(shown.left, screen.width),
    top: percent(shown.top, screen.height),
    width: percent(shown.size.width, screen.width),
    height: percent(shown.size.height, screen.height),
  };
  const edgeOptions: { value: IslandEdge; label: string }[] = [
    { value: "top", label: T.layout.edgeTop },
    { value: "bottom", label: T.layout.edgeBottom },
    { value: "left", label: T.layout.edgeLeft },
    { value: "right", label: T.layout.edgeRight },
  ];

  return (
    <div className="st-island-position">
      <div
        className="st-island-display"
        // The screen is at most 920 px wide and about half the window tall; the bezel adds 2 × 7 px.
        style={{ maxWidth: `min(934px, calc(clamp(156px, 54dvh, 360px) * ${screen.width / screen.height} + 14px))` }}
      >
        <div
          className={`st-island-monitor${tracksLit ? " is-tracks-lit" : ""}${dragged ? " is-dragging" : ""}`}
          ref={surface}
          style={{ aspectRatio: `${screen.width} / ${screen.height}` }}
          onPointerDown={(event) => {
            // A click anywhere on the screen puts the island on the nearest edge there, and a drag can go on from it.
            if (event.button !== 0 || (event.target as Element).closest(".st-island-drag, .st-layout-coach")) return;
            const point = toScreen(event.clientX, event.clientY);
            if (!point) return;
            event.preventDefault();
            dismissCoach();
            const next = positionUnder(point, screen, usable, sizeOn);
            const placed = placePreviewIsland(island, next, screen, usable, islandEdge(next, screen, usable));
            setDragged(placed.position);
            set("position", placed.position);
            beginDrag(event, placed.position, placed.edge, placed.size);
          }}
          onPointerMove={(event) => {
            if (!event.currentTarget.hasPointerCapture(event.pointerId)) return;
            const save = performance.now() - lastSave.current > 50;
            update(event.clientX, event.clientY, save);
            if (save) lastSave.current = performance.now();
          }}
          onPointerUp={(event) => {
            if (!event.currentTarget.hasPointerCapture(event.pointerId)) return;
            update(event.clientX, event.clientY, true);
            event.currentTarget.releasePointerCapture(event.pointerId);
            endDrag();
          }}
          onPointerCancel={endDrag}
        >
          <Wallpaper look={look} screen={screen} />
          <PreviewTaskbars
            screen={screen}
            usable={usable}
            linux={onLinux()}
            look={
              look
                ? {
                    align: look.taskbarAlign,
                    light: look.lightTaskbar,
                    search: look.search,
                    locale: look.locale ?? undefined,
                  }
                : undefined
            }
          />
          <EdgeTracks island={island} screen={screen} usable={usable} edge={shown.edge} />
          <button
            type="button"
            className={`st-island-drag is-${shown.edge}${smoothPosition ? " is-position-moving" : ""}${demo?.frame.grabbing ? " is-held" : ""}`}
            aria-label={T.layout.dragIsland}
            aria-keyshortcuts="ArrowLeft ArrowRight ArrowUp ArrowDown"
            style={islandStyle}
            onPointerDown={(event) => {
              if (event.button !== 0) return;
              event.preventDefault();
              dismissCoach();
              beginDrag(event, resting.position, resting.edge, resting.size);
            }}
            onKeyDown={(event) => {
              if (nudge(event.key, event.shiftKey)) {
                event.preventDefault();
                dismissCoach();
              }
            }}
          >
            <svg viewBox={`0 0 ${shown.size.width} ${shown.size.height}`} preserveAspectRatio="none" aria-hidden="true">
              <path
                d={shown.path}
                fill="#050507"
                stroke={island.outline ? "#aaa" : "rgba(255, 255, 255, 0.32)"}
                strokeWidth={island.outline ? 2 : 1}
                vectorEffect="non-scaling-stroke"
              />
            </svg>
          </button>
          {hand ? (
            <span
              className={`st-layout-hand is-${shown.edge}${hand.grabbing ? " is-grabbing" : ""}`}
              style={{ left: hand.left, top: hand.top, opacity: hand.opacity }}
              aria-hidden="true"
            >
              {hand.grabbing ? <HandGrab strokeWidth={1.75} /> : <Hand strokeWidth={1.75} />}
            </span>
          ) : null}
          <AnimatePresence>
            {coach ? (
              <motion.div
                className="st-layout-coach"
                role="status"
                initial={reduceMotion ? false : { opacity: 0, y: 8, scale: 0.98 }}
                animate={{ opacity: 1, y: 0, scale: 1 }}
                exit={reduceMotion ? { opacity: 0 } : { opacity: 0, y: 4, scale: 0.98 }}
                transition={{ duration: 0.28, ease: [0.16, 1, 0.3, 1] }}
              >
                <span className="st-layout-coach-icon" aria-hidden="true">
                  <Move size={16} />
                </span>
                <span className="st-layout-coach-text">
                  <strong>{T.layout.coachTitle}</strong>
                  <span>{T.layout.coachBody}</span>
                </span>
                <button type="button" className="st-layout-coach-done" onClick={dismissCoach}>
                  {T.layout.coachDone}
                </button>
              </motion.div>
            ) : null}
          </AnimatePresence>
        </div>
      </div>
      <p className="st-island-position-hint">{T.layout.positionHint}</p>
      <div className="st-island-position-footer">
        <Segmented<IslandEdge>
          label={T.layout.screenEdge}
          value={resting.edge}
          onChange={(edge) => {
            dismissCoach();
            set("position", MIDDLES[edge]);
          }}
          options={edgeOptions}
        />
        <span className="st-island-position-actions">
          <button
            type="button"
            className="st-link-button"
            onClick={() => {
              setCoach(false);
              setDemo(null);
              setPlaying(false);
              // A fresh start, from where the island is now.
              requestAnimationFrame(() => (reduceMotion ? setCoach(true) : setPlaying(true)));
            }}
          >
            <Play size={14} aria-hidden="true" />
            {T.layout.showMeHow}
          </button>
          <Button onClick={() => set("position", { x: 0.5, y: 0 })}>{T.layout.restorePosition}</Button>
        </span>
      </div>
    </div>
  );
}
