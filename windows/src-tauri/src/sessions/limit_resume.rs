// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Continue after the limit resets (#511): a session the plan's usage limit
//! stopped is sent a reply, `continue` by default, a minute after the limit
//! lifts, through the normal reply path. Kept in step with
//! `SessionLimitResume.swift` on the Mac.
//!
//! The service calls [`Resumer::step`] each time it publishes: it plans a
//! continue for each session stopped with a known reset that takes replies,
//! drops the plan quietly when the session goes on by itself or the person
//! types into it, and hands back the sessions due now. It tries once per
//! reset: a session that hits the limit again right after is left alone.

use std::collections::HashMap;

use serde::Serialize;

use super::models::{Session, SessionPhase, Time};

/// How long after the reset the reply goes: the limit has surely lifted.
pub const DELAY: Time = 60.0;
/// Past the due time by more than this, the computer was asleep through it:
/// the page says the session continued late.
pub const LATE_AFTER: Time = 5.0 * 60.0;
/// Sessions of one account due together are sent this far apart.
pub const STAGGER: Time = 5.0;
/// A new limit stop this soon after the reply is the same limit again.
pub const AGAIN_WITHIN: Time = 15.0 * 60.0;
/// How long the page says it continued.
pub const SHOWN_FOR: Time = 30.0 * 60.0;
/// The reply when Settings leaves the text empty.
pub const DEFAULT_TEXT: &str = "continue";

/// Settings › Sessions › Continue after the limit resets.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Mode {
    #[default]
    Off,
    /// The switch on each stopped session starts off.
    Ask,
    /// The switch on each stopped session starts on.
    Always,
}

impl Mode {
    pub fn parse(raw: Option<&str>) -> Self {
        match raw {
            Some("ask") => Self::Ask,
            Some("always") => Self::Always,
            _ => Self::Off,
        }
    }
}

/// Where a session's continue stands, as the page and the row show it.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum ResumeState {
    /// Waiting for the reset; sent then if `on`.
    Scheduled,
    /// Being typed into the session.
    Sending,
    /// Sent.
    Continued,
    /// It hit the limit again right after: no more tries for this reset.
    GaveUp,
    /// The reply could not reach the session.
    Failed,
}

/// What a session shows of its continue (`autoContinue` in types.ts).
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AutoContinue {
    pub state: ResumeState,
    /// When the limit lifts, in seconds.
    pub resets_at: Time,
    /// When the reply goes: a minute after.
    pub due_at: Time,
    /// The page's switch.
    pub on: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sent_at: Option<Time>,
    /// Sent well after its time, the computer having slept through it.
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub late: bool,
    /// Why it failed, as the reply path says (`unreachable`, `waiting`, …).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
}

/// A continue waiting for its reset.
#[derive(Clone, Debug, PartialEq)]
struct Plan {
    stop_at: Time,
    resets_at: Time,
    account: String,
    /// Set by the page's switch; otherwise the mode decides.
    on: Option<bool>,
}

/// A continue that went, or tried to.
#[derive(Clone, Debug, PartialEq)]
struct Attempt {
    /// The stop it answered; once it gave up, the stop that came right after.
    stop_at: Time,
    resets_at: Time,
    sent_at: Time,
    late: bool,
    state: ResumeState,
    reason: Option<String>,
}

/// A session to send the reply to now.
#[derive(Clone, Debug, PartialEq)]
pub struct Due {
    pub session: String,
    pub late: bool,
}

#[derive(Debug, Default)]
pub struct Resumer {
    plans: HashMap<String, Plan>,
    attempts: HashMap<String, Attempt>,
    /// When each account last had a reply sent, for the stagger.
    last_sent: HashMap<String, Time>,
}

/// The stop a session shows while the limit holds, with its reset.
fn stop_of(session: &Session) -> Option<(Time, Time)> {
    if session.phase != SessionPhase::Limited {
        return None;
    }
    let stop = session.limit_stop?;
    Some((stop.at, stop.resets_at?))
}

