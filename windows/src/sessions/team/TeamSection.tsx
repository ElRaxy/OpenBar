// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

// The team on its lead's page (#311): every teammate with its state and
// what it is on, then the team's task list with who took each task.

import { AnimatePresence, motion, useReducedMotion } from "motion/react";
import { ArrowUp, Check, MessageSquare, SquareArrowOutUpRight } from "lucide-react";
import { type CSSProperties, useState } from "react";
import { bridge } from "../../shared/bridge";
import { useLocale } from "../../i18n";
import { clock } from "../format";
import type { Session, TaskItem, Teammate } from "../types";
import { askerOf, orderedMembers, shownType, teammateDetail, teammateLabel, teammateTint, teamOf } from "./team";
import { StateMark, TeammateAvatar } from "./TeamRows";
import { TS } from "./strings";
import "./team-page.css";

const REORDER = { type: "spring", stiffness: 322.3, damping: 30.5 } as const;

/** A line under a pane teammate to type into its own pane. */
function TeammateReply({ session, mate, onDone }: { session: Session; mate: Teammate; onDone: () => void }) {
  const [text, setText] = useState("");
  const [state, setState] = useState<"idle" | "sending" | "sent" | "failed">("idle");
  const send = async () => {
    if (!text.trim() || state === "sending") return;
    setState("sending");
    const why = await bridge.sessions.teammateReply(session.id, mate.name, text).catch(() => "unreachable");
    if (why) {
      setState("failed");
      return;
    }
    setState("sent");
    setText("");
    setTimeout(onDone, 700);
  };
  return (
    <div className="tp-reply">
      <input
        autoFocus
        className="tp-reply-input"
        value={text}
        placeholder={TS.replyTo(mate.name)}
        aria-label={TS.replyTo(mate.name)}
        onChange={(e) => {
          setText(e.target.value);
          if (state === "failed") setState("idle");
        }}
        onKeyDown={(e) => {
          if (e.key === "Enter") void send();
          if (e.key === "Escape") onDone();
        }}
      />
      {state === "failed" ? <span className="tp-reply-error">{TS.replyFailed}</span> : null}
      <button
        type="button"
        className={`tp-reply-send${state === "sent" ? " is-sent" : ""}`}
        aria-label={TS.send}
        disabled={!text.trim() && state !== "sent"}
        onClick={() => void send()}
      >
        {state === "sent" ? <Check size={11} strokeWidth={3} /> : <ArrowUp size={11} strokeWidth={2.8} />}
      </button>
    </div>
  );
}

function Member({ session, mate, now }: { session: Session; mate: Teammate; now: number }) {
  const type = shownType(mate);
  const [replying, setReplying] = useState(false);
  // Only a teammate with a pane of its own is reached apart from its lead.
  const own = !!mate.pane && mate.state !== "shutDown";
  return (
    <motion.div
      layout="position"
      transition={REORDER}
      className={`tp-member is-${mate.state}`}
      style={{ "--tm-color": teammateTint(mate.color) } as CSSProperties}
      aria-label={teammateLabel(mate)}
      role="group"
    >
      <div className="tp-member-main">
        <TeammateAvatar session={session} mate={mate} large />
        <div className="tp-member-text">
          <div className="tp-member-line1">
            <span className="tm-name">{mate.name}</span>
            {type ? <span className="tm-type">{type}</span> : null}
            {mate.pane ? <span className="tp-pane">{mate.pane}</span> : null}
            <span className="tp-spacer" />
            <StateMark state={mate.state} color={mate.color} />
            <span className="s-clock is-small tp-since">{clock(Math.max(0, now - mate.since))}</span>
          </div>
          <div className="tp-member-line2">{teammateDetail(mate)}</div>
        </div>
        {own ? (
          <span className="tp-actions">
            <button
              type="button"
              className={`tp-action${replying ? " is-on" : ""}`}
              aria-label={TS.replyTo(mate.name)}
              aria-expanded={replying}
              onClick={() => setReplying(!replying)}
            >
              <MessageSquare size={11} strokeWidth={2.4} />
            </button>
            <button
              type="button"
              className="tp-action"
              aria-label={TS.openPane(mate.name)}
              onClick={() => void bridge.sessions.teammateOpen(session.id, mate.name)}
            >
              <SquareArrowOutUpRight size={11} strokeWidth={2.4} />
            </button>
          </span>
        ) : null}
      </div>
      <AnimatePresence initial={false}>
        {replying && own ? (
          <motion.div
            key="reply"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: "auto", opacity: 1 }}
            exit={{ height: 0, opacity: 0, transition: { duration: 0.14 } }}
            transition={{ type: "spring", stiffness: 380, damping: 36 }}
            style={{ overflow: "hidden" }}
          >
            <TeammateReply session={session} mate={mate} onDone={() => setReplying(false)} />
          </motion.div>
        ) : null}
      </AnimatePresence>
    </motion.div>
  );
}

