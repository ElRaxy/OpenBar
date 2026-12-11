// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Keep Awake on Linux, where Windows holds a power request: the session asks
//! for the PC, and unless only the system has to stay up its display, not to
//! idle to sleep in the ways desktops listen for, and holds them until it ends.
//!
//! - systemd-logind's `Inhibit`, which returns a file that, while it is open,
//!   keeps the system from idling to sleep (`systemd-inhibit` does the same),
//! - the desktop's own power manager and screensaver, which keep the display
//!   from blanking and the screen from locking while a cookie they gave is
//!   held (`org.freedesktop.ScreenSaver` and, for XFCE's and KDE's power
//!   managers, `org.freedesktop.PowerManagement`).
//!
//! When only the system has to stay up (an agent works, #443) the screensaver
//! is left out and GNOME's session manager is asked instead, for suspend
//! alone: GNOME sleeps on idle unless gnome-session lists a suspend inhibitor,
//! and logind's file does not stop it, because logind lets a user's own
//! suspend request through that user's inhibitors (systemd's
//! `verify_shutdown_creds`) and gnome-settings-daemon asks as the user.
//!
//! Like the Mac's idle assertions this does not stop a closed lid or the power
//! button from sleeping the PC. `keep_awake.rs` includes this file as `imp`,
//! for the request it builds is that module's own.

use std::collections::HashMap;
use std::sync::Mutex;
use std::sync::atomic::{AtomicIsize, Ordering};

use zbus::blocking::{Connection, Proxy, connection::Builder};
use zbus::zvariant::OwnedFd;

const WHO: &str = "Openbar";
const WHY: &str = "Keep awake is on";

/// A desktop service that takes an inhibit request for a cookie: its bus
/// name, the path and interface of the object, and which way it is asked.
struct Desktop {
    name: &'static str,
    path: &'static str,
    interface: &'static str,
    /// GNOME's session manager takes (app, window, reason, flags) and gives
    /// back with `Uninhibit`; the freedesktop services take (app, reason) and
    /// give back with `UnInhibit`.
    gnome: bool,
}

const DESKTOPS: [Desktop; 4] = [
    Desktop {
        name: "org.freedesktop.ScreenSaver",
        path: "/org/freedesktop/ScreenSaver",
        interface: "org.freedesktop.ScreenSaver",
        gnome: false,
    },
    Desktop {
        name: "org.freedesktop.ScreenSaver",
        path: "/ScreenSaver",
        interface: "org.freedesktop.ScreenSaver",
        gnome: false,
    },
    Desktop {
        name: "org.freedesktop.PowerManagement",
        path: "/org/freedesktop/PowerManagement/Inhibit",
        interface: "org.freedesktop.PowerManagement.Inhibit",
        gnome: false,
    },
    Desktop {
        name: "org.gnome.SessionManager",
        path: "/org/gnome/SessionManager",
        interface: "org.gnome.SessionManager",
        gnome: true,
    },
];

/// The display stays on too: the screensavers and the power manager.
const WITH_DISPLAY: [usize; 3] = [0, 1, 2];
/// Only the system stays up: the power manager, and GNOME's session manager
/// for suspend alone, so the screen still blanks and locks.
const SYSTEM_ONLY: [usize; 2] = [2, 3];

/// gnome-session's flag for "don't suspend" (`GSM_INHIBITOR_FLAG_SUSPEND`).
const GNOME_SUSPEND: u32 = 4;

/// How long one call to logind or a desktop service may take.
const METHOD_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(3);

/// What a session holds while it runs.
struct Held {
    /// The file logind watches: closing it ends the inhibitor.
    #[allow(dead_code)] // held for what dropping it does
    logind: Option<OwnedFd>,
    /// The session bus connection the cookies belong to; they end with it.
    session: Option<Connection>,
    cookies: Vec<(usize, u32)>,
}