/// A turn began since the stop, or the session works or waits again: the
/// person typed into it, or it went on by itself. A command the stopped turn
/// left running (`Background`, a dev server) is not a new turn.
fn went_on(session: &Session, stop_at: Time) -> bool {
    session.phase.is_working()
        || session.phase.is_waiting()
        || session.turn_started.is_some_and(|t| t > stop_at + 0.5)
}

fn account_of(session: &Session) -> String {
    session.account.clone().unwrap_or_default()
}

impl Resumer {
    /// The page's switch. False when the session has no continue planned.
    pub fn set_on(&mut self, session: &str, on: bool) -> bool {
        match self.plans.get_mut(session) {
            Some(plan) => {
                plan.on = Some(on);
                true
            }
            None => false,
        }
    }

    /// Plans, cancels and decorates; returns the sessions due now.
    pub fn step(&mut self, sessions: &mut [Session], mode: Mode, now: Time) -> Vec<Due> {
        self.plans
            .retain(|id, _| sessions.iter().any(|s| &s.id == id));
        self.attempts
            .retain(|id, _| sessions.iter().any(|s| &s.id == id));
        if mode == Mode::Off {
            self.plans.clear();
        }
        for session in sessions.iter() {
            let id = session.id.as_str();
            if let Some((stop_at, resets_at)) = stop_of(session) {
                // The same limit again, right after the reply: stop trying.
                if let Some(attempt) = self.attempts.get_mut(id)
                    && matches!(attempt.state, ResumeState::Sending | ResumeState::Continued)
                    && stop_at > attempt.stop_at
                    && stop_at >= attempt.sent_at - 1.0
                    && stop_at - attempt.sent_at <= AGAIN_WITHIN
                {
                    attempt.state = ResumeState::GaveUp;
                    attempt.stop_at = stop_at;
                    attempt.resets_at = resets_at;
                    self.plans.remove(id);
                }
                if self
                    .attempts
                    .get(id)
                    .is_some_and(|a| a.state == ResumeState::GaveUp && a.stop_at == stop_at)
                {
                    continue;
                }
                // A later stop leaves what happened at an earlier one behind.
                if self.attempts.get(id).is_some_and(|a| a.stop_at < stop_at) {
                    self.attempts.remove(id);
                }
                if mode == Mode::Off || !session.accepts_replies {
                    self.plans.remove(id);
                    continue;
                }
                let fresh = Plan {
                    stop_at,
                    resets_at,
                    account: account_of(session),
                    on: None,
                };
                match self.plans.get_mut(id) {
                    Some(plan) if plan.stop_at == stop_at => plan.resets_at = resets_at,
                    _ if self.attempts.get(id).is_some_and(|a| a.stop_at == stop_at) => {}
                    _ => {
                        self.plans.insert(id.to_owned(), fresh);
                    }
                }
            } else if self
                .plans
                .get(id)
                .is_some_and(|plan| went_on(session, plan.stop_at))
            {
                // Cancelled quietly: it goes on without Openbar.
                self.plans.remove(id);
            }
        }
        // A gave-up note lasts while that stop does; any other note a while.
        self.attempts.retain(|id, attempt| {
            let session = sessions.iter().find(|s| &s.id == id);
            match attempt.state {
                ResumeState::GaveUp => session
                    .and_then(stop_of)
                    .is_some_and(|(stop_at, _)| stop_at == attempt.stop_at),
                ResumeState::Sending => true,
                _ => now - attempt.sent_at <= SHOWN_FOR,
            }
        });
        let due = self.due(sessions, mode, now);
        // A switch left off past its time: nothing more to offer.
        self.plans.retain(|_, plan| {
            plan.on.unwrap_or(mode == Mode::Always) || now < plan.resets_at + DELAY
        });
        for session in sessions.iter_mut() {
            session.auto_continue = self.shown(&session.id, mode);
        }
        due
    }

