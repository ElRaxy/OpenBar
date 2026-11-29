// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Alacritty on Linux (X11), where one process owns every window and a window
//! is one shell (#326). The shell's environment names its window,
//! `ALACRITTY_WINDOW_ID`, which on X11 is the X window itself. Open raises
//! exactly that window; a reply raises it, checks it is in front, pastes
//! through the clipboard (Ctrl+Shift+V, Alacritty's paste), presses Return,
//! then puts the clipboard and the focus back. Alacritty has no command that
//! types into a window, and nothing is typed when the window is not the one the
//! session runs in or loses the keyboard on the way.

use std::collections::HashMap;
use std::sync::atomic::{AtomicIsize, Ordering};
use std::time::{Duration, Instant};

use x11rb::connection::Connection;
use x11rb::protocol::xproto::{ConnectionExt as _, KEY_PRESS_EVENT, KEY_RELEASE_EVENT, Window};
use x11rb::protocol::xtest::ConnectionExt as _;
use x11rb::rust_connection::RustConnection;

use super::x11;
use crate::clipboard::native::{self, Payload};
use crate::hosts::wezterm::{self, Step};

/// The variable Alacritty puts in its shell's environment: the X window id.
pub const WINDOW: &str = "ALACRITTY_WINDOW_ID";

/// Between the keys of a shortcut: a burst makes a busy terminal lose the paste.
const KEY_GAP: Duration = Duration::from_millis(10);
/// How long Alacritty gets to read the clipboard after a paste, before it is put back.
const PASTE_READ: Duration = Duration::from_millis(250);

/// The window that had the keyboard before the island took it, which gets it
/// back after a reply (0 for none).
static PREVIOUS: AtomicIsize = AtomicIsize::new(0);

pub fn remember_previous(window: isize) {
    PREVIOUS.store(window, Ordering::SeqCst);
}

/// The window the shell's environment names, when it names one.
pub fn window_of(environment: &HashMap<String, String>) -> Option<u32> {
    environment
        .get(WINDOW)?
        .trim()
        .parse::<u32>()
        .ok()
        .filter(|window| *window != 0)
}

/// Whether a window owned by `owner` is the one of a session whose process
/// has `ancestors`: the id in an environment can be stale or another
/// terminal's, and one Alacritty process owns all its windows.
pub fn belongs(owner: Option<u32>, ancestors: &[u32]) -> bool {
    owner.is_some_and(|pid| ancestors.contains(&pid))
}

fn connect() -> Option<(RustConnection, Window)> {
    let (connection, screen) = RustConnection::connect(None).ok()?;
    let root = connection.setup().roots.get(screen)?.root;
    Some((connection, root))
}

fn owner_of(connection: &RustConnection, window: Window) -> Option<u32> {
    connection
        .get_window_attributes(window)
        .ok()?
        .reply()
        .ok()?;
    x11::pid_of(connection, window, x11::atom(connection, "_NET_WM_PID")?)
}

/// Whether X has the window, and a process above the session owns it.
pub fn holds(window: u32, ancestors: &[u32]) -> bool {
    connect().is_some_and(|(connection, _)| belongs(owner_of(&connection, window), ancestors))
}

/// Whether the X server's input focus is `window` or a window inside it: the
/// manager reports a window active a moment before the keyboard follows, and
/// keys sent in that moment go to the window the person was in.
fn has_keyboard(connection: &RustConnection, root: Window, window: Window) -> bool {
    let Some(mut current) = connection
        .get_input_focus()
        .ok()
        .and_then(|c| c.reply().ok())
        .map(|r| r.focus)
    else {
        return false;
    };
    for _ in 0..8 {
        if current == window {
            return true;
        }
        if current == root || current == 0 {
            return false;
        }
        let Some(parent) = connection
            .query_tree(current)
            .ok()
            .and_then(|c| c.reply().ok())
            .map(|r| r.parent)
        else {
            return false;
        };
        current = parent;
    }
    false
}

fn front(connection: &RustConnection, root: Window) -> Option<Window> {
    x11::active_window(
        connection,
        root,
        x11::atom(connection, "_NET_ACTIVE_WINDOW")?,
    )
}

/// Whether the window is the one in front.
pub fn focused(window: u32) -> Option<bool> {
    let (connection, root) = connect()?;
    Some(front(&connection, root) == Some(window))
}

