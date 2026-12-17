// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// Continue after the limit resets (#511): the card on the page of a session
// the plan's limit stopped, and the small mark on its row. The service plans
// and sends the reply (limit_resume.rs); this only shows it and flips the
// switch. Kept in step with NotchSessionLimitResume.swift on the Mac.

import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { RotateCw } from "lucide-react";
import { t, tf, useLocale } from "../i18n";
import { bridge } from "../shared/bridge";
import { SPRING_DISCLOSURE } from "../shared/ui/motionKit";
import { LIMITED_TINT } from "./format";
import { resetText } from "./limits";
import type { AutoContinue, Session } from "./types";
import { useNow } from "./useNow";

const QUICK_FADE = { duration: 0.12 };

/** Time left as a clock: 4:05, or 1:02:09 past an hour. */
export function countdown(seconds: number): string {
  const s = Math.max(0, Math.ceil(seconds));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const pad = (n: number) => String(n).padStart(2, "0");
  return h > 0 ? `${h}:${pad(m)}:${pad(s % 60)}` : `${m}:${pad(s % 60)}`;
}

/** Time left in whole minutes, rounded up: 16 min, or 1 hr, 5 min. Under the
 *  card's "Continue at 15:55" a clock like 16:00 read as another time. */
export function minutesLeft(seconds: number, locale: string): string {
  const minutes = Number.isFinite(seconds) ? Math.max(1, Math.ceil(seconds / 60)) : 1;
  const unit = (value: number, name: "hour" | "minute") =>
    new Intl.NumberFormat(locale, { style: "unit", unit: name, unitDisplay: "short" }).format(value);
  const h = Math.floor(minutes / 60);
  const m = minutes % 60;
  const parts = [...(h > 0 ? [unit(h, "hour")] : []), ...(m > 0 ? [unit(m, "minute")] : [])];
  return new Intl.ListFormat(locale, { type: "unit", style: "short" }).format(parts);
}

/** What the card says under its title, by state. */
export function resumeNote(resume: AutoContinue, now: number, locale: string): string | null {
  switch (resume.state) {
    case "scheduled":
      return resume.on ? tf("windows.sessions.continueIn", minutesLeft(resume.dueAt - now, locale)) : null;
    case "sending":
      return t("windows.sessions.continueSending");
    case "continued":
      return resume.late
        ? tf("windows.sessions.continuedLate", resetText(resume.sentAt ?? now, now, locale))
        : tf("windows.sessions.continued", resetText(resume.sentAt ?? now, now, locale));
    case "gaveUp":
      return t("windows.sessions.continueGaveUp");
    case "failed":
      return t("windows.sessions.continueFailed");
  }
}

/** The card on the session's page. */
export function ContinueCard({ session }: { session: Session }) {
  const reduce = useReducedMotion();
  return (
    <AnimatePresence initial={false}>
      {session.autoContinue ? (
        <motion.div
          key="continue"
          className="s-continue-wrap"
          // Reduced motion keeps the change and drops the movement: no growing, a short fade.
          initial={reduce ? { opacity: 0 } : { height: 0, opacity: 0 }}
          animate={reduce ? { opacity: 1 } : { height: "auto", opacity: 1 }}
          exit={reduce ? { opacity: 0 } : { height: 0, opacity: 0 }}
          transition={reduce ? QUICK_FADE : SPRING_DISCLOSURE}
        >
          <CardBody session={session} resume={session.autoContinue} />
        </motion.div>
      ) : null}
    </AnimatePresence>
  );
}

function CardBody({ session, resume }: { session: Session; resume: AutoContinue }) {
  const locale = useLocale();
  const now = useNow();
  const reduce = useReducedMotion();
  const at = resetText(resume.resetsAt, now, locale);
  const title = tf("windows.sessions.continueAt", at);
  const note = resumeNote(resume, now, locale);
  const warn = resume.state === "gaveUp" || resume.state === "failed";
  const label = t("windows.sessions.continueSwitch");
  return (
    <div
      className={`s-card s-continue-card${warn ? " is-warning" : ""}`}
      style={{
        background: `color-mix(in srgb, ${LIMITED_TINT} 8%, transparent)`,
        borderColor: `color-mix(in srgb, ${LIMITED_TINT} 35%, transparent)`,
      }}
    >
      <div className="s-continue-line">
        <div className="s-card-title s-continue-title" style={{ color: LIMITED_TINT }}>
          <RotateCw size={11} strokeWidth={2.5} aria-hidden />
          <span>{resume.state === "scheduled" ? title : t("windows.sessions.continueTitle")}</span>
        </div>
        {resume.state === "scheduled" ? (
          <button
            type="button"
            role="switch"
            aria-checked={resume.on}
            aria-label={`${label}, ${title}`}
            title={label}
            className={`s-switch${resume.on ? " is-on" : ""}`}
            onClick={() => void bridge.sessions.setAutoContinue(session.id, !resume.on)}
          >
            <span className="s-switch-knob" aria-hidden />
          </button>
        ) : null}
      </div>
      <AnimatePresence initial={false} mode="popLayout">
        {note ? (
          <motion.div
            key={resume.state}
            className="s-continue-note"
            role={warn ? "status" : undefined}
            initial={reduce ? { opacity: 0 } : { opacity: 0, y: -3 }}
            animate={{ opacity: 1, y: 0 }}
            exit={{ opacity: 0 }}
            transition={reduce ? QUICK_FADE : SPRING_DISCLOSURE}
          >
            {note}
          </motion.div>
        ) : null}
      </AnimatePresence>
    </div>
  );
}

/** The mark on the row of a session that will continue by itself. */
export function ContinueMark({ session, now }: { session: Session; now: number }) {
  const locale = useLocale();
  const resume = session.autoContinue;
  if (!resume || resume.state !== "scheduled" || !resume.on) return null;
  const help = tf("windows.sessions.continueAt", resetText(resume.resetsAt, now, locale));
  return (
    <span
      className="s-remote-mark s-continue-mark"
      style={{ color: LIMITED_TINT, background: `color-mix(in srgb, ${LIMITED_TINT} 16%, transparent)` }}
      title={help}
      aria-label={help}
    >
      <RotateCw size={8} strokeWidth={3} aria-hidden />
      <span className="s-continue-mark-time">{countdown(resume.dueAt - now)}</span>
    </span>
  );
}