    fn due(&mut self, sessions: &[Session], mode: Mode, now: Time) -> Vec<Due> {
        let mut ready: Vec<(String, Plan)> = self
            .plans
            .iter()
            .filter(|(id, plan)| {
                plan.on.unwrap_or(mode == Mode::Always)
                    && now >= plan.resets_at + DELAY
                    && sessions.iter().any(|s| {
                        &s.id == *id
                            && s.accepts_replies
                            && !went_on(s, plan.stop_at)
                            // Still stopped by a limit that has not lifted: wait.
                            && stop_of(s).is_none_or(|(_, resets)| now >= resets + DELAY)
                    })
            })
            .map(|(id, plan)| (id.clone(), plan.clone()))
            .collect();
        ready.sort_by(|a, b| {
            a.1.resets_at
                .total_cmp(&b.1.resets_at)
                .then_with(|| a.0.cmp(&b.0))
        });
        let mut due = Vec::new();
        for (id, plan) in ready {
            if self
                .last_sent
                .get(&plan.account)
                // A clock set back leaves `last` ahead of now: the gap has passed.
                .is_some_and(|last| now >= *last && now - last < STAGGER)
            {
                continue;
            }
            let late = now - (plan.resets_at + DELAY) > LATE_AFTER;
            self.last_sent.insert(plan.account.clone(), now);
            self.plans.remove(&id);
            self.attempts.insert(
                id.clone(),
                Attempt {
                    stop_at: plan.stop_at,
                    resets_at: plan.resets_at,
                    sent_at: now,
                    late,
                    state: ResumeState::Sending,
                    reason: None,
                },
            );
            due.push(Due { session: id, late });
        }
        due
    }

    /// The reply path answered: None when it was sent, else why not.
    pub fn finished(&mut self, session: &str, refusal: Option<&str>) {
        if let Some(attempt) = self
            .attempts
            .get_mut(session)
            .filter(|a| a.state == ResumeState::Sending)
        {
            match refusal {
                None => attempt.state = ResumeState::Continued,
                Some(reason) => {
                    attempt.state = ResumeState::Failed;
                    attempt.reason = Some(reason.to_owned());
                }
            }
        }
    }

