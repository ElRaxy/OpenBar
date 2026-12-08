// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

// A notice or a question from `openbar notify`, `openbar ask`, a script or
// an MCP client (#410): a row of its own in the Sessions list, beside the
// sessions (the Mac's NotchIslandNoticeRow).

import { BellOff, Bell, Check, X } from "lucide-react";
import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { useLocale } from "../i18n";
import { projectColor, WAITING_TINT } from "./format";
import { age, byline, choiceLabel, countdown, heading, useExternal, type ExternalItem } from "./external";
import { S } from "./strings";

/** The level's color, and a question's amber. */
export const EXTERNAL_TINT = {
  info: "rgb(107, 163, 255)",
  success: "rgb(92, 214, 133)",
  error: "rgb(255, 117, 107)",
  question: WAITING_TINT,
} as const;

export function externalTint(item: ExternalItem): string {
  return item.kind === "question" ? EXTERNAL_TINT.question : EXTERNAL_TINT[item.level];
}

/** The leading mark: a bell, a tick or "!" in the level's color, "?" for a question. */
function Badge({ item }: { item: ExternalItem }) {
  const tint = externalTint(item);
  const glyph =
    item.kind === "question" ? (
      <span className="s-ext-glyph">?</span>
    ) : item.level === "success" ? (
      <Check size={11} strokeWidth={3} />
    ) : item.level === "error" ? (
      <span className="s-ext-glyph">!</span>
    ) : (
      <Bell size={11} strokeWidth={2.6} />
    );
  return (
    <span
      className="s-ext-badge"
      style={{ color: tint, background: `color-mix(in srgb, ${tint} 16%, transparent)` }}
      aria-hidden
    >
      {glyph}
    </span>
  );
}

/** The choices: No and Yes as the sessions' deny and allow, any others as plain pills. */
function Choices({ item }: { item: ExternalItem }) {
  const answer = useExternal((s) => s.answer);
  return (
    <div className="s-ext-options" role="group" aria-label={heading(item)}>
      {/* No before Yes, as the sessions' Deny before Allow. */}
      {(item.yesNo ? [...item.options].reverse() : item.options).map((choice) => {
        const role = item.yesNo ? (choice.toLowerCase() === "yes" ? "is-allow" : "is-deny") : "is-plain";
        return (
          <button
            key={choice}
            type="button"
            className={`s-ext-choice ${role}`}
            onClick={(e) => {
              e.stopPropagation();
              void answer(item.id, choice);
            }}
          >
            {role === "is-allow" ? <Check size={11} strokeWidth={3} aria-hidden /> : null}
            {role === "is-deny" ? <X size={11} strokeWidth={3} aria-hidden /> : null}
            {choiceLabel(item, choice)}
          </button>
        );
      })}
    </div>
  );
}

export function ExternalRow({
  item,
  now,
  inProject = false,
}: {
  item: ExternalItem;
  now: number;
  inProject?: boolean;
}) {
  useLocale();
  const answer = useExternal((s) => s.answer);
  const question = item.kind === "question";
  const title = heading(item);
  const by = byline(item);
  const tag = !inProject && item.projectName ? item.projectName : null;
  const color = tag ? projectColor(tag) : "";
  const clock = question && item.deadline !== undefined ? countdown(item.deadline, now) : age(item.at, now);
  const dismiss = () => void answer(item.id, null);
  const muted = item.quiet?.mode === "mute";
  return (
    <div
      className={`s-row s-ext is-${item.kind}${question ? " is-waiting" : ""}${muted ? " is-quiet" : ""}`}
      role={question ? "group" : "button"}
      tabIndex={question ? undefined : 0}
      aria-label={[question ? S.externalQuestion : S.externalNotice, title, by, tag, item.text]
        .filter(Boolean)
        .join(", ")}
      // A notice is read and gone: a click clears it.
      onClick={question ? undefined : dismiss}
      onKeyDown={question ? undefined : (e) => (e.key === "Enter" || e.key === " ") && dismiss()}
    >
      <Badge item={item} />
      <div className="s-row-text">
        <div className="s-row-line1">
          <span className="s-row-title">
            <span className="s-row-name">{title}</span>
            {by ? <span className="s-ext-by">· {by}</span> : null}
            {muted ? (
              <span className="s-quiet-mark" role="img" aria-label={S.quietMutedByFolder} title={S.quietMutedByFolder}>
                <BellOff size={11} strokeWidth={2.4} />
              </span>
            ) : null}
          </span>
          <span className="s-clock" style={question ? { color: WAITING_TINT } : undefined}>
            {clock}
          </span>
          <button
            type="button"
            className="s-ext-close"
            aria-label={S.externalDismiss}
            title={S.externalDismiss}
            onClick={(e) => {
              e.stopPropagation();
              dismiss();
            }}
          >
            <X size={10} strokeWidth={2.8} />
          </button>
        </div>
        {tag || item.text ? (
          <div className="s-ext-line2">
            {tag ? (
              <span className="s-tag" style={{ color, background: `color-mix(in srgb, ${color} 16%, transparent)` }}>
                {tag}
              </span>
            ) : null}
            {item.text ? <span className="s-ext-text">{item.text}</span> : null}
          </div>
        ) : null}
        {question ? <Choices item={item} /> : null}
      </div>
    </div>
  );
}

/** Spring(response 0.35, damping 0.85), as the sessions' rows move. */
const SPRING = { type: "spring", stiffness: 322.3, damping: 30.5 } as const;

/** Notices and questions in a list, coming in from the top and fading out. */
export function ExternalRows({
  items,
  now,
  inProject = false,
}: {
  items: readonly ExternalItem[];
  now: number;
  inProject?: boolean;
}) {
  const reduce = useReducedMotion();
  return (
    <AnimatePresence initial={false}>
      {items.map((item) => (
        <motion.div
          key={item.id}
          layout={reduce ? false : "position"}
          transition={reduce ? { duration: 0.15 } : SPRING}
          initial={reduce ? { opacity: 0 } : { opacity: 0, y: -8 }}
          animate={{ opacity: 1, y: 0 }}
          exit={
            reduce
              ? { opacity: 0, transition: { duration: 0.12 } }
              : { opacity: 0, scale: 0.98, transition: { duration: 0.16 } }
          }
        >
          <ExternalRow item={item} now={now} inProject={inProject} />
        </motion.div>
      ))}
    </AnimatePresence>
  );
}