static HELD: Mutex<Option<HashMap<isize, Held>>> = Mutex::new(None);
static NEXT: AtomicIsize = AtomicIsize::new(1);

fn logind(system: &Connection) -> zbus::Result<OwnedFd> {
    Proxy::new(
        system,
        "org.freedesktop.login1",
        "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager",
    )?
    .call("Inhibit", &("idle:sleep", WHO, WHY, "block"))
}

fn cookie(session: &Connection, desktop: usize) -> zbus::Result<u32> {
    let desktop = &DESKTOPS[desktop];
    let proxy = Proxy::new(session, desktop.name, desktop.path, desktop.interface)?;
    if desktop.gnome {
        proxy.call("Inhibit", &(WHO, 0u32, WHY, GNOME_SUSPEND))
    } else {
        proxy.call("Inhibit", &(WHO, WHY))
    }
}

/// Takes the requests the two buses will give, from logind and the
/// `desktops` that answer; an error only when none does.
fn acquire_with(
    system: Option<&Connection>,
    session: Option<&Connection>,
    desktops: &[usize],
) -> Result<Held, String> {
    let logind = system.and_then(|bus| logind(bus).ok());
    let mut cookies = Vec::new();
    if let Some(bus) = session {
        // One request to each desktop service that answers, but only one to a
        // name that shows up under two paths.
        let mut asked = Vec::new();
        for &index in desktops {
            let name = DESKTOPS[index].name;
            if asked.contains(&name) {
                continue;
            }
            if let Ok(cookie) = cookie(bus, index) {
                asked.push(name);
                cookies.push((index, cookie));
            }
        }
    }
    if logind.is_none() && cookies.is_empty() {
        return Err(
            "Neither systemd-logind nor the desktop's power manager took the request".into(),
        );
    }
    Ok(Held {
        logind,
        session: session.cloned().filter(|_| !cookies.is_empty()),
        cookies,
    })
}

impl Held {
    fn release(self) {
        if let Some(bus) = &self.session {
            for (desktop, cookie) in &self.cookies {
                let desktop = &DESKTOPS[*desktop];
                let method = if desktop.gnome {
                    "Uninhibit"
                } else {
                    "UnInhibit"
                };
                if let Ok(proxy) = Proxy::new(bus, desktop.name, desktop.path, desktop.interface) {
                    let _ = proxy.call::<_, _, ()>(method, &(*cookie,));
                }
            }
        }
        // Dropping the rest closes logind's file and the connection.
    }
}

/// A bus connection whose calls give up after `METHOD_TIMEOUT`.
fn with_timeout(builder: Builder<'_>) -> zbus::Result<Connection> {
    builder.method_timeout(METHOD_TIMEOUT).build()
}

/// A session's request, to give back with `release`.
pub fn acquire(keep_display_on: bool) -> Result<isize, String> {
    // An agent's hold is taken on the sessions thread, so a desktop service
    // that owns its name but never answers must not stall it (zbus waits
    // forever by default).
    let system = Builder::system().and_then(with_timeout).ok();
    let session = Builder::session().and_then(with_timeout).ok();
    let desktops: &[usize] = if keep_display_on {
        &WITH_DISPLAY
    } else {
        &SYSTEM_ONLY
    };
    let held = acquire_with(system.as_ref(), session.as_ref(), desktops)?;
    let id = NEXT.fetch_add(1, Ordering::SeqCst);
    HELD.lock()
        .unwrap()
        .get_or_insert_with(HashMap::new)
        .insert(id, held);
    Ok(id)
}

