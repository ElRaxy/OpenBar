import { invoke } from "@tauri-apps/api/core";
import { inTauri } from "../shared/bridge";

export interface TaskbarLayout {
  supported: boolean;
  reason: string;
  leftAligned: boolean;
  x: number;
  y: number;
  height: number;
  leftStart: number;
  leftEnd: number;
  rightStart: number;
  rightEnd: number;
  /** The taskbar's own theme on Windows; null where unknown. */
  lightTaskbar?: boolean | null;
}

export const unsupportedLayout: TaskbarLayout = {
  supported: false,
  reason: "",
  leftAligned: false,
  x: 0,
  y: 0,
  height: 0,
  leftStart: 0,
  leftEnd: 0,
  rightStart: 0,
  rightEnd: 0,
};

export async function probeTaskbar(primary = false): Promise<TaskbarLayout> {
  if (!inTauri) return unsupportedLayout;
  try {
    return await invoke<TaskbarLayout>("taskbar_probe", { primary });
  } catch {
    return unsupportedLayout;
  }
}

export type TaskbarSideChoice = "left" | "right";
export type TaskbarAlign = "apps" | "edge";

/** Most a widget may be shifted from its anchor, in CSS pixels. */
export const TASKBAR_OFFSET_MAX = 400;
/** The least free space that still takes the 40 px icon. */
export const TASKBAR_MIN_ROOM = 44;

/**
 * Where the widget sits in the probed taskbar, in CSS pixels of the display.
 * `side` picks the free space left or right of the app buttons; `align` puts
 * the widget against the app buttons or against the far end of that space
 * (Widgets on the left, the tray on the right); `offset` moves it away from
 * that anchor, never out of the free space.
 */
export function placeWidget(
  layout: TaskbarLayout,
  scale: number,
  side: TaskbarSideChoice,
  align: TaskbarAlign,
  offset: number,
  width: number,
) {
  const effectiveSide = layout.leftAligned ? "right" : side;
  const start = (effectiveSide === "left" ? layout.leftStart : layout.rightStart) / scale;
  const end = (effectiveSide === "left" ? layout.leftEnd : layout.rightEnd) / scale;
  // Six pixels from the buttons on each side, less when that alone would
  // leave no room for the 40 px icon.
  const margin = Math.max(2, Math.min(6, (end - start - width) / 2));
  const min = start + margin;
  const max = end - width - margin;
  // Against the apps: the slot's end on the left, its start on the right.
  const fromEnd = (effectiveSide === "left") === (align === "apps");
  const shift = Math.max(0, Math.min(TASKBAR_OFFSET_MAX, Number.isFinite(offset) ? offset : 0));
  const left = fromEnd ? max - shift : min + shift;
  return {
    side: effectiveSide,
    room: end - start,
    left: Math.max(min, Math.min(max, left)),
  };
}
