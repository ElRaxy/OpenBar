// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// What a turn left behind (#404; NotchSessionHandoffView.swift): one line of
// chips above the last reply, for the files the turn changed, the checks it
// ran and what is still open. The service builds it on the machine from tool
// names, paths, commands and exit codes; the reply is read for open items
// only with previews on.

import {
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  CircleCheck,
  CircleDashed,
  CircleHelp,
  CircleX,
  FileText,
} from "lucide-react";
import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { type CSSProperties, type ReactNode, useState } from "react";
import { useLocale } from "../i18n";
import { FileDiffView } from "./FileDiffView";
import { FINISHED_TINT, openCount, WAITING_TINT } from "./format";
import { S } from "./strings";
import type { CheckOutcome, Handoff, HandoffCheck, HandoffOpen, Session } from "./types";
import "./handoff.css";

/** Open work reads in the color of a session that waits on the person. */
export const OPEN_TINT = WAITING_TINT;
const FAIL_TINT = "#ff453a";

function CheckIcon({ outcome, size }: { outcome: CheckOutcome; size: number }) {
  const reduce = useReducedMotion();
  const Icon =
    outcome === "running"
      ? CircleDashed
      : outcome === "failed"
        ? CircleX
        : outcome === "passed"
          ? CircleCheck
          : CircleHelp;
  const color = outcome === "failed" ? FAIL_TINT : outcome === "passed" ? FINISHED_TINT : "rgba(255,255,255,.45)";
  return (
    <AnimatePresence initial={false} mode="popLayout">
      <motion.span
        key={outcome}
        className={`s-handoff-check-icon${outcome === "running" ? " is-running" : ""}`}
        style={{ color }}
        aria-hidden
        initial={reduce ? { opacity: 0 } : { opacity: 0, scale: 0.4 }}
        animate={reduce ? { opacity: 1 } : { opacity: 1, scale: 1 }}
        exit={reduce ? { opacity: 0 } : { opacity: 0, scale: 0.6 }}
        transition={reduce ? { duration: 0.12 } : { type: "spring", stiffness: 520, damping: 22 }}
      >
        <Icon size={size} strokeWidth={2.6} />
      </motion.span>
    </AnimatePresence>
  );
}

/** "2 open", rolling when the count changes. */
export function OpenCount({ n }: { n: number }) {
  useLocale();
  const reduce = useReducedMotion();
  return (
    <span className="s-open-count" style={{ color: OPEN_TINT }} role="status" aria-atomic="true">
      <AnimatePresence initial={false} mode="popLayout">
        <motion.span
          key={n}
          initial={reduce ? { opacity: 0 } : { opacity: 0, y: 6 }}
          animate={reduce ? { opacity: 1 } : { opacity: 1, y: 0 }}
          exit={reduce ? { opacity: 0 } : { opacity: 0, y: -6 }}
          transition={reduce ? { duration: 0.12 } : { type: "spring", stiffness: 420, damping: 30 }}
        >
          {S.handoffOpen(n)}
        </motion.span>
      </AnimatePresence>
    </span>
  );
}

/** The " · 2 open" after a finished session's status. */
export function OpenMark({ session }: { session: Session }) {
  const n = openCount(session);
  if (!n) return null;
  return (
    <span className="s-open-mark">
      <span aria-hidden> · </span>
      <OpenCount n={n} />
    </span>
  );
}

const checkText = (check: HandoffCheck) => check.label ?? S.handoffKind(check.kind);

/** An open item in words: the agent's own, or for a failed check its kind ("Lint failed"),
 *  with the command after it when previews are on (NotchSessionHandoffView.swift). */
export function openText(item: HandoffOpen, handoff: Handoff, i: number): { text: string; command?: string } {
  if (item.source !== "check") return { text: item.text ?? S.handoffOpenTask };
  const failed = handoff.checks.filter((c) => c.outcome === "failed");
  const check =
    failed.findLast((c) => !!item.text && c.label === item.text) ??
    // Without previews the failed checks keep their kind, in the open list's order.
    failed[handoff.open.slice(0, i).filter((o) => o.source === "check").length];
  return { text: S.handoffCheck(S.handoffKind(check?.kind ?? "test"), "failed"), command: item.text };
}

/** The agent's words with its `code` spans in mono, as the reply shows them;
 *  an odd backtick leaves the words as written. */
export function InlineCode({ text }: { text: string }) {
  const parts = text.split("`");
  if (parts.length < 2 || parts.length % 2 === 0) return <>{text}</>;
  return (
    <>
      {parts.map((part, i) =>
        !part ? null : i % 2 ? (
          <code key={i} className="s-handoff-code is-mono">
            {part}
          </code>
        ) : (
          <span key={i}>{part}</span>
        ),
      )}
    </>
  );
}

/** A chip that comes in after the ones before it. */
function Enter({ i, children }: { i: number; children: ReactNode }) {
  const reduce = useReducedMotion();
  return (
    <motion.span
      className="s-handoff-enter"
      {...(reduce
        ? {}
        : {
            initial: { opacity: 0, y: 6, scale: 0.96 },
            animate: { opacity: 1, y: 0, scale: 1 },
            transition: { delay: 0.04 + i * 0.05, type: "spring" as const, stiffness: 380, damping: 28 },
          })}
    >
      {children}
    </motion.span>
  );
}

