// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

// What a session left running (#440): its dev servers and other commands,
// with the ports they listen on, how long they have run, and Stop, held like
// stopping a turn so a stray click ends nothing.

import { useState } from "react";
import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { openUrl } from "@tauri-apps/plugin-opener";
import { Square, TerminalSquare } from "lucide-react";
import { bridge, inTauri } from "../shared/bridge";
import { SPRING_DISCLOSURE } from "../shared/ui/motionKit";
import { t, tf, useLocale } from "../i18n";
import { HOLD_MS, useHold } from "./StopCompact";
import { clock } from "./format";
import type { RunningTask, Session } from "./types";

export function openPort(port: number) {
  const address = `http://localhost:${port}`;
  void (inTauri ? openUrl(address) : window.open(address));
}

/** The row's mark: the port when one command serves one, else how many run. */
export function runningMark(session: Session): { text: string; port?: number } | null {
  const tasks = session.running ?? [];
  if (tasks.length === 0) return null;
  const port = tasks.length === 1 ? tasks[0]!.ports?.[0] : undefined;
  return port !== undefined ? { text: `:${port}`, port } : { text: tf("windows.sessions.runningCount", tasks.length) };
}

/** On a session's row, a small mark while it has something running (#440);
 *  a lone port opens in the browser from there. */
export function RunningMark({ session }: { session: Session }) {
  useLocale();
  const mark = runningMark(session);
  if (!mark) return null;
  const title = (session.running ?? [])
    .map((task) => [task.command, ...(task.ports ?? []).map((p) => `:${p}`)].join(" "))
    .join("\n");
  const port = mark.port;
  return (
    <span
      className={`s-running-mark${port !== undefined ? " is-port" : ""}`}
      title={title}
      role={port !== undefined ? "link" : undefined}
      aria-label={port !== undefined ? tf("windows.sessions.runningOpenPort", `localhost:${port}`) : undefined}
      tabIndex={port !== undefined ? 0 : undefined}
      onClick={
        port !== undefined
          ? (e) => {
              e.stopPropagation();
              openPort(port);
            }
          : undefined
      }
      onKeyDown={
        port !== undefined
          ? (e) => {
              if (e.key !== "Enter") return;
              e.stopPropagation();
              openPort(port);
            }
          : undefined
      }
    >
      <span className="s-running-dot" aria-hidden />
      {mark.text}
    </span>
  );
}

export function RunningSection({ session, now }: { session: Session; now: number }) {
  useLocale();
  const reduceMotion = useReducedMotion();
  const tasks = session.running ?? [];
  if (tasks.length === 0) return null;
  return (
    <div className="s-section s-running">
      <div className="s-section-title">{t("windows.sessions.running")}</div>
      <AnimatePresence initial={false}>
        {tasks.map((task) => (
          <motion.div
            key={task.id}
            layout={!reduceMotion}
            initial={{ opacity: 0, height: 0 }}
            animate={{ opacity: 1, height: "auto" }}
            exit={{ opacity: 0, height: 0 }}
            transition={reduceMotion ? { duration: 0 } : SPRING_DISCLOSURE}
          >
            <RunningRow session={session} task={task} now={now} />
          </motion.div>
        ))}
      </AnimatePresence>
    </div>
  );
}

function RunningRow({ session, task, now }: { session: Session; task: RunningTask; now: number }) {
  const [failed, setFailed] = useState(false);
  const [stopping, setStopping] = useState(false);
  const { holding, bind } = useHold(() => {
    setFailed(false);
    setStopping(true);
    void bridge.sessions.stopRunning(session.id, task.id).then((why) => {
      setStopping(false);
      setFailed(why !== null && why !== "missing");
    });
  });
  return (
    <div className={`s-running-row${stopping ? " is-stopping" : ""}`}>
      <TerminalSquare size={11} className="s-running-icon" aria-hidden />
      <span className="s-running-command" title={task.command}>
        {task.command}
      </span>
      {(task.ports ?? []).map((port) => (
        <a
          key={port}
          className="s-running-port"
          href={`http://localhost:${port}`}
          title={tf("windows.sessions.runningOpenPort", `localhost:${port}`)}
          onClick={(e) => {
            e.preventDefault();
            e.stopPropagation();
            openPort(port);
          }}
        >
          :{port}
        </a>
      ))}
      <time className="s-running-time">{clock(now - task.started)}</time>
      {task.guess ? (
        <span
          className="s-running-guess"
          role="img"
          aria-label={t("windows.sessions.runningGuess")}
          title={t("windows.sessions.runningGuess")}
        >
          ?
        </span>
      ) : (
        <button
          type="button"
          className={`s-running-stop${holding ? " is-holding" : ""}${failed ? " is-failed" : ""}`}
          style={{ "--hold-ms": `${HOLD_MS}ms` } as React.CSSProperties}
          aria-label={t("windows.sessions.runningStop")}
          title={failed ? t("windows.sessions.runningStopFailed") : t("windows.sessions.runningStopHold")}
          disabled={stopping}
          {...bind}
        >
          <Square size={8} fill="currentColor" strokeWidth={0} aria-hidden />
        </button>
      )}
    </div>
  );
}
