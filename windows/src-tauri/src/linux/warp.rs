// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Warp on Linux (X11), #325. One Warp process owns every window, a window
//! shows several tabs, and a window's title is its focused pane's. Open hands
//! the pane's focus link to Warp's program, and the running Warp shows that
//! pane's tab in its window. A reply does the same, then writes a one-off mark
//! into the pane's title through the session's terminal device (saving Warp's
//! title on its title stack first): the one window of Warp bearing the mark is
//! the one showing the pane, and it has to be in front with the keyboard, and
//! still bear the mark, before every step of the paste (Ctrl+Shift+V) and
//! Return. The title, the clipboard and the keyboard come back after. With no
//! window or several bearing the mark, or another program in front of the
//! session in its tab, nothing is typed and the reply says why.

use std::io::Write as _;
use std::os::unix::fs::OpenOptionsExt as _;
use std::time::{Duration, Instant};

use x11rb::protocol::xproto::Window;
use x11rb::rust_connection::RustConnection;

use super::{alacritty, process, x11};
use crate::hosts::warp::{self, Match};
use crate::hosts::{DeliveryError, Doubt, Key};

/// Saves the title on the terminal's title stack and shows the mark.
pub fn mark_sequence(mark: &str) -> String {
    format!("\u{1b}[22t\u{1b}]2;{mark}\u{7}")
}

/// Gives the saved title back.
pub const RESTORE: &str = "\u{1b}[23t";

/// Writes to the session's terminal device: what the terminal shows, not what
/// the program reads, so the session never sees it.
fn write_terminal(device: &str, text: &str) -> bool {
    if !device.starts_with("/dev/pts/") {
        return false;
    }
    std::fs::OpenOptions::new()
        .write(true)
        .custom_flags(libc::O_NOCTTY | libc::O_NONBLOCK)
        .open(device)
        .and_then(|mut file| file.write_all(text.as_bytes()))
        .is_ok()
}

/// The pane's title bears `mark` while this lives, and gets its own back after.
struct Marked<'a> {
    device: &'a str,
}

impl<'a> Marked<'a> {
    fn new(device: &'a str, mark: &str) -> Option<Self> {
        write_terminal(device, &mark_sequence(mark)).then_some(Self { device })
    }
}

impl Drop for Marked<'_> {
    fn drop(&mut self) {
        let _ = write_terminal(self.device, RESTORE);
    }
}

/// Whether Warp's program `app` shows a window on this X server: a Warp
/// running natively on Wayland has none, and nothing reaches its tabs there.
pub fn on_x11(app: u32) -> bool {
    alacritty::connect()
        .is_some_and(|(connection, root)| !x11::windows_of(&connection, root, app).is_empty())
}

/// Where the mark is among Warp's windows now, and the window bearing it.
fn find(
    connection: &RustConnection,
    root: Window,
    app: u32,
    mark: &str,
) -> (Match, Option<Window>) {
    let windows = x11::windows_of(connection, root, app);
    let titles: Vec<String> = windows.iter().map(|(_, title)| title.clone()).collect();
    let front = alacritty::front(connection, root);
    let at = windows
        .iter()
        .position(|(window, _)| Some(*window) == front);
    let found = warp::locate_mark(mark, &titles, at);
    let window = windows
        .iter()
        .find(|(_, title)| title == mark)
        .map(|(window, _)| *window);
    (found, window)
}

