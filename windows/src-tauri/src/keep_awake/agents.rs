// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

use crate::sessions::{models::Session, sample};

const GRACE_MS: u64 = 60_000;
const STALE_MS: u64 = 4 * 60 * 60 * 1_000;

pub(super) fn latest_activity(sessions: &[Session], now: u64) -> Option<u64> {
    sessions
        .iter()
        .filter(|s| {
            s.id != sample::ID && s.quiet.is_none() && (s.phase.is_active() || s.phase.is_waiting())
        })
        .map(|s| {
            let activity = s.last_active.unwrap_or(s.phase_since).max(s.phase_since);
            ((activity * 1_000.0) as u64).min(now)
        })
        .max()
}

#[derive(Default)]
pub(super) struct Hold {
    until: u64,
    had_work: bool,
    suppressed: bool,
}

impl Hold {
    pub(super) fn observe(&mut self, now: u64, enabled: bool, activity: Option<u64>) {
        if !enabled {
            *self = Self::default();
            return;
        }
        if now >= self.until {
            self.suppressed = false;
        }
        let fresh_until = activity.map(|at| at.saturating_add(STALE_MS));
        if let Some(until) = fresh_until.filter(|&until| now < until) {
            self.until = until;
            self.had_work = true;
        } else if self.had_work {
            // A stale row cannot start a second grace period after its cutoff.
            self.until = self.until.min(now.saturating_add(GRACE_MS));
            self.had_work = false;
        }
    }

    pub(super) fn wanted(&self, now: u64) -> bool {
        !self.suppressed && now < self.until
    }

    pub(super) fn suppress(&mut self, now: u64) {
        self.suppressed = now < self.until;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn work_restarts_the_grace_and_disabling_releases_it() {
        let mut hold = Hold::default();
        hold.observe(1_000, true, Some(1_000));
        hold.observe(5_000, true, None);
        assert!(hold.wanted(64_999));
        hold.observe(65_000, true, Some(65_000));
        hold.observe(70_000, true, None);
        hold.observe(80_000, true, None);
        assert!(hold.wanted(129_999));
        assert!(!hold.wanted(130_000));
        hold.observe(85_000, false, Some(85_000));
        assert!(!hold.wanted(85_000));
    }

    #[test]
    fn repeated_stale_updates_and_manual_stop_cannot_renew_the_hold() {
        let mut hold = Hold::default();
        hold.observe(1, true, Some(1));
        hold.suppress(2);
        hold.observe(3, true, Some(1));
        assert!(!hold.wanted(3));
        hold.observe(STALE_MS + 1, true, Some(1));
        assert!(!hold.wanted(STALE_MS + 1));
        hold.observe(STALE_MS + 2, true, Some(STALE_MS + 2));
        assert!(hold.wanted(STALE_MS + 2));
    }

    #[test]
    fn a_manual_stop_holds_through_back_to_back_work_and_clears_after_the_grace() {
        let mut hold = Hold::default();
        hold.observe(0, true, Some(0));
        hold.suppress(1_000);
        hold.observe(10_000, true, None);
        hold.observe(40_000, true, Some(40_000));
        assert!(!hold.wanted(40_000));
        hold.observe(50_000, true, None);
        hold.observe(110_000, true, None);
        hold.observe(120_000, true, Some(120_000));
        assert!(hold.wanted(120_000));
    }

    #[test]
    fn an_older_session_still_working_keeps_the_hold_when_a_newer_one_stops() {
        let mut hold = Hold::default();
        hold.observe(1_000, true, Some(1_000));
        hold.observe(2_000, true, Some(2_000));
        hold.observe(3_000, true, Some(1_000));
        assert!(hold.wanted(3_000 + GRACE_MS * 10));
        assert!(!hold.wanted(1_000 + STALE_MS));
    }

    #[test]
    fn only_visible_working_and_waiting_sessions_contribute() {
        use crate::sessions::{models::SessionPhase, quiet};
        let mut session = sample::waiting(1, "", 10.0);
        assert_eq!(latest_activity(&[session.clone()], 10_000), None);
        session.id = "real".into();
        for phase in [
            SessionPhase::Generating,
            SessionPhase::RunningTool,
            SessionPhase::Background,
            SessionPhase::WaitingPermission,
            SessionPhase::WaitingInput,
        ] {
            session.phase = phase;
            assert_eq!(latest_activity(&[session.clone()], 10_000), Some(10_000));
        }
        for phase in [
            SessionPhase::Idle,
            SessionPhase::Finished,
            SessionPhase::Limited,
        ] {
            session.phase = phase;
            assert_eq!(latest_activity(&[session.clone()], 10_000), None);
        }
        session.phase = SessionPhase::WaitingPermission;
        for mode in [quiet::Mode::Mute, quiet::Mode::Hide] {
            let mut rows = vec![session.clone()];
            let mut marks = quiet::Marks::default();
            marks.set("real", Some(mode));
            quiet::decorate(&mut rows, &marks, &[]);
            assert_eq!(latest_activity(&rows, 10_000), None);
        }
    }
}