    fn shown(&self, session: &str, mode: Mode) -> Option<AutoContinue> {
        if let Some(plan) = self.plans.get(session) {
            return Some(AutoContinue {
                state: ResumeState::Scheduled,
                resets_at: plan.resets_at,
                due_at: plan.resets_at + DELAY,
                on: plan.on.unwrap_or(mode == Mode::Always),
                sent_at: None,
                late: false,
                reason: None,
            });
        }
        self.attempts.get(session).map(|a| AutoContinue {
            state: a.state,
            resets_at: a.resets_at,
            due_at: a.resets_at + DELAY,
            on: true,
            sent_at: Some(a.sent_at),
            late: a.late,
            reason: a.reason.clone(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sessions::models::LimitStop;

    const STOP: Time = 1_000.0;
    const RESET: Time = 4_600.0;

    fn limited(id: &str) -> Session {
        let mut s = crate::sessions::models::tests::session(id, SessionPhase::Limited, STOP, "p");
        s.phase = SessionPhase::Limited;
        s.accepts_replies = true;
        s.turn_started = Some(STOP - 30.0);
        s.limit_stop = Some(LimitStop {
            at: STOP,
            resets_at: Some(RESET),
            kind: None,
        });
        s
    }

    /// The limit lifted: the engine shows the session at rest.
    fn lifted(mut s: Session) -> Session {
        s.phase = SessionPhase::Idle;
        s.limit_stop = None;
        s
    }

    #[test]
    fn off_shows_nothing_and_ask_waits_for_the_switch() {
        let mut r = Resumer::default();
        let mut list = vec![limited("a")];
        assert!(r.step(&mut list, Mode::Off, STOP + 1.0).is_empty());
        assert!(list[0].auto_continue.is_none());

        r.step(&mut list, Mode::Ask, STOP + 1.0);
        let shown = list[0].auto_continue.clone().unwrap();
        assert_eq!(shown.state, ResumeState::Scheduled);
        assert!(!shown.on);
        assert_eq!(shown.due_at, RESET + DELAY);
        assert!(r.set_on("a", true));
        let mut list = vec![lifted(limited("a"))];
        let due = r.step(&mut list, Mode::Ask, RESET + DELAY + 2.0);
        assert_eq!(
            due,
            vec![Due {
                session: "a".into(),
                late: false
            }]
        );

        let mut r = Resumer::default();
        let mut list = vec![limited("b")];
        r.step(&mut list, Mode::Ask, STOP + 1.0);
        let mut list = vec![lifted(limited("b"))];
        assert!(
            r.step(&mut list, Mode::Ask, RESET + DELAY + 1.0).is_empty(),
            "the switch stayed off"
        );
        assert!(list[0].auto_continue.is_none(), "and the offer is gone");
        assert!(!r.set_on("b", true));
    }

    #[test]
    fn always_sends_a_minute_after_the_reset_and_once() {
        let mut r = Resumer::default();
        let mut list = vec![limited("a")];
        r.step(&mut list, Mode::Always, STOP + 1.0);
        assert!(list[0].auto_continue.as_ref().unwrap().on);
        let mut list = vec![lifted(limited("a"))];
        assert!(r.step(&mut list, Mode::Always, RESET + 10.0).is_empty());
        let due = r.step(&mut list, Mode::Always, RESET + DELAY);
        assert_eq!(due.len(), 1);
        assert_eq!(
            list[0].auto_continue.as_ref().unwrap().state,
            ResumeState::Sending
        );
        r.finished("a", None);
        assert!(
            r.step(&mut list, Mode::Always, RESET + DELAY + 5.0)
                .is_empty()
        );
        let shown = list[0].auto_continue.clone().unwrap();
        assert_eq!((shown.state, shown.late), (ResumeState::Continued, false));
    }

    #[test]
    fn typing_into_it_before_the_reset_cancels_quietly() {
        let mut r = Resumer::default();
        let mut list = vec![limited("a")];
        r.step(&mut list, Mode::Always, STOP + 1.0);
        let mut working = lifted(limited("a"));
        working.phase = SessionPhase::Generating;
        working.turn_started = Some(STOP + 100.0);
        let mut list = vec![working];
        assert!(r.step(&mut list, Mode::Always, STOP + 101.0).is_empty());
        assert!(list[0].auto_continue.is_none());
        let mut list = vec![lifted(limited("a"))];
        list[0].turn_started = Some(STOP + 100.0);
        assert!(
            r.step(&mut list, Mode::Always, RESET + DELAY + 1.0)
                .is_empty()
        );
    }

    #[test]
    fn a_second_limit_right_after_gives_up() {
        let mut r = Resumer::default();
        let mut list = vec![limited("a")];
        r.step(&mut list, Mode::Always, STOP + 1.0);
        let mut list = vec![lifted(limited("a"))];
        let sent = RESET + DELAY;
        assert_eq!(r.step(&mut list, Mode::Always, sent).len(), 1);
        r.finished("a", None);
        let mut again = limited("a");
        again.turn_started = Some(sent + 1.0);
        again.limit_stop = Some(LimitStop {
            at: sent + 3.0,
            resets_at: Some(sent + 3_600.0),
            kind: None,
        });
        let mut list = vec![again.clone()];
        assert!(r.step(&mut list, Mode::Always, sent + 4.0).is_empty());
        assert_eq!(
            list[0].auto_continue.as_ref().unwrap().state,
            ResumeState::GaveUp
        );
        // And never tries for that reset, even past it.
        let mut list = vec![lifted(again)];
        assert!(r.step(&mut list, Mode::Always, sent + 3_700.0).is_empty());
    }

    #[test]
    fn asleep_through_the_reset_it_continues_late_on_wake() {
        let mut r = Resumer::default();
        let mut list = vec![limited("a")];
        r.step(&mut list, Mode::Always, STOP + 1.0);
        let mut list = vec![lifted(limited("a"))];
        let due = r.step(&mut list, Mode::Always, RESET + 3.0 * 3600.0);
        assert_eq!(
            due,
            vec![Due {
                session: "a".into(),
                late: true
            }]
        );
        assert!(list[0].auto_continue.as_ref().unwrap().late);
    }

    #[test]
    fn sessions_of_one_account_go_a_few_seconds_apart() {
        let mut r = Resumer::default();
        let mut list = vec![limited("a"), limited("b"), limited("c")];
        list[2].account = Some("other".into());
        r.step(&mut list, Mode::Always, STOP + 1.0);
        let mut list: Vec<Session> = list.into_iter().map(lifted).collect();
        let first = r.step(&mut list, Mode::Always, RESET + DELAY);
        assert_eq!(
            first.iter().map(|d| d.session.as_str()).collect::<Vec<_>>(),
            vec!["a", "c"]
        );
        assert!(
            r.step(&mut list, Mode::Always, RESET + DELAY + 1.0)
                .is_empty()
        );
        let next = r.step(&mut list, Mode::Always, RESET + DELAY + STAGGER);
        assert_eq!(
            next,
            vec![Due {
                session: "b".into(),
                late: false
            }]
        );
    }

    #[test]
    fn a_command_left_running_is_no_new_turn_and_a_clock_set_back_no_wait() {
        let mut r = Resumer::default();
        let mut list = vec![limited("a")];
        r.step(&mut list, Mode::Always, STOP + 1.0);
        // A dev server the stopped turn left running: Background once the limit lifts.
        let mut serving = lifted(limited("a"));
        serving.phase = SessionPhase::Background;
        let mut list = vec![serving];
        assert!(r.step(&mut list, Mode::Always, RESET + 1.0).is_empty());
        assert_eq!(
            list[0].auto_continue.as_ref().unwrap().state,
            ResumeState::Scheduled
        );
        assert_eq!(r.step(&mut list, Mode::Always, RESET + DELAY).len(), 1);

        let mut back = Resumer::default();
        let mut two = vec![limited("b"), limited("c")];
        back.step(&mut two, Mode::Always, STOP + 1.0);
        let mut two: Vec<Session> = two.into_iter().map(lifted).collect();
        assert_eq!(back.step(&mut two, Mode::Always, RESET + 1_000.0).len(), 1);
        let after = back.step(&mut two, Mode::Always, RESET + DELAY + 10.0);
        assert_eq!(
            after,
            vec![Due {
                session: "c".into(),
                late: false
            }],
            "the clock went back: the other goes"
        );
    }

    #[test]
    fn no_reset_or_no_replies_hides_it() {
        let mut r = Resumer::default();
        let mut unknown = limited("a");
        unknown.limit_stop = Some(LimitStop {
            at: STOP,
            resets_at: None,
            kind: None,
        });
        let mut deaf = limited("b");
        deaf.accepts_replies = false;
        let mut list = vec![unknown, deaf];
        r.step(&mut list, Mode::Always, STOP + 1.0);
        assert!(list.iter().all(|s| s.auto_continue.is_none()));
    }

    #[test]
    fn a_failed_reply_says_why() {
        let mut r = Resumer::default();
        let mut list = vec![limited("a")];
        r.step(&mut list, Mode::Always, STOP + 1.0);
        let mut list = vec![lifted(limited("a"))];
        r.step(&mut list, Mode::Always, RESET + DELAY);
        r.finished("a", Some("unreachable"));
        r.step(&mut list, Mode::Always, RESET + DELAY + 1.0);
        let shown = list[0].auto_continue.clone().unwrap();
        assert_eq!(shown.state, ResumeState::Failed);
        assert_eq!(shown.reason.as_deref(), Some("unreachable"));
    }
}
