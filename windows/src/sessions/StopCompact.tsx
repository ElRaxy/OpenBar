// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Stop a session's turn, and compact its conversation, from the island (#309).
// Stop is held for half a second, so a stray click never stops anything.

import { useEffect, useRef, useState, type KeyboardEvent, type PointerEvent } from "react";
import { FoldVertical, Square } from "lucide-react";
import { bridge } from "../shared/bridge";
import { useLocale } from "../i18n";
import { S } from "./strings";
import { isWorking, type Session } from "./types";

export const HOLD_MS = 500;

/** A hold: `start` begins, `onDone` fires once `ms` has passed, and `cancel`
 *  (a release, a pointer leaving, a blur) ends it with nothing done. */
export function createHold(ms: number, onHolding: (on: boolean) => void, onDone: () => void) {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const cancel = () => {
    if (timer !== undefined) clearTimeout(timer);
    timer = undefined;
    onHolding(false);
  };
  const start = () => {
    if (timer !== undefined) return;
    onHolding(true);
    timer = setTimeout(() => {
      timer = undefined;
      onHolding(false);
      onDone();
    }, ms);
  };
  return { start, cancel };
}

/** Handlers that call `onDone` once the pointer or Enter/Space has been held for `ms`. */
export function useHold(onDone: () => void, ms = HOLD_MS) {
  const [holding, setHolding] = useState(false);
  const done = useRef(onDone);
  done.current = onDone;
  const hold = useRef<ReturnType<typeof createHold> | null>(null);
  hold.current ??= createHold(ms, setHolding, () => done.current());
  useEffect(() => () => hold.current?.cancel(), []);
  const { start, cancel } = hold.current;
  const bind = {
    // The row around the button opens the session on a click. A click
    // with no pointer behind it is a screen reader's Invoke, which can't
    // be held and is never a stray one: it stops at once.
    onClick: (e: { stopPropagation: () => void; detail: number }) => {
      e.stopPropagation();
      if (e.detail === 0) done.current();
    },
    onPointerDown: (e: PointerEvent) => {
      e.stopPropagation();
      if (e.button === 0) start();
    },
    onPointerUp: cancel,
    onPointerLeave: cancel,
    onPointerCancel: cancel,
    onBlur: cancel,
    onKeyDown: (e: KeyboardEvent) => {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        e.stopPropagation();
        if (!e.repeat) start();
      }
    },
    onKeyUp: (e: KeyboardEvent) => {
      if (e.key === "Enter" || e.key === " ") cancel();
    },
  };
  return { holding, bind };
}

/** Hold to stop the session's turn. Nothing is drawn where the island can't. */
export function StopButton({ session, variant }: { session: Session; variant: "row" | "page" }) {
  useLocale();
  const [failed, setFailed] = useState(false);
  const { holding, bind } = useHold(() => {
    setFailed(false);
    void bridge.sessions.stop(session.id).then((why) => setFailed(why !== null && why !== "idle"));
  });
  if (!session.canStop || !isWorking(session.phase)) return null;
  return (
    <>
      <button
        type="button"
        className={`s-stop is-${variant}${holding ? " is-holding" : ""}`}
        style={{ "--hold-ms": `${HOLD_MS}ms` } as React.CSSProperties}
        aria-label={S.stopHold}
        title={S.stopHold}
        {...bind}
      >
        <Square size={variant === "row" ? 9 : 10} fill="currentColor" strokeWidth={0} aria-hidden />
        {variant === "page" ? <span>{S.stop}</span> : null}
      </button>
      {failed && variant === "page" ? (
        <span className="s-stop-note is-failed" role="status">
          {S.stopFailed}
        </span>
      ) : null}
    </>
  );
}

/** "Stop it in its terminal", where the island can't press a key there. */
export function StopNote({ session }: { session: Session }) {
  useLocale();
  if (
    session.provider !== "claude" ||
    !isWorking(session.phase) ||
    session.canStop ||
    session.remote ||
    session.background
  )
    return null;
  return <span className="s-stop-note">{S.stopInTerminal}</span>;
}

/** What the page says after the person stopped a turn. */
export function StoppedMark({ session }: { session: Session }) {
  useLocale();
  if (!session.stoppedAt || isWorking(session.phase)) return null;
  return <span className="s-stop-note">{S.stoppedByYou}</span>;
}

/** Compact, with an optional note on what the summary should keep, while the session isn't working. */
export function CompactControl({ session }: { session: Session }) {
  useLocale();
  const [open, setOpen] = useState(false);
  const [text, setText] = useState("");
  const [state, setState] = useState<"idle" | "sending" | "failed">("idle");
  if (!session.canCompact) return null;
  const send = async () => {
    setState("sending");
    const why = await bridge.sessions.compact(session.id, text);
    if (why === null) {
      setText("");
      setOpen(false);
      setState("idle");
    } else {
      setState("failed");
    }
  };
  return (
    <div className="s-compact">
      {open ? (
        <form
          className="s-compact-form"
          onSubmit={(e) => {
            e.preventDefault();
            void send();
          }}
        >
          <input
            autoFocus
            className="s-compact-input"
            value={text}
            maxLength={1000}
            placeholder={S.compactInstructions}
            aria-label={S.compactInstructions}
            onChange={(e) => setText(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Escape") {
                e.stopPropagation();
                setOpen(false);
              }
            }}
          />
          <button type="submit" className="s-compact-go" disabled={state === "sending"}>
            {S.compact}
          </button>
        </form>
      ) : (
        <button
          type="button"
          className="s-compact-open"
          onClick={() => {
            setState("idle");
            setOpen(true);
          }}
        >
          <FoldVertical size={11} strokeWidth={2.4} aria-hidden />
          <span>{S.compact}</span>
        </button>
      )}
      {state === "failed" ? (
        <span className="s-stop-note is-failed" role="status">
          {S.stopFailed}
        </span>
      ) : null}
    </div>
  );
}