/// Waits for the mark to show: the one window bearing it, still alone a
/// moment later, so a second window titled alike is caught before anything
/// is typed. Several at any point is final.
fn settle(
    connection: &RustConnection,
    root: Window,
    app: u32,
    mark: &str,
    timeout: Duration,
    retitle: &dyn Fn(),
) -> (Match, Option<Window>) {
    let deadline = Instant::now() + timeout;
    loop {
        let (found, window) = find(connection, root, app, mark);
        match found {
            Match::Several => return (found, None),
            Match::Front | Match::Elsewhere => {
                std::thread::sleep(Duration::from_millis(150));
                let mut again = find(connection, root, app, mark);
                // The session may have titled its tab meanwhile (Claude Code
                // does every second while it works): the mark goes back once.
                if again.1.is_none() {
                    retitle();
                    again = shows(connection, root, app, mark, Duration::from_millis(300));
                }
                return match again.1 {
                    _ if again.1 == window => again,
                    // The mark went away again: the pane isn't shown after all.
                    None => (Match::None, None),
                    // Another window took it: which one shows the session is a guess.
                    Some(_) => (Match::Several, None),
                };
            }
            Match::None if Instant::now() > deadline => return (found, None),
            Match::None => std::thread::sleep(Duration::from_millis(20)),
        }
    }
}