/** A task's owner, in its teammate's color; the lead's own tasks have none. */
function Owner({ owner, team }: { owner?: string; team: Teammate[] }) {
  if (!owner) return <span className="tp-owner is-none">{TS.unowned}</span>;
  const mate = team.find((m) => m.name === owner);
  return (
    <span className="tp-owner" style={{ "--tm-color": teammateTint(mate?.color) } as CSSProperties}>
      <span className="tp-owner-dot" aria-hidden />
      {owner}
    </span>
  );
}

function TaskRow({ item, team }: { item: TaskItem; team: Teammate[] }) {
  const reduce = useReducedMotion();
  return (
    <li className={`tp-task is-${item.state}`}>
      <span className="tp-task-mark" aria-hidden>
        {item.state === "done" ? (
          <svg viewBox="0 0 12 12" width="12" height="12">
            <motion.path
              d="M2.5 6.3 5 8.6 9.6 3.6"
              fill="none"
              stroke="currentColor"
              strokeWidth="1.8"
              strokeLinecap="round"
              strokeLinejoin="round"
              initial={reduce ? false : { pathLength: 0 }}
              animate={{ pathLength: 1 }}
              transition={{ duration: 0.28, ease: "easeOut" }}
            />
          </svg>
        ) : item.state === "current" ? (
          <span className="p-spin" />
        ) : null}
      </span>
      <span className="tp-task-title">{item.title}</span>
      <Owner owner={item.owner} team={team} />
    </li>
  );
}

export function TeamSection({ session, now }: { session: Session; now: number }) {
  useLocale();
  const team = teamOf(session);
  if (!team) return null;
  const members = orderedMembers(team);
  const items = session.tasks?.items ?? [];
  const t = session.tasks;
  return (
    <>
      <div className="s-section tp-section">
        <div className="s-section-title">
          {TS.team} <span className="tp-count">{members.length}</span>
        </div>
        <div className="tp-members">
          <AnimatePresence initial={false}>
            {members.map((mate) => (
              <Member key={mate.name} session={session} mate={mate} now={now} />
            ))}
          </AnimatePresence>
        </div>
        {members.some((m) => !m.pane && m.state !== "shutDown") ? (
          <div className="s-tertiary tp-note">{TS.replyLeadOnly}</div>
        ) : null}
      </div>
      {items.length > 0 && t ? (
        <div className="s-section tp-section">
          <div className="s-section-title">
            {TS.tasks}{" "}
            <span className="tp-count">
              {t.done}/{t.total}
            </span>
          </div>
          <div className="tp-bar" aria-hidden>
            <motion.span
              initial={false}
              animate={{ width: `${Math.max(2, (t.done / t.total) * 100)}%` }}
              transition={{ type: "spring", stiffness: 260, damping: 32 }}
            />
          </div>
          <ul className="tp-tasks">
            {items.map((item, i) => (
              <TaskRow key={`${i}:${item.title}`} item={item} team={team.members} />
            ))}
          </ul>
        </div>
      ) : null}
    </>
  );
}

/** "researcher asks", above a permission card's title, with its Clawd. */
export function AskerLine({ session }: { session: Session }) {
  useLocale();
  const mate = askerOf(session);
  if (!mate) return null;
  const [before, after] = TS.asker();
  return (
    <div className="tp-asker" style={{ "--tm-color": teammateTint(mate.color) } as CSSProperties}>
      <TeammateAvatar session={session} mate={mate} />
      <span>
        {before}
        <span className="tp-asker-name">{mate.name}</span>
        {after}
      </span>
    </div>
  );
}