/// Brings the window forward and waits until the window manager says it is
/// and the keyboard is in it.
fn bring_forward(connection: &RustConnection, root: Window, window: Window) -> bool {
    let Some(active) = x11::atom(connection, "_NET_ACTIVE_WINDOW") else {
        return false;
    };
    let ready = || {
        x11::active_window(connection, root, active) == Some(window)
            && has_keyboard(connection, root, window)
    };
    if !ready() && !x11::activate(connection, root, active, window) {
        return false;
    }
    let deadline = Instant::now() + Duration::from_millis(800);
    while !ready() {
        if Instant::now() > deadline {
            return false;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    true
}

/// Raises the window; true once it is in front.
pub fn focus(window: u32) -> bool {
    connect().is_some_and(|(connection, root)| bring_forward(&connection, root, window))
}

fn keycode(connection: &RustConnection, keysym: u32) -> Option<u8> {
    let setup = connection.setup();
    let (min, max) = (setup.min_keycode, setup.max_keycode);
    let map = connection
        .get_keyboard_mapping(min, max - min + 1)
        .ok()?
        .reply()
        .ok()?;
    let per = usize::from(map.keysyms_per_keycode);
    map.keysyms
        .chunks(per)
        .position(|syms| syms.contains(&keysym))
        .map(|i| min + i as u8)
}

/// Presses the keys in order and releases them in reverse, through XTEST.
fn chord(connection: &RustConnection, root: Window, keysyms: &[u32]) -> bool {
    let Some(codes) = keysyms
        .iter()
        .map(|sym| keycode(connection, *sym))
        .collect::<Option<Vec<u8>>>()
    else {
        return false;
    };
    let mut events: Vec<(u8, u8)> = codes.iter().map(|c| (KEY_PRESS_EVENT, *c)).collect();
    events.extend(codes.iter().rev().map(|c| (KEY_RELEASE_EVENT, *c)));
    events.iter().enumerate().all(|(i, (kind, code))| {
        if i > 0 {
            std::thread::sleep(KEY_GAP);
        }
        // `check` waits for the server, so no key is queued when the connection closes.
        connection
            .xtest_fake_input(*kind, *code, 0, root, 0, 0, 0)
            .is_ok_and(|cookie| cookie.check().is_ok())
    })
}

const CONTROL: u32 = 0xffe3;
const SHIFT: u32 = 0xffe1;
const KEY_V: u32 = 0x76;
const RETURN: u32 = 0xff0d;

/// What a reply needs of the keyboard, the clock and the window.
trait Typist {
    fn paste(&mut self, text: &str) -> bool;
    fn enter(&mut self) -> bool;
    fn wait(&mut self, millis: u64);
    /// Whether the session's window still has the keyboard.
    fn in_front(&mut self) -> bool;
}

/// Plays the steps of a reply, and stops at the first one that finds the
/// window no longer in front: what is not sure is not typed.
fn play(steps: &[Step], typist: &mut impl Typist) -> Result<(), ()> {
    for step in steps {
        if !typist.in_front() {
            return Err(());
        }
        let done = match step {
            Step::Paste(content) => typist.paste(content),
            Step::Enter => typist.enter(),
            Step::Wait(millis) => {
                typist.wait(*millis);
                true
            }
        };
        if !done {
            return Err(());
        }
    }
    Ok(())
}

struct Keyboard<'a> {
    connection: &'a RustConnection,
    root: Window,
    window: Window,
}

impl Typist for Keyboard<'_> {
    fn paste(&mut self, text: &str) -> bool {
        // The history ignores this write, as it ignores a paste from itself.
        native::write(&Payload::Text(text.to_owned()), true)
            && {
                std::thread::sleep(Duration::from_millis(40));
                chord(self.connection, self.root, &[CONTROL, SHIFT, KEY_V])
            }
            && {
                std::thread::sleep(PASTE_READ);
                true
            }
    }

    fn enter(&mut self) -> bool {
        chord(self.connection, self.root, &[RETURN])
    }

    fn wait(&mut self, millis: u64) {
        std::thread::sleep(Duration::from_millis(millis));
    }

    fn in_front(&mut self) -> bool {
        front(self.connection, self.root) == Some(self.window)
            && has_keyboard(self.connection, self.root, self.window)
    }
}

/// What the clipboard held, as something to write back.
fn payload_of(content: crate::clipboard::history::Content) -> Payload {
    use crate::clipboard::history::Content;
    match content {
        Content::Text(text) => Payload::Text(text),
        Content::Image { png, .. } => Payload::Image(png),
        Content::Files(paths) => Payload::Files(paths),
    }
}