/** The turn's chips; `whole` shows the whole session's files and checks instead, without the open list. */
export function HandoffBlock({
  session,
  onDiff,
  whole = false,
}: {
  session: Session;
  onDiff?: () => void;
  whole?: boolean;
}) {
  useLocale();
  const reduce = useReducedMotion();
  const [open, setOpen] = useState(false);
  const handoff = whole ? session.sessionHandoff : session.handoff;
  // Opening the page turns a finished session idle; its last turn's handoff stays.
  if (!handoff || (session.phase !== "finished" && session.phase !== "idle")) return null;
  if (whole && !handoff.changedCount && !handoff.checks.length) return null;
  const canDiff = !whole && !!onDiff && !!handoff.diffs?.length;
  const files = (
    <>
      <FileText size={9} strokeWidth={2.6} aria-hidden />
      <span>{S.handoffFiles(handoff.changedCount)}</span>
      {handoff.added > 0 ? <span className="p-plus">+{handoff.added}</span> : null}
      {handoff.removed > 0 ? <span className="p-minus">−{handoff.removed}</span> : null}
      {canDiff ? <ChevronRight size={9} className="s-handoff-chevron" aria-hidden /> : null}
    </>
  );
  const chips: { key: string; node: ReactNode }[] = [];
  if (handoff.changedCount > 0)
    chips.push({
      key: "files",
      node: canDiff ? (
        <button
          type="button"
          className="s-tool-chip s-handoff-chip is-button"
          onClick={onDiff}
          title={S.handoffShowChanges}
        >
          {files}
        </button>
      ) : (
        <span className="s-tool-chip s-handoff-chip">{files}</span>
      ),
    });
  if (!whole && !handoff.checks.length)
    chips.push({
      key: "none",
      node: <span className="s-tool-chip s-handoff-chip is-quiet">{S.handoffNothingChecked}</span>,
    });
  handoff.checks.forEach((check, i) =>
    chips.push({
      key: `check:${i}:${check.kind}`,
      node: (
        <span
          className="s-tool-chip s-handoff-chip"
          title={check.label}
          aria-label={S.handoffCheck(checkText(check), check.outcome)}
        >
          <CheckIcon outcome={check.outcome} size={9} />
          <span>{S.handoffKind(check.kind)}</span>
        </span>
      ),
    }),
  );
  if (!whole && handoff.openCount > 0)
    chips.push({
      key: "open",
      node: (
        <button
          type="button"
          className="s-tool-chip s-handoff-chip is-button is-open"
          style={{ "--h-open": OPEN_TINT } as CSSProperties}
          onClick={() => setOpen(!open)}
          aria-expanded={open}
        >
          <span className="s-handoff-dot" aria-hidden />
          <OpenCount n={handoff.openCount} />
          <ChevronDown size={9} className={`s-handoff-chevron${open ? " is-open" : ""}`} aria-hidden />
        </button>
      ),
    });
  return (
    <div className="s-section s-handoff">
      <div className="s-section-title">{whole ? S.handoffSession : S.handoffTitle}</div>
      <div className="s-handoff-chips">
        {chips.map((chip, i) => (
          <Enter key={chip.key} i={i}>
            {chip.node}
          </Enter>
        ))}
      </div>
      <AnimatePresence initial={false}>
        {open && handoff.open.length ? (
          <motion.ul
            className="s-handoff-open"
            aria-label={S.handoffOpenItems}
            style={{ "--h-open": OPEN_TINT } as CSSProperties}
            initial={reduce ? { opacity: 0 } : { opacity: 0, y: -4 }}
            animate={reduce ? { opacity: 1 } : { opacity: 1, y: 0 }}
            exit={reduce ? { opacity: 0 } : { opacity: 0, y: -4 }}
            transition={{ duration: 0.18, ease: [0.22, 1, 0.36, 1] }}
          >
            {handoff.open.map((item, i) => {
              const { text, command } = openText(item, handoff, i);
              return (
                <li key={`${item.source}:${i}`}>
                  <span className={`s-handoff-dot is-${item.source}`} aria-hidden />
                  <span>
                    <InlineCode text={text} />
                    {command ? <span className="s-handoff-command is-mono"> {command}</span> : null}
                  </span>
                </li>
              );
            })}
          </motion.ul>
        ) : null}
      </AnimatePresence>
    </div>
  );
}

/** The turn's changes, file by file; Escape or the back button returns to the session. */
export function TurnDiffPage({ handoff, onBack }: { handoff: Handoff; onBack: () => void }) {
  useLocale();
  const reduce = useReducedMotion();
  return (
    <motion.div
      className="s-turn-diff"
      onKeyDown={(e) => {
        if (e.key !== "Escape") return;
        e.stopPropagation();
        onBack();
      }}
      initial={reduce ? { opacity: 0 } : { opacity: 0, x: 24 }}
      animate={reduce ? { opacity: 1 } : { opacity: 1, x: 0 }}
      transition={reduce ? { duration: 0.12 } : { type: "spring", stiffness: 420, damping: 36 }}
    >
      <div className="s-turn-diff-band">
        <button type="button" className="s-turn-diff-back" onClick={onBack} aria-label={S.back} autoFocus>
          <ChevronLeft size={14} strokeWidth={2.5} />
          <span>{S.handoffTurnChanges}</span>
        </button>
        <span className="s-turn-diff-counts">
          <span>{S.handoffFiles(handoff.changedCount)}</span>
          {handoff.added > 0 ? <span className="p-plus">+{handoff.added}</span> : null}
          {handoff.removed > 0 ? <span className="p-minus">−{handoff.removed}</span> : null}
        </span>
      </div>
      <FileDiffView diffs={handoff.diffs ?? []} />
    </motion.div>
  );
}