/// Where the mark is once it shows on some window, waiting at most `timeout`.
fn shows(
    connection: &RustConnection,
    root: Window,
    app: u32,
    mark: &str,
    timeout: Duration,
) -> (Match, Option<Window>) {
    let deadline = Instant::now() + timeout;
    loop {
        let found = find(connection, root, app, mark);
        if found.0 != Match::None || Instant::now() > deadline {
            return found;
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

/// Shows the mark again without saving the title once more: the session may
/// have retitled its tab since, which says nothing about which tab is in front.
pub fn retitle_sequence(mark: &str) -> String {
    format!("\u{1b}]2;{mark}\u{7}")
}

/// The program of Warp's process `app`, which takes the focus link. After
/// an update replaced it, the running Warp's path reads "… (deleted)"; the
/// new program at that path hands the link over the same way.
fn open(app: u32, focus: &str) -> bool {
    process::image_path(app).is_some_and(|program| {
        let path = program.to_string_lossy();
        let path = path.strip_suffix(" (deleted)").unwrap_or(&path);
        warp::open(std::path::Path::new(path), focus)
    })
}

/// Whether the session runs on the terminal of the Warp pane above it: an
/// app started from a Warp tab (xterm, an editor's terminal) keeps the tab's
/// variables but gives the session a terminal of its own. `chain` is the
/// session's ancestors, itself first; the pane's shell is the process just
/// below Warp's.
pub fn in_pane_terminal(
    chain: &[crate::hosts::process::Entry],
    terminal: &dyn Fn(u32) -> Option<String>,
) -> bool {
    let Some(at) = chain
        .iter()
        .position(|e| warp::is_warp(&e.name.to_ascii_lowercase()))
    else {
        return false;
    };
    let (Some(session), Some(shell)) =
        (chain.first(), at.checked_sub(1).and_then(|i| chain.get(i)))
    else {
        return false;
    };
    terminal(session.pid).is_some_and(|own| terminal(shell.pid).as_deref() == Some(own.as_str()))
}

/// Brings the pane's window forward with its tab selected.
pub fn focus(pid: u32, app: u32, focus: &str, ancestors: &[u32]) -> bool {
    if !open(app, focus) {
        return false;
    }
    // Warp raises the window itself; the mark finds it should the window
    // manager have kept another one in front.
    let Some(device) = process::terminal_of(pid) else {
        return true;
    };
    let Some((connection, root)) = alacritty::connect() else {
        return true;
    };
    let mark = warp::mark();
    let Some(_marked) = Marked::new(&device, &mark) else {
        return true;
    };
    let retitle = || {
        let _ = write_terminal(&device, &retitle_sequence(&mark));
    };
    match settle(
        &connection,
        root,
        app,
        &mark,
        Duration::from_millis(800),
        &retitle,
    ) {
        (Match::Front, _) => true,
        (Match::Elsewhere, Some(window)) => alacritty::bring_forward(&connection, root, window),
        _ => x11::raise(ancestors, ""),
    }
}

/// Whether the session's pane is the one in front (#210): Warp's window in
/// front bears the session's mark. None when that can't be told.
pub fn shown(pid: u32, app: u32) -> Option<bool> {
    // During a reply its mark stays alone in the title.
    let _turn = alacritty::try_turn()?;
    let device = process::terminal_of(pid)?;
    let (connection, root) = alacritty::connect()?;
    let front = alacritty::front(&connection, root)?;
    if alacritty::owner_of(&connection, front) != Some(app) {
        return Some(false);
    }
    let mark = warp::mark();
    let _marked = Marked::new(&device, &mark)?;
    let deadline = Instant::now() + Duration::from_millis(500);
    loop {
        match find(&connection, root, app, &mark).0 {
            Match::Front => return Some(true),
            Match::Several => return None,
            Match::Elsewhere => return Some(false),
            Match::None if Instant::now() > deadline => return Some(false),
            Match::None => std::thread::sleep(Duration::from_millis(20)),
        }
    }
}

/// Brings the pane forward, makes sure it is the one with the keyboard, and
/// hands the window to `work` with a check that its title still bears the
/// mark. Holds the typing turn throughout.
fn in_pane(
    pid: u32,
    app: u32,
    focus: &str,
    work: impl FnOnce(Window, &dyn Fn(&RustConnection, Window) -> bool) -> Result<(), ()>,
) -> Result<(), DeliveryError> {
    let _one_at_a_time = alacritty::turn();
    // A suspended session's tab reads for another program; nothing has moved yet.
    match process::in_foreground(pid) {
        Some(true) => {}
        refused => {
            alacritty::forget_previous();
            return Err(match refused {
                Some(false) => DeliveryError::Unsure(Doubt::Taken),
                _ => DeliveryError::Unreachable,
            });
        }
    }
    let (connection, root) = alacritty::connect().ok_or(DeliveryError::Unreachable)?;
    // Warp comes forward before its window is known: the keyboard goes back
    // to the window in front now, whatever happens.
    alacritty::remember_front(&connection, root);
    let result = in_pane_now(pid, app, focus, &connection, root, work);
    if result.is_err() {
        alacritty::give_back(&connection, root);
    }
    result
}

fn in_pane_now(
    pid: u32,
    app: u32,
    focus: &str,
    connection: &RustConnection,
    root: Window,
    work: impl FnOnce(Window, &dyn Fn(&RustConnection, Window) -> bool) -> Result<(), ()>,
) -> Result<(), DeliveryError> {
    let device = process::terminal_of(pid).ok_or(DeliveryError::Unreachable)?;
    if !open(app, focus) {
        return Err(DeliveryError::Unsure(Doubt::NotShown));
    }
    let mark = warp::mark();
    let _marked = Marked::new(&device, &mark).ok_or(DeliveryError::Unreachable)?;
    let retitle = || {
        let _ = write_terminal(&device, &retitle_sequence(&mark));
    };
    let window = match settle(
        connection,
        root,
        app,
        &mark,
        Duration::from_secs(1),
        &retitle,
    ) {
        (Match::Front | Match::Elsewhere, Some(window)) => window,
        (Match::Several, _) => return Err(DeliveryError::Unsure(Doubt::Several)),
        _ => return Err(DeliveryError::Unsure(Doubt::NotShown)),
    };
    // Every step: the session still reads its tab, and that window alone
    // shows the mark again, written once more since the session may retitle.
    // What stopped the typing, to say why.
    let stopped = std::cell::Cell::new(None);
    let still = |connection: &RustConnection, window: Window| {
        if process::in_foreground(pid) != Some(true) {
            stopped.set(Some(Doubt::Taken));
            return false;
        }
        let _ = write_terminal(&device, &retitle_sequence(&mark));
        let (found, bearing) = shows(connection, root, app, &mark, Duration::from_millis(300));
        let ok = found == Match::Front && bearing == Some(window);
        if !ok {
            stopped.set(Some(match found {
                Match::Several => Doubt::Several,
                _ => Doubt::NotShown,
            }));
        }
        ok
    };
    work(window, &still).map_err(|()| {
        stopped
            .get()
            .map_or(DeliveryError::Unreachable, DeliveryError::Unsure)
    })
}

/// Types a reply into the session's pane as a paste, then Return, unless
/// `may_return` says no right before it (#497).
pub fn send(
    pid: u32,
    app: u32,
    focus: &str,
    ancestors: &[u32],
    text: &str,
    images: &[String],
    may_return: &dyn Fn() -> bool,
) -> Result<(), DeliveryError> {
    in_pane(pid, app, focus, |window, still| {
        alacritty::send_now(window, ancestors, Some(still), text, images, may_return)
    })
}

/// Presses one key in the session's pane.
pub fn press(
    pid: u32,
    app: u32,
    focus: &str,
    ancestors: &[u32],
    key: Key,
    times: u32,
) -> Result<(), DeliveryError> {
    in_pane(pid, app, focus, |window, still| {
        alacritty::press_now(window, ancestors, Some(still), key, times)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_title_is_saved_on_warps_stack_then_given_back() {
        assert_eq!(mark_sequence("m"), "\u{1b}[22t\u{1b}]2;m\u{7}");
        assert_eq!(RESTORE, "\u{1b}[23t");
    }

    #[test]
    fn a_session_counts_only_on_the_terminal_of_the_warp_pane_above_it() {
        use crate::hosts::process::Entry;
        let chain = |names: &[&str]| -> Vec<Entry> {
            names
                .iter()
                .enumerate()
                .map(|(i, n)| Entry {
                    pid: 100 + i as u32,
                    name: (*n).into(),
                })
                .collect()
        };
        let terminals = |pid: u32| match pid {
            100 | 101 => Some("/dev/pts/3".to_owned()),
            102 => Some("/dev/pts/9".to_owned()),
            _ => None,
        };
        // claude in the pane's shell, under Warp's terminal server.
        assert!(in_pane_terminal(
            &chain(&["claude", "bash", "warp", "warp"]),
            &terminals
        ));
        // claude in an xterm started from a Warp tab: a terminal of its own.
        assert!(!in_pane_terminal(
            &chain(&["claude", "bash", "xterm", "bash", "warp", "warp"]),
            &|pid| match pid {
                100 | 101 => Some("/dev/pts/7".to_owned()),
                103 => Some("/dev/pts/3".to_owned()),
                _ => None,
            }
        ));
        assert!(!in_pane_terminal(&chain(&["claude", "bash"]), &terminals));
    }

    #[test]
    fn only_a_pseudo_terminal_is_written_to() {
        assert!(!write_terminal("/etc/passwd", "x"));
        assert!(!write_terminal("", "x"));
    }

    /// By hand on an X server with Warp and stand-in sessions in three of its
    /// tabs, each logging what it reads to `<log dir>/<name>.log`:
    /// OPENBAR_LIVE_WARP=<log dir>,<name>:<pid>,<name>:<pid>,<name>:<pid>
    /// [OPENBAR_LIVE_WARP_TAKEN=<pid of a session suspended in a tab>]
    /// cargo test live_warp -- --ignored --nocapture --test-threads 1
    #[test]
    #[ignore]
    fn live_warp_replies_land_in_their_own_tab() {
        use crate::clipboard::native::{self, Payload};
        let spec = std::env::var("OPENBAR_LIVE_WARP").expect("OPENBAR_LIVE_WARP");
        let mut parts = spec.split(',');
        let logs = parts.next().unwrap().to_owned();
        let sessions: Vec<(String, u32)> = parts
            .map(|p| {
                let (name, pid) = p.split_once(':').unwrap();
                (name.to_owned(), pid.parse().unwrap())
            })
            .collect();
        assert_eq!(sessions.len(), 3, "three sessions in three tabs");
        let located: Vec<_> = sessions
            .iter()
            .map(|(_, pid)| super::super::hosts::locate(*pid).expect("session"))
            .collect();
        let warp = |i: usize| match &located[i].host {
            crate::hosts::Host::Warp { focus, app_pid } => (focus.clone(), *app_pid),
            other => panic!("not a Warp pane: {other:?}"),
        };
        // The clipboard is GTK's, on the thread that set it up: this one
        // runs its loop while the work runs on another.
        gtk::init().expect("GTK on the display");
        fn looping<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static) -> T {
            let worker = std::thread::spawn(work);
            while !worker.is_finished() {
                gtk::glib::MainContext::default().iteration(false);
                std::thread::sleep(Duration::from_millis(5));
            }
            worker.join().unwrap()
        }
        let read = |i: usize| {
            std::fs::read_to_string(format!("{logs}/{}.log", sessions[i].0)).unwrap_or_default()
        };
        let landed = |i: usize, text: &str| {
            let deadline = Instant::now() + Duration::from_secs(3);
            loop {
                if read(i).contains(text) {
                    return true;
                }
                if Instant::now() > deadline {
                    return false;
                }
                std::thread::sleep(Duration::from_millis(50));
            }
        };

        // Open lands on each tab in turn, and only that one counts as shown.
        for i in 0..3 {
            let (focus_url, app) = warp(i);
            assert!(
                super::focus(sessions[i].1, app, &focus_url, &located[i].ancestors),
                "Open {}",
                sessions[i].0
            );
            std::thread::sleep(Duration::from_millis(300));
            assert_eq!(
                shown(sessions[i].1, app),
                Some(true),
                "{} is in front",
                sessions[i].0
            );
            let other = (i + 1) % 3;
            assert_eq!(
                shown(sessions[other].1, warp(other).1),
                Some(false),
                "{} is not",
                sessions[other].0
            );
        }

        // A reply lands in its own tab only, with another tab in front, and
        // the clipboard comes back.
        assert!(looping(|| native::write(
            &Payload::Text("live marker".into()),
            true
        )));
        let before: Vec<String> = (0..3).map(read).collect();
        let (focus_url, app) = warp(1);
        let (pid, ancestors) = (sessions[1].1, located[1].ancestors.clone());
        let sent = looping(move || {
            send(
                pid,
                app,
                &focus_url,
                &ancestors,
                "live warp reply\nsecond line",
                &[],
                &|| true,
            )
        });
        assert_eq!(sent, Ok(()));
        assert!(landed(1, "live warp reply"), "the session read it");
        assert!(read(1).contains("\\u001b[200~"), "as a bracketed paste");
        for other in [0, 2] {
            assert_eq!(
                read(other),
                before[other],
                "{} read nothing",
                sessions[other].0
            );
        }
        let after = looping(|| native::read(false));
        assert!(
            matches!(&after, Some(crate::clipboard::history::Content::Text(t)) if t == "live marker"),
            "the clipboard came back, got {after:?}"
        );

        // A key reaches its own tab only.
        let (focus_url, app) = warp(2);
        let (pid, ancestors) = (sessions[2].1, located[2].ancestors.clone());
        assert_eq!(
            looping(move || press(pid, app, &focus_url, &ancestors, Key::Down, 1)),
            Ok(())
        );
        assert!(landed(2, "\\u001b[B"), "the down arrow arrived");

        // A session suspended in a tab while something else runs there is not typed into.
        if let Some(taken) = std::env::var("OPENBAR_LIVE_WARP_TAKEN")
            .ok()
            .and_then(|p| p.parse::<u32>().ok())
        {
            let (focus_url, app) = warp(0);
            let ancestors = located[0].ancestors.clone();
            let sent = looping(move || {
                send(
                    taken,
                    app,
                    &focus_url,
                    &ancestors,
                    "never typed",
                    &[],
                    &|| true,
                )
            });
            assert_eq!(sent, Err(DeliveryError::Unsure(Doubt::Taken)));
        }
    }
}