/// Types a reply into the window as a paste, then Return, and leaves the
/// clipboard and the keyboard as they were.
pub fn send(window: u32, ancestors: &[u32], text: &str, images: &[String]) -> Result<(), ()> {
    let (connection, root) = connect().ok_or(())?;
    if !belongs(owner_of(&connection, window), ancestors) {
        return Err(());
    }
    let previous = front(&connection, root)
        .map(isize::try_from)
        .and_then(Result::ok);
    let saved = native::read(true);
    if !bring_forward(&connection, root, window) {
        return Err(());
    }
    let result = play(
        &wezterm::steps(text, images),
        &mut Keyboard {
            connection: &connection,
            root,
            window,
        },
    );
    if let Some(content) = saved {
        let _ = native::write(&payload_of(content), true);
    }
    // The window the person was in comes back: the one the island took the
    // keyboard from if it had it, else the one in front before the reply.
    let back = [PREVIOUS.swap(0, Ordering::SeqCst), previous.unwrap_or(0)]
        .into_iter()
        .filter_map(|w| Window::try_from(w).ok())
        .find(|w| *w != 0 && *w != window && owner_of(&connection, *w).is_some());
    if let Some(back) = back {
        let _ = bring_forward(&connection, root, back);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Default)]
    struct Fake {
        log: Vec<String>,
        /// The step after which the window loses the keyboard.
        lose_after: Option<usize>,
    }

    impl Typist for Fake {
        fn paste(&mut self, text: &str) -> bool {
            self.log.push(format!("paste {text}"));
            true
        }
        fn enter(&mut self) -> bool {
            self.log.push("enter".into());
            true
        }
        fn wait(&mut self, millis: u64) {
            self.log.push(format!("wait {millis}"));
        }
        fn in_front(&mut self) -> bool {
            self.lose_after.is_none_or(|n| self.log.len() < n)
        }
    }

    fn environment(value: &str) -> HashMap<String, String> {
        HashMap::from([(WINDOW.to_owned(), value.to_owned())])
    }

    #[test]
    fn the_window_is_the_one_the_shell_names() {
        assert_eq!(window_of(&environment("56623111")), Some(56_623_111));
        assert_eq!(window_of(&environment(" 42 ")), Some(42));
        assert_eq!(window_of(&environment("0")), None);
        assert_eq!(window_of(&environment("0x2a")), None, "only the decimal id");
        assert_eq!(window_of(&environment("")), None);
        assert_eq!(window_of(&HashMap::new()), None);
    }

    #[test]
    fn a_window_is_the_sessions_only_when_a_process_above_it_owns_it() {
        assert!(belongs(Some(300), &[100, 200, 300]));
        assert!(
            !belongs(Some(999), &[100, 200, 300]),
            "another terminal's window"
        );
        assert!(!belongs(None, &[100, 200, 300]), "a window X no longer has");
    }

    #[test]
    fn a_reply_pastes_then_presses_return() {
        let mut fake = Fake::default();
        assert!(play(&wezterm::steps("run the tests", &[]), &mut fake).is_ok());
        assert_eq!(fake.log, ["paste run the tests", "wait 80", "enter"]);
    }

    #[test]
    fn nothing_more_is_typed_once_the_window_loses_the_keyboard() {
        let mut fake = Fake {
            lose_after: Some(1),
            ..Fake::default()
        };
        assert!(play(&wezterm::steps("run the tests", &[]), &mut fake).is_err());
        assert_eq!(
            fake.log,
            ["paste run the tests"],
            "the Return never goes to another window"
        );
    }

    #[test]
    fn an_image_is_pasted_as_its_path_before_the_text() {
        let mut fake = Fake::default();
        let steps = wezterm::steps("look", &["/tmp/a.png".to_owned()]);
        assert!(play(&steps, &mut fake).is_ok());
        assert_eq!(
            fake.log.first().map(String::as_str),
            Some("paste /tmp/a.png")
        );
        assert_eq!(fake.log.last().map(String::as_str), Some("enter"));
    }

    /// Needs a real Alacritty with several windows on the X display in `DISPLAY`:
    /// `OPENBAR_LIVE_ALACRITTY=<window>,<log file the shell appends to>,<pid>...`.
    #[test]
    #[ignore = "needs a real Alacritty and an X display"]
    fn live_reply_lands_in_its_own_window() {
        let spec = std::env::var("OPENBAR_LIVE_ALACRITTY").expect("OPENBAR_LIVE_ALACRITTY");
        let mut parts = spec.split(',');
        let window: u32 = parts.next().unwrap().parse().unwrap();
        let log = parts.next().unwrap().to_owned();
        let ancestors: Vec<u32> = parts.map(|p| p.parse().unwrap()).collect();
        assert!(
            holds(window, &ancestors),
            "X has the window and the shell's terminal owns it"
        );
        assert!(send(window, &ancestors, "live reply", &[]).is_ok());
        std::thread::sleep(Duration::from_millis(500));
        let text = std::fs::read_to_string(&log).unwrap_or_default();
        assert!(
            text.lines().any(|l| l == "live reply"),
            "the shell read it, got {text:?}"
        );
    }
}
