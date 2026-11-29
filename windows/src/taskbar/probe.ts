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