pub fn release(id: isize) {
    let held = HELD
        .lock()
        .unwrap()
        .as_mut()
        .and_then(|held| held.remove(&id));
    if let Some(held) = held {
        held.release();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::linux::testbus::PrivateBus;
    use std::io::Read;
    use std::os::fd::{FromRawFd, OwnedFd as StdFd};
    use std::sync::Arc;

    type Log = Arc<Mutex<Vec<String>>>;

    /// logind, which hands out the write end of a pipe the test reads.
    struct Logind(Log, Arc<Mutex<Option<StdFd>>>);

    #[zbus::interface(name = "org.freedesktop.login1.Manager")]
    impl Logind {
        fn inhibit(&self, what: String, who: String, why: String, mode: String) -> OwnedFd {
            self.0
                .lock()
                .unwrap()
                .push(format!("logind Inhibit {what} {who} {why} {mode}"));
            self.1
                .lock()
                .unwrap()
                .take()
                .expect("one inhibitor a test")
                .into()
        }
    }

    /// A desktop's inhibit service, counting its cookies from 100.
    struct Desktop(Log, &'static str);

    #[zbus::interface(name = "org.freedesktop.ScreenSaver")]
    impl Desktop {
        fn inhibit(&self, application: String, reason: String) -> u32 {
            self.0
                .lock()
                .unwrap()
                .push(format!("{} Inhibit {application} {reason}", self.1));
            100
        }
        fn un_inhibit(&self, cookie: u32) {
            self.0
                .lock()
                .unwrap()
                .push(format!("{} UnInhibit {cookie}", self.1));
        }
    }

    struct Power(Log);

    #[zbus::interface(name = "org.freedesktop.PowerManagement.Inhibit")]
    impl Power {
        fn inhibit(&self, application: String, reason: String) -> u32 {
            self.0
                .lock()
                .unwrap()
                .push(format!("power Inhibit {application} {reason}"));
            7
        }
        fn un_inhibit(&self, cookie: u32) {
            self.0
                .lock()
                .unwrap()
                .push(format!("power UnInhibit {cookie}"));
        }
    }

    /// GNOME's session manager, with its own argument list and `Uninhibit`.
    struct Gnome(Log);

    #[zbus::interface(name = "org.gnome.SessionManager")]
    impl Gnome {
        fn inhibit(&self, app_id: String, toplevel_xid: u32, reason: String, flags: u32) -> u32 {
            self.0.lock().unwrap().push(format!(
                "gnome Inhibit {app_id} {toplevel_xid} {reason} {flags}"
            ));
            42
        }
        fn uninhibit(&self, cookie: u32) {
            self.0
                .lock()
                .unwrap()
                .push(format!("gnome Uninhibit {cookie}"));
        }
    }

    /// A desktop service that owns its name but answers too late.
    struct Stuck;

    #[zbus::interface(name = "org.freedesktop.PowerManagement.Inhibit")]
    impl Stuck {
        fn inhibit(&self, _application: String, _reason: String) -> u32 {
            std::thread::sleep(std::time::Duration::from_secs(8));
            1
        }
    }

    /// A pipe: its read end for the test, its write end for logind to give away.
    fn pipe() -> (std::fs::File, StdFd) {
        let mut ends = [0i32; 2];
        // SAFETY: `ends` has room for the two descriptors pipe(2) writes.
        assert_eq!(unsafe { libc::pipe(ends.as_mut_ptr()) }, 0);
        // SAFETY: both descriptors are new and owned by nothing else.
        unsafe {
            (
                std::fs::File::from_raw_fd(ends[0]),
                StdFd::from_raw_fd(ends[1]),
            )
        }
    }

    #[test]
    fn a_session_asks_logind_and_the_desktop_and_gives_both_back() {
        let (Some(system), Some(session)) = (PrivateBus::start(), PrivateBus::start()) else {
            eprintln!("skipped: dbus-daemon is not installed");
            return;
        };
        let log = Log::default();
        let (mut watcher, writer) = pipe();
        let fd = Arc::new(Mutex::new(Some(writer)));
        let _logind = system.serve("org.freedesktop.login1", |b| {
            b.serve_at("/org/freedesktop/login1", Logind(log.clone(), fd.clone()))
                .unwrap()
        });
        let _saver = session.serve("org.freedesktop.ScreenSaver", |b| {
            b.serve_at(
                "/org/freedesktop/ScreenSaver",
                Desktop(log.clone(), "saver"),
            )
            .unwrap()
        });
        let _power = session.serve("org.freedesktop.PowerManagement", |b| {
            b.serve_at(
                "/org/freedesktop/PowerManagement/Inhibit",
                Power(log.clone()),
            )
            .unwrap()
        });
        let held = acquire_with(
            Some(&system.connect()),
            Some(&session.connect()),
            &WITH_DISPLAY,
        )
        .unwrap();
        // The pipe is still open: the one write end is held.
        let mut open = [0u8; 1];
        // SAFETY: a plain fcntl on a descriptor this test owns.
        unsafe {
            libc::fcntl(
                std::os::fd::AsRawFd::as_raw_fd(&watcher),
                libc::F_SETFL,
                libc::O_NONBLOCK,
            )
        };
        assert_eq!(
            watcher.read(&mut open).unwrap_err().kind(),
            std::io::ErrorKind::WouldBlock
        );
        let calls = log.lock().unwrap().clone();
        assert_eq!(
            calls,
            [
                "logind Inhibit idle:sleep Openbar Keep awake is on block",
                "saver Inhibit Openbar Keep awake is on",
                "power Inhibit Openbar Keep awake is on",
            ]
        );
        held.release();
        // The cookies went back, and logind's file is closed: the pipe reads as ended.
        let calls = log.lock().unwrap().clone();
        assert_eq!(calls[3..], ["saver UnInhibit 100", "power UnInhibit 7"]);
        for _ in 0..50 {
            if watcher.read(&mut open).is_ok_and(|n| n == 0) {
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        panic!("logind's file was not closed");
    }

    #[test]
    fn either_request_alone_is_enough_and_neither_is_an_error() {
        let Some(session) = PrivateBus::start() else {
            eprintln!("skipped: dbus-daemon is not installed");
            return;
        };
        // No logind at all (no system bus), only a power manager.
        let log = Log::default();
        let _power = session.serve("org.freedesktop.PowerManagement", |b| {
            b.serve_at(
                "/org/freedesktop/PowerManagement/Inhibit",
                Power(log.clone()),
            )
            .unwrap()
        });
        let held = acquire_with(None, Some(&session.connect()), &WITH_DISPLAY).unwrap();
        assert!(held.logind.is_none() && held.cookies == [(2, 7)]);
        held.release();
        assert_eq!(
            log.lock().unwrap().last().map(String::as_str),
            Some("power UnInhibit 7")
        );
        // Neither: nothing keeps the PC awake, and that is said.
        let empty = PrivateBus::start().unwrap();
        assert!(acquire_with(None, Some(&empty.connect()), &WITH_DISPLAY).is_err());
        assert!(acquire_with(None, None, &SYSTEM_ONLY).is_err());
    }

    /// An agent's hold (#443) keeps the PC up but lets the screen blank:
    /// logind alone does not stop GNOME, which suspends as the user.
    #[test]
    fn the_system_alone_asks_for_suspend_and_leaves_the_screensaver_out() {
        let (Some(system), Some(session)) = (PrivateBus::start(), PrivateBus::start()) else {
            eprintln!("skipped: dbus-daemon is not installed");
            return;
        };
        let log = Log::default();
        let (_watcher, writer) = pipe();
        let fd = Arc::new(Mutex::new(Some(writer)));
        let _logind = system.serve("org.freedesktop.login1", |b| {
            b.serve_at("/org/freedesktop/login1", Logind(log.clone(), fd.clone()))
                .unwrap()
        });
        let _saver = session.serve("org.freedesktop.ScreenSaver", |b| {
            b.serve_at(
                "/org/freedesktop/ScreenSaver",
                Desktop(log.clone(), "saver"),
            )
            .unwrap()
        });
        let _power = session.serve("org.freedesktop.PowerManagement", |b| {
            b.serve_at(
                "/org/freedesktop/PowerManagement/Inhibit",
                Power(log.clone()),
            )
            .unwrap()
        });
        let _gnome = session.serve("org.gnome.SessionManager", |b| {
            b.serve_at("/org/gnome/SessionManager", Gnome(log.clone()))
                .unwrap()
        });
        let held = acquire_with(
            Some(&system.connect()),
            Some(&session.connect()),
            &SYSTEM_ONLY,
        )
        .unwrap();
        assert_eq!(
            log.lock().unwrap().clone(),
            [
                "logind Inhibit idle:sleep Openbar Keep awake is on block",
                "power Inhibit Openbar Keep awake is on",
                "gnome Inhibit Openbar 0 Keep awake is on 4",
            ]
        );
        held.release();
        assert_eq!(
            log.lock().unwrap()[3..],
            ["power UnInhibit 7", "gnome Uninhibit 42"]
        );

        // GNOME alone, as on a GNOME desktop without logind's answer.
        let log = Log::default();
        let only_gnome = PrivateBus::start().unwrap();
        let _gnome = only_gnome.serve("org.gnome.SessionManager", |b| {
            b.serve_at("/org/gnome/SessionManager", Gnome(log.clone()))
                .unwrap()
        });
        let held = acquire_with(None, Some(&only_gnome.connect()), &SYSTEM_ONLY).unwrap();
        assert_eq!(held.cookies, [(3, 42)]);
        held.release();
    }

    #[test]
    #[ignore = "asks this desktop's logind and power manager to keep it awake for a moment"]
    fn this_desktop_takes_the_request_and_gives_it_back() {
        let list = || {
            let out = std::process::Command::new("systemd-inhibit")
                .arg("--list")
                .output()
                .unwrap();
            String::from_utf8_lossy(&out.stdout).into_owned()
        };
        assert!(
            !list().contains(WHO),
            "an Openbar inhibitor is already held:\n{}",
            list()
        );
        let id = acquire(true).expect("neither logind nor a power manager took it");
        let held = list();
        println!("{held}");
        let cookies = HELD.lock().unwrap().as_ref().unwrap()[&id].cookies.clone();
        println!("the desktop's cookies: {cookies:?}");
        // logind lists what is held in its own order ("sleep:idle").
        assert!(
            held.contains("Openbar") && held.contains("sleep:idle") && held.contains("block"),
            "logind does not list it"
        );
        release(id);
        std::thread::sleep(std::time::Duration::from_millis(300));
        assert!(!list().contains(WHO), "still listed after release");
    }

    /// An agent's hold is taken on the sessions thread: a service that never
    /// answers must cost seconds, not stall the session list.
    #[test]
    fn a_desktop_service_that_hangs_is_given_up_on() {
        let Some(session) = PrivateBus::start() else {
            eprintln!("skipped: dbus-daemon is not installed");
            return;
        };
        let log = Log::default();
        let _stuck = session.serve("org.freedesktop.PowerManagement", |b| {
            b.serve_at("/org/freedesktop/PowerManagement/Inhibit", Stuck)
                .unwrap()
        });
        let _gnome = session.serve("org.gnome.SessionManager", |b| {
            b.serve_at("/org/gnome/SessionManager", Gnome(log.clone()))
                .unwrap()
        });
        let bus = with_timeout(Builder::address(session.address.as_str()).unwrap()).unwrap();
        let started = std::time::Instant::now();
        let held = acquire_with(None, Some(&bus), &SYSTEM_ONLY).unwrap();
        assert!(
            started.elapsed() < METHOD_TIMEOUT + std::time::Duration::from_secs(2),
            "waited {:?}",
            started.elapsed()
        );
        assert_eq!(held.cookies, [(3, 42)]);
        held.release();
    }
}
