// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Typing into a session's console and finding its window (Windows only).
//! The island runs itself as a helper (`--console <pid> <action>`) that
//! attaches to the claude process's console, so the island never shares a
//! console, nor the Ctrl+C a person presses in it. The reply goes in as a
//! bracketed paste, which keeps line breaks as text, then Return.

use std::io::{Read, Write};
use std::os::windows::process::CommandExt;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use windows::Win32::Foundation::{CloseHandle, GENERIC_READ, GENERIC_WRITE, HWND, LPARAM};
use windows::Win32::Storage::FileSystem::{
    CreateFileW, FILE_SHARE_READ, FILE_SHARE_WRITE, OPEN_EXISTING,
};
use windows::Win32::System::Console::{
    AttachConsole, FreeConsole, GetConsoleTitleW, GetConsoleWindow, INPUT_RECORD, INPUT_RECORD_0,
    KEY_EVENT, KEY_EVENT_RECORD, KEY_EVENT_RECORD_0, SetConsoleTitleW, WriteConsoleInputW,
};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    VK_DOWN, VK_ESCAPE, VK_RETURN, VK_SPACE, VK_TAB,
};
use windows::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GA_ROOTOWNER, GW_OWNER, GetAncestor, GetWindow, GetWindowThreadProcessId,
    IsIconic, IsWindowVisible, SW_RESTORE, SetForegroundWindow, ShowWindow,
};
use windows::core::{BOOL, w};

const CREATE_NO_WINDOW: u32 = 0x0800_0000;

/// A `Type` action names no `enter`: Return follows the words, as before.
fn returns() -> bool {
    true
}
const ESC: char = '\u{1b}';

/// A key pressed once, unless the action says how many times.
fn once() -> u32 {
    1
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "action", rename_all = "camelCase")]
pub enum Action {
    Type {
        text: String,
        images: Vec<String>,
        /// Plain keys and a later Return, for a program that reads key
        /// events rather than a terminal's byte stream (Codex's TUI): it
        /// shows a bracketed paste's markers as text, and takes a Return that
        /// follows typing closely as part of a paste.
        #[serde(default)]
        plain: bool,
        /// Whether Return follows the words. Without it the words wait, so
        /// the session can be looked at again before a later `Key` sends
        /// them: a dialog that opened meanwhile would take the Return (#497).
        #[serde(default = "returns")]
        enter: bool,
    },
    /// Presses Return or Ctrl-C as keys, nothing pasted: Grok CLI's
    /// prompt takes them for yes and no (#243).
    Key { interrupt: bool },
    /// Presses the down arrow (`down`) as a key, for Hermes's menu (#244),
    /// or Space (`space`) or Escape (`escape`) for Qwen Code's (#239).
    Press {
        key: String,
        /// That many times in one write: Ctrl-U for each row of Claude
        /// Code's input a stop put the prompt back in (#309).
        #[serde(default = "once")]
        times: u32,
    },
    /// Prints the window that shows the console, then the console's title
    /// on the next line (#210).
    Tab,
    /// Names the console `title` and prints the title it had: Alacritty shows
    /// a console's title on its window, which tells its windows apart (#326).
    Title { title: String },
    /// Names the console `title` again if it still bears `mark`: a console
    /// named since keeps its new title.
    Restore { title: String, mark: String },
    /// Prints whether the console reads keys one by one (line input off, as
    /// a program's prompt sets it) and its last `rows` lines up to the
    /// cursor, as JSON: Aider's questions are read off the screen (#314).
    /// With `window`, the lines go down to the window's bottom instead:
    /// Claude Code keeps its cursor in the prompt box, above the box's lower
    /// edge and the footer that names its mode (#497).
    Screen {
        rows: u16,
        #[serde(default)]
        window: bool,
    },
}

/// Runs the helper for claude process `pid` and returns what it printed.
pub fn run_helper(pid: u32, action: Action) -> Result<String, String> {
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let mut child = Command::new(exe)
        .args(["--console", &pid.to_string()])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .creation_flags(CREATE_NO_WINDOW)
        .spawn()
        .map_err(|e| e.to_string())?;
    if let Some(mut stdin) = child.stdin.take() {
        let _ = stdin.write_all(&serde_json::to_vec(&action).map_err(|e| e.to_string())?);
    }
    let images = match &action {
        Action::Type { images, .. } => images.len(),
        Action::Tab
        | Action::Title { .. }
        | Action::Restore { .. }
        | Action::Screen { .. }
        | Action::Key { .. }
        | Action::Press { .. } => 0,
    };
    let deadline = Instant::now() + Duration::from_secs_f64(6.0 + 1.5 * images as f64);
    loop {
        if let Some(status) = child.try_wait().map_err(|e| e.to_string())? {
            let mut out = String::new();
            if let Some(mut stdout) = child.stdout.take() {
                let _ = stdout.read_to_string(&mut out);
            }
            return if status.success() {
                Ok(out)
            } else {
                Err(format!("helper exited with {status}"))
            };
        }
        if Instant::now() > deadline {
            let _ = child.kill();
            return Err("helper timed out".into());
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

/// The helper's own entry point: `Openbar.exe --console <pid>`, the action as JSON on stdin.
pub fn helper_main(pid: u32) -> ! {
    let mut input = Vec::new();
    let _ = std::io::stdin().read_to_end(&mut input);
    let code = match serde_json::from_slice::<Action>(&input) {
        Ok(action) => match helper(pid, action) {
            Ok(out) => {
                print!("{out}");
                let _ = std::io::stdout().flush();
                0
            }
            Err(_) => 1,
        },
        Err(_) => 2,
    };
    std::process::exit(code)
}

fn helper(pid: u32, action: Action) -> windows::core::Result<String> {
    unsafe {
        let _ = FreeConsole();
        AttachConsole(pid)?;
        let result = match action {
            Action::Tab => Ok(format!(
                "{}\n{}",
                console_window().0 as isize,
                console_title()
            )),
            Action::Title { title } => {
                let old = console_title();
                set_console_title(&title).map(|_| old)
            }
            Action::Restore { title, mark } => {
                if console_title() == mark {
                    set_console_title(&title)?;
                }
                Ok(String::new())
            }
            Action::Key { interrupt } => press(interrupt).map(|_| String::new()),
            Action::Press { key, times } => press_key(&key, times).map(|_| String::new()),
            Action::Screen { rows, window } => screen(rows, window),
            Action::Type {
                text,
                images,
                plain,
                enter,
            } => if plain {
                type_plain(&text, &images)
            } else {
                type_reply(&text, &images, enter)
            }
            .map(|_| String::new()),
        };
        let _ = FreeConsole();
        result
    }
}

/// What the console reads and shows: its input mode and the lines up to its cursor.
#[derive(Debug, Deserialize, Serialize, PartialEq)]
pub struct Screen {
    /// Line input is off: a program reads keys one by one, at its prompt.
    pub reading: bool,
    pub lines: Vec<String>,
}

/// The console's mode and last lines up to its cursor, through the helper.
pub fn screen_of(pid: u32, rows: u16) -> Option<Screen> {
    let out = run_helper(
        pid,
        Action::Screen {
            rows,
            window: false,
        },
    )
    .ok()?;
    serde_json::from_str(&out).ok()
}

/// The console's last lines down to its window's bottom, through the helper:
/// what shows below the cursor too, as Claude Code's mode footer does.
pub fn window_of(pid: u32, rows: u16) -> Option<Screen> {
    let out = run_helper(pid, Action::Screen { rows, window: true }).ok()?;
    serde_json::from_str(&out).ok()
}

/// The last row a screen read takes: the cursor's, or with `window` the
/// window's bottom when that is lower.
fn last_row(cursor: i16, window_bottom: i16, window: bool) -> i16 {
    if window {
        cursor.max(window_bottom)
    } else {
        cursor
    }
}

/// The most rows a window read takes, however tall the window.
const WINDOW_ROWS: i32 = 400;

/// The first row a screen read takes: `rows` above `last`, or with `window`
/// the whole window. In a tall window Claude Code's prompt and the mode
/// footer under it sit near the top right after it starts (or after
/// /clear), more than `rows` above the window's bottom.
fn first_row(last: i16, rows: u16, window_top: i16, window: bool) -> i16 {
    let from_last = |count: i32| (i32::from(last) - count + 1).max(0);
    if window {
        i32::from(window_top)
            .max(from_last(WINDOW_ROWS))
            .min(from_last(i32::from(rows))) as i16
    } else {
        from_last(i32::from(rows)) as i16
    }
}

unsafe fn screen(rows: u16, window: bool) -> windows::core::Result<String> {
    use windows::Win32::System::Console::{
        CONSOLE_MODE, CONSOLE_SCREEN_BUFFER_INFO, COORD, ENABLE_LINE_INPUT, GetConsoleMode,
        GetConsoleScreenBufferInfo, ReadConsoleOutputCharacterW,
    };
    unsafe {
        let input = console_input()?;
        let mut mode = CONSOLE_MODE::default();
        let got = GetConsoleMode(input, &mut mode);
        let _ = CloseHandle(input);
        got?;
        let output = CreateFileW(
            w!("CONOUT$"),
            (GENERIC_READ | GENERIC_WRITE).0,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            None,
            OPEN_EXISTING,
            Default::default(),
            None,
        )?;
        let mut info = CONSOLE_SCREEN_BUFFER_INFO::default();
        let mut lines = Vec::new();
        if GetConsoleScreenBufferInfo(output, &mut info).is_ok() {
            let width = info.dwSize.X.max(1) as usize;
            let last = last_row(info.dwCursorPosition.Y, info.srWindow.Bottom, window);
            let first = first_row(last, rows, info.srWindow.Top, window);
            for y in first..=last {
                let mut units = vec![0u16; width];
                let mut read = 0u32;
                if ReadConsoleOutputCharacterW(output, &mut units, COORD { X: 0, Y: y }, &mut read)
                    .is_ok()
                {
                    let text = String::from_utf16_lossy(&units[..(read as usize).min(width)]);
                    lines.push(text.trim_end().to_owned());
                }
            }
        }
        let _ = CloseHandle(output);
        let screen = Screen {
            reading: mode.0 & ENABLE_LINE_INPUT.0 == 0,
            lines,
        };
        Ok(serde_json::to_string(&screen).unwrap_or_default())
    }
}

/// The attached console's title.
unsafe fn console_title() -> String {
    let mut title = [0u16; 1024];
    let len = unsafe { GetConsoleTitleW(&mut title) } as usize;
    String::from_utf16_lossy(&title[..len.min(title.len())])
}

unsafe fn set_console_title(title: &str) -> windows::core::Result<()> {
    let wide: Vec<u16> = title.encode_utf16().chain(std::iter::once(0)).collect();
    unsafe { SetConsoleTitleW(windows::core::PCWSTR(wide.as_ptr())) }
}

/// The window that shows the attached console. Under Windows Terminal the
/// console's window is a hidden pseudo-window owned by the terminal's own.
unsafe fn console_window() -> HWND {
    unsafe {
        let console = GetConsoleWindow();
        let root = GetAncestor(console, GA_ROOTOWNER);
        if root.0.is_null() { console } else { root }
    }
}

/// A window of process `pid` is the one in front, and not minimised.
pub fn in_front(pid: u32) -> bool {
    use windows::Win32::UI::WindowsAndMessaging::GetForegroundWindow;
    unsafe {
        let window = GetForegroundWindow();
        if window.0.is_null() || IsIconic(window).as_bool() {
            return false;
        }
        let mut owner = 0;
        GetWindowThreadProcessId(window, Some(&mut owner));
        owner == pid
    }
}

/// Whether the session's own console is in front (#210): a console window
/// of its own when it is the foreground window, a tab of Windows Terminal
/// when its window is and the selected tab bears the console's title, and no
/// other tab does. Windows Terminal is told by its window, not by the
/// processes: as the default terminal it takes over a console started from
/// Explorer without being its parent. None when it can't tell.
pub fn shown(pid: u32) -> Option<bool> {
    use windows::Win32::UI::WindowsAndMessaging::GetForegroundWindow;
    let (window, title) = window_and_title(pid)?;
    let front = unsafe { GetForegroundWindow() == window && !IsIconic(window).as_bool() };
    match class_of(window).as_str() {
        "ConsoleWindowClass" => Some(front),
        TERMINAL_CLASS if !front => Some(false),
        TERMINAL_CLASS => super::tab_shown(&terminal_tabs(window)?, &title),
        _ => None,
    }
}

/// Windows Terminal's top-level windows.
const TERMINAL_CLASS: &str = "CASCADIA_HOSTING_WINDOW_CLASS";

/// The window showing the console of process `pid` and the console's title.
fn window_and_title(pid: u32) -> Option<(HWND, String)> {
    let out = run_helper(pid, Action::Tab).ok()?;
    let (window, title) = out.split_once('\n')?;
    let window = HWND(window.trim().parse::<isize>().ok()? as _);
    (!window.0.is_null()).then(|| (window, title.to_owned()))
}

fn class_of(window: HWND) -> String {
    use windows::Win32::UI::WindowsAndMessaging::GetClassNameW;
    let mut class = [0u16; 128];
    let len = unsafe { GetClassNameW(window, &mut class) }.max(0) as usize;
    String::from_utf16_lossy(&class[..len])
}

/// Brings forward the window showing the console of process `pid`. A
/// Windows Terminal window comes forward on whichever tab was selected, so
/// the console's own tab is selected first; when it can't be told (a tab
/// renamed by hand, or a pane beside others in its tab), the window still
/// comes forward on the tab it shows.
pub fn focus(pid: u32) -> bool {
    let Some((window, title)) = window_and_title(pid) else {
        return false;
    };
    if class_of(window) == TERMINAL_CLASS {
        let _ = select_console_tab(pid, window, &title);
    }
    raise(window.0 as isize)
}

/// Selects the tab of Windows Terminal window `window` that shows the
/// console of process `pid`, titled `title`. A tab is named after its
/// console's title, which other consoles can share and a renamed tab doesn't
/// follow, so the console is named with a mark for a moment (ConPTY passes it
/// on to the tab) and the one tab bearing it is selected. The console gets
/// its title back unless something has named it since. A window of one tab
/// has nothing to switch.
fn select_console_tab(pid: u32, window: HWND, title: &str) -> bool {
    let Ok(_apartment) = crate::com::Apartment::mta() else {
        return false;
    };
    let Some(tabs) = (unsafe { TerminalTabs::of(window) }) else {
        return false;
    };
    if tabs.read().is_none_or(|tabs| tabs.len() < 2) {
        return false;
    }
    let _one_mark = TAB_MARK.lock().unwrap_or_else(|e| e.into_inner());
    let mark = super::warp::mark();
    let old = run_helper(
        pid,
        Action::Title {
            title: mark.clone(),
        },
    );
    let mut selected = false;
    if old.is_ok() {
        let deadline = Instant::now() + Duration::from_millis(800);
        loop {
            selected = tabs.select(&mark);
            if selected || Instant::now() > deadline {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
    }
    // A helper that timed out may have named the console all the same.
    let title = old.unwrap_or_else(|_| title.to_owned());
    let _ = run_helper(pid, Action::Restore { title, mark });
    selected
}

/// One mark in a console's title at a time: a second one would save the
/// first as the title to give back, and the mark would stay.
static TAB_MARK: std::sync::Mutex<()> = std::sync::Mutex::new(());

/// The tabs of a Windows Terminal window, as (name, selected), read through
/// UI Automation.
fn terminal_tabs(window: HWND) -> Option<Vec<(String, bool)>> {
    let _apartment = crate::com::Apartment::mta().ok()?;
    let tabs = unsafe { TerminalTabs::of(window)? }.read()?;
    Some(tabs.into_iter().map(|(_, n, s)| (n, s)).collect())
}

/// A Windows Terminal tab through UI Automation: its element, its name and
/// whether it is selected.
type Tab = (
    windows::Win32::UI::Accessibility::IUIAutomationElement,
    String,
    bool,
);

/// A Windows Terminal window's tabs through UI Automation, read as often as
/// needed.
struct TerminalTabs {
    root: windows::Win32::UI::Accessibility::IUIAutomationElement,
    condition: windows::Win32::UI::Accessibility::IUIAutomationCondition,
}

impl TerminalTabs {
    /// The caller is in a COM apartment, and drops this before leaving it.
    unsafe fn of(window: HWND) -> Option<Self> {
        use windows::Win32::System::Com::{CLSCTX_INPROC_SERVER, CoCreateInstance};
        use windows::Win32::UI::Accessibility::{
            CUIAutomation8, IUIAutomation, UIA_ControlTypePropertyId, UIA_TabItemControlTypeId,
        };
        unsafe {
            let automation: IUIAutomation =
                CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER).ok()?;
            let root = automation.ElementFromHandle(window).ok()?;
            let condition = automation
                .CreatePropertyCondition(
                    UIA_ControlTypePropertyId,
                    &UIA_TabItemControlTypeId.0.into(),
                )
                .ok()?;
            Some(Self { root, condition })
        }
    }

    fn read(&self) -> Option<Vec<Tab>> {
        use windows::Win32::UI::Accessibility::{
            IUIAutomationSelectionItemPattern, TreeScope_Descendants, UIA_SelectionItemPatternId,
        };
        unsafe {
            let found = self
                .root
                .FindAll(TreeScope_Descendants, &self.condition)
                .ok()?;
            let mut tabs = Vec::new();
            for index in 0..found.Length().ok()? {
                let tab = found.GetElement(index).ok()?;
                let name = tab.CurrentName().map(|n| n.to_string()).unwrap_or_default();
                let selected = tab
                    .GetCurrentPatternAs::<IUIAutomationSelectionItemPattern>(
                        UIA_SelectionItemPatternId,
                    )
                    .and_then(|pattern| pattern.CurrentIsSelected())
                    .is_ok_and(|selected| selected.as_bool());
                tabs.push((tab, name, selected));
            }
            Some(tabs)
        }
    }

    /// Selects the one tab named `title`; false when no tab or several are.
    fn select(&self, title: &str) -> bool {
        use windows::Win32::UI::Accessibility::{
            IUIAutomationSelectionItemPattern, UIA_SelectionItemPatternId,
        };
        let Some(tabs) = self.read() else {
            return false;
        };
        let names: Vec<(String, bool)> = tabs.iter().map(|(_, n, s)| (n.clone(), *s)).collect();
        let Some((tab, _, selected)) = super::only_tab(&names, title).map(|i| &tabs[i]) else {
            return false;
        };
        *selected
            || unsafe {
                tab.GetCurrentPatternAs::<IUIAutomationSelectionItemPattern>(
                    UIA_SelectionItemPatternId,
                )
                .and_then(|pattern| pattern.Select())
                .is_ok()
            }
    }
}

/// Electron utility processes own no windows. Search the complete verified
/// ancestor chain, then prefer the window naming the deepest session folder.
pub fn raise_host_window(pids: &[u32], cwd: &str) -> bool {
    let windows = host_windows(pids);
    #[cfg(test)]
    eprintln!("Host windows: {windows:?}");
    if windows.len() == 1 {
        return raise(windows[0].0);
    }
    let hints: Vec<_> = std::path::Path::new(cwd)
        .ancestors()
        .filter_map(|p| p.file_name())
        .map(|p| p.to_string_lossy().to_lowercase())
        .collect();
    for hint in hints {
        let matches: Vec<_> = windows
            .iter()
            .filter(|(_, title)| title.contains(&hint))
            .collect();
        if matches.len() == 1 {
            return raise(matches[0].0);
        }
        if matches.len() > 1 {
            return false;
        }
    }
    false
}

/// Alacritty's window that shows the console of claude process `pid` (#326),
/// among the windows of the processes above it. One Alacritty process owns
/// every window, a window shows one console, and the window's title is the
/// console's. The only window, else the one bearing the console's title when
/// no other does; else the console is named with a mark for a moment, the
/// window bearing it is the one, and the console gets its title back.
pub fn alacritty_window(pid: u32, pids: &[u32]) -> Option<isize> {
    let windows = host_windows(pids);
    if windows.len() == 1 {
        return Some(windows[0].0);
    }
    if windows.is_empty() {
        return None;
    }
    let out = run_helper(pid, Action::Tab).ok()?;
    let (_, title) = out.split_once('\n')?;
    if let Some(window) = super::only_titled(&windows, title) {
        return Some(window);
    }
    let mark = format!(
        "openbar-{:x}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |d| d.as_nanos())
    );
    let old = run_helper(
        pid,
        Action::Title {
            title: mark.clone(),
        },
    )
    .ok()?;
    let deadline = Instant::now() + Duration::from_millis(800);
    let found = loop {
        if let Some(window) = super::only_titled(&host_windows(pids), &mark) {
            break Some(window);
        }
        if Instant::now() > deadline {
            break None;
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    let _ = run_helper(pid, Action::Title { title: old });
    found
}

/// Whether the session's Alacritty window is the one in front (#210); None
/// when it can't be told apart.
pub fn alacritty_shown(pid: u32, pids: &[u32]) -> Option<bool> {
    use windows::Win32::UI::WindowsAndMessaging::GetForegroundWindow;
    let front = unsafe { GetForegroundWindow() };
    if front.0.is_null() || unsafe { IsIconic(front) }.as_bool() {
        return Some(false);
    }
    let mut owner = 0;
    unsafe { GetWindowThreadProcessId(front, Some(&mut owner)) };
    if !pids.contains(&owner) {
        return Some(false);
    }
    let window = alacritty_window(pid, pids)?;
    Some(window == front.0 as isize)
}

/// Warp's window showing the pane of claude process `pid` (#325), among the
/// windows of the processes above it. One Warp process owns every window and
/// a window's title is its focused pane's, so the pane's console is named
/// with a mark for a moment (ConPTY passes it on to Warp): the one window
/// bearing it shows the pane in front, and the console gets its title back.
/// None when no window bears it (the pane isn't in front in any) or several do.
pub fn warp_window(pid: u32, pids: &[u32]) -> Option<isize> {
    let _one_mark = WARP_MARK.lock().unwrap_or_else(|e| e.into_inner());
    warp_window_now(pid, pids)
}

/// One mark in a console's title at a time: a second one would save the
/// first as the title to give back, and the mark would stay.
static WARP_MARK: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn warp_window_now(pid: u32, pids: &[u32]) -> Option<isize> {
    let mark = super::warp::mark();
    let old = run_helper(
        pid,
        Action::Title {
            title: mark.clone(),
        },
    )
    .ok()?;
    let deadline = Instant::now() + Duration::from_millis(800);
    let found = loop {
        let windows = host_windows(pids);
        if windows
            .iter()
            .filter(|(_, title)| title.trim() == mark)
            .count()
            > 1
        {
            break None;
        }
        if let Some(window) = super::only_titled(&windows, &mark) {
            break Some(window);
        }
        if Instant::now() > deadline {
            break None;
        }
        std::thread::sleep(Duration::from_millis(20));
    };
    let _ = run_helper(pid, Action::Title { title: old });
    found
}

/// Whether the session's Warp pane is the one in front (#210): Warp's window
/// in front shows it.
pub fn warp_shown(pid: u32, pids: &[u32]) -> Option<bool> {
    use windows::Win32::UI::WindowsAndMessaging::GetForegroundWindow;
    let front = unsafe { GetForegroundWindow() };
    if front.0.is_null() || unsafe { IsIconic(front) }.as_bool() {
        return Some(false);
    }
    let mut owner = 0;
    unsafe { GetWindowThreadProcessId(front, Some(&mut owner)) };
    if !pids.contains(&owner) {
        return Some(false);
    }
    // Open is marking the title now: can't tell.
    let _one_mark = match WARP_MARK.try_lock() {
        Ok(guard) => guard,
        Err(std::sync::TryLockError::Poisoned(e)) => e.into_inner(),
        Err(std::sync::TryLockError::WouldBlock) => return None,
    };
    Some(warp_window_now(pid, pids) == Some(front.0 as isize))
}

/// Title fallback is confined to candidate hosts, never an arbitrary browser
/// or the island's own session title. Ambiguous titles are left alone.
pub fn raise_session_window(pids: &[u32], title: &str) -> bool {
    if title.trim().is_empty() {
        return false;
    }
    let title = title.to_lowercase();
    let windows = host_windows(pids);
    let matches: Vec<_> = windows.iter().filter(|(_, t)| t.contains(&title)).collect();
    matches.len() == 1 && raise(matches[0].0)
}

fn host_windows(pids: &[u32]) -> Vec<(isize, String)> {
    use windows::Win32::UI::WindowsAndMessaging::GetWindowTextW;
    struct Search<'a> {
        pids: &'a [u32],
        windows: Vec<(isize, String)>,
    }
    unsafe extern "system" fn visit(hwnd: HWND, lparam: LPARAM) -> BOOL {
        let search = unsafe { &mut *(lparam.0 as *mut Search<'_>) };
        let mut owner = 0;
        unsafe { GetWindowThreadProcessId(hwnd, Some(&mut owner)) };
        if search.pids.contains(&owner)
            && unsafe { IsWindowVisible(hwnd) }.as_bool()
            && unsafe { GetWindow(hwnd, GW_OWNER) }.map_or(true, |o| o.0.is_null())
        {
            let mut buf = [0u16; 1024];
            let count = unsafe { GetWindowTextW(hwnd, &mut buf) } as usize;
            search.windows.push((
                hwnd.0 as isize,
                String::from_utf16_lossy(&buf[..count]).to_lowercase(),
            ));
        }
        BOOL(1)
    }
    let mut search = Search {
        pids,
        windows: Vec::new(),
    };
    unsafe {
        let _ = EnumWindows(Some(visit), LPARAM(&mut search as *mut Search<'_> as isize));
    }
    search.windows
}

/// How long Codex's TUI keeps treating keys as one paste after the last;
/// a Return within it becomes a line break (its paste burst, 120 ms).
const PLAIN_SETTLE: Duration = Duration::from_millis(400);

unsafe fn console_input() -> windows::core::Result<windows::Win32::Foundation::HANDLE> {
    unsafe {
        CreateFileW(
            w!("CONIN$"),
            (GENERIC_READ | GENERIC_WRITE).0,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            None,
            OPEN_EXISTING,
            Default::default(),
            None,
        )
    }
}

fn write_records(
    input: windows::Win32::Foundation::HANDLE,
    records: &[INPUT_RECORD],
) -> windows::core::Result<()> {
    let mut written = 0u32;
    let mut offset = 0;
    while offset < records.len() {
        unsafe { WriteConsoleInputW(input, &records[offset..], &mut written)? };
        if written == 0 {
            break;
        }
        offset += written as usize;
    }
    Ok(())
}

/// The reply as plain keys, its line breaks kept inside the paste Codex sees
/// in a quick run of keys, then Return once that run has ended. Images go in
/// as their paths, ahead of the text.
unsafe fn type_plain(text: &str, images: &[String]) -> windows::core::Result<()> {
    let input = unsafe { console_input()? };
    let mut body: Vec<&str> = images.iter().map(String::as_str).collect();
    if !text.is_empty() {
        body.push(text);
    }
    let body = body.join(" ").replace("\r\n", "\n");
    // A line break is Ctrl+J, Codex's own key for one; a bare line feed is dropped.
    let mut keys = Vec::new();
    for (i, line) in body.split('\n').enumerate() {
        if i > 0 {
            keys.extend(ctrl_j());
        }
        keys.extend(records(line));
    }
    let result = (|| {
        write_records(input, &keys)?;
        std::thread::sleep(PLAIN_SETTLE);
        write_records(input, &key(VK_RETURN.0, '\r'))
    })();
    unsafe {
        let _ = CloseHandle(input);
    }
    result
}

unsafe fn type_reply(text: &str, images: &[String], enter: bool) -> windows::core::Result<()> {
    let input = unsafe {
        CreateFileW(
            w!("CONIN$"),
            (GENERIC_READ | GENERIC_WRITE).0,
            FILE_SHARE_READ | FILE_SHARE_WRITE,
            None,
            OPEN_EXISTING,
            Default::default(),
            None,
        )?
    };
    let write = |records: &[INPUT_RECORD]| -> windows::core::Result<()> {
        let mut written = 0u32;
        let mut offset = 0;
        while offset < records.len() {
            unsafe { WriteConsoleInputW(input, &records[offset..], &mut written)? };
            if written == 0 {
                break;
            }
            offset += written as usize;
        }
        Ok(())
    };
    let paste = |content: &str| write(&records(&format!("{ESC}[200~{content}{ESC}[201~")));
    let result = (|| {
        if !images.is_empty() {
            // Claude Code attaches an image when a paste is only its path, and reads it a moment later.
            for image in images {
                paste(image)?;
                std::thread::sleep(Duration::from_millis(60));
            }
            std::thread::sleep(Duration::from_millis(1200 + 300 * images.len() as u64));
        }
        if !text.is_empty() {
            paste(text)?;
        }
        std::thread::sleep(Duration::from_millis(80));
        if enter {
            write(&key(VK_RETURN.0, '\r'))?;
        }
        Ok(())
    })();
    unsafe {
        let _ = CloseHandle(input);
    }
    result
}

/// Return, or Ctrl-C as a key event (a program reading raw keys, as Grok's
/// TUI does, gets it as a key; the console's own handling is off then).
unsafe fn press(interrupt: bool) -> windows::core::Result<()> {
    let input = unsafe { console_input()? };
    let keys = if interrupt {
        let mut keys = key_unit(u16::from(b'C'), 0x03);
        for key in &mut keys {
            // LEFT_CTRL_PRESSED
            key.Event.KeyEvent.dwControlKeyState = 0x0008;
        }
        keys.to_vec()
    } else {
        key(VK_RETURN.0, '\r')
    };
    let result = write_records(input, &keys);
    unsafe {
        let _ = CloseHandle(input);
    }
    result
}

/// An arrow or a character as a key event, for a program that reads raw
/// keys (Hermes's menu, #244).
unsafe fn press_key(name: &str, times: u32) -> windows::core::Result<()> {
    let records = match name {
        "down" => key(VK_DOWN.0, '\0'),
        // Qwen Code's dialogs (#239).
        "space" => key(VK_SPACE.0, ' '),
        "escape" => key(VK_ESCAPE.0, '\u{1b}'),
        // Factory Droid's dialogs (#242): Tab moves on, a number picks.
        "tab" => key(VK_TAB.0, '\t'),
        // Claude Code's next permission mode (#497). Node reads the console
        // in raw mode and turns a key record into its character alone, so
        // Tab with Shift held reaches it as a plain Tab; the terminal
        // sequence for Shift+Tab, as characters, is what Windows Terminal
        // itself hands over for the key.
        "backtab" => records("\u{1b}[Z"),
        // Ctrl-U, a row of Claude Code's input cleared (#309).
        "clearrow" => ctrl_key(b'U', 0x15),
        digit if digit.len() == 1 && ('1'..='9').contains(&digit.chars().next().unwrap_or('0')) => {
            let ch = digit.chars().next().unwrap_or('1');
            key(ch as u16, ch)
        }
        // Cline's dialog (#241): `n` for Deny. A letter's virtual key is its capital.
        letter if letter.len() == 1 && letter.chars().all(|c| c.is_ascii_lowercase()) => {
            let ch = letter.chars().next().unwrap_or('n');
            key(ch.to_ascii_uppercase() as u16, ch)
        }
        _ => return Ok(()),
    };
    let records = records.repeat(times.clamp(1, 400) as usize);
    let input = unsafe { console_input()? };
    let result = write_records(input, &records);
    unsafe {
        let _ = CloseHandle(input);
    }
    result
}

/// Key down and up for every UTF-16 unit of `text`.
fn records(text: &str) -> Vec<INPUT_RECORD> {
    text.encode_utf16()
        .flat_map(|unit| key_unit(0, unit))
        .collect()
}

fn key(virtual_key: u16, ch: char) -> Vec<INPUT_RECORD> {
    key_unit(virtual_key, ch as u16).to_vec()
}

fn ctrl_j() -> [INPUT_RECORD; 2] {
    ctrl_unit(b'J', 0x0a)
}

/// A letter with Ctrl held, as the character it makes.
fn ctrl_key(letter: u8, unit: u16) -> Vec<INPUT_RECORD> {
    ctrl_unit(letter, unit).to_vec()
}

fn ctrl_unit(letter: u8, unit: u16) -> [INPUT_RECORD; 2] {
    let mut keys = key_unit(u16::from(letter), unit);
    for key in &mut keys {
        // LEFT_CTRL_PRESSED
        key.Event.KeyEvent.dwControlKeyState = 0x0008;
    }
    keys
}

fn key_unit(virtual_key: u16, unit: u16) -> [INPUT_RECORD; 2] {
    let event = |down: bool| INPUT_RECORD {
        EventType: KEY_EVENT as u16,
        Event: INPUT_RECORD_0 {
            KeyEvent: KEY_EVENT_RECORD {
                bKeyDown: BOOL::from(down),
                wRepeatCount: 1,
                wVirtualKeyCode: virtual_key,
                wVirtualScanCode: 0,
                uChar: KEY_EVENT_RECORD_0 { UnicodeChar: unit },
                dwControlKeyState: 0,
            },
        },
    };
    [event(true), event(false)]
}

/// Restores and raises a window; allowed while the island handles the person's click.
pub fn raise(handle: isize) -> bool {
    use windows::Win32::System::Threading::{AttachThreadInput, GetCurrentThreadId};
    use windows::Win32::UI::WindowsAndMessaging::{
        BringWindowToTop, GetForegroundWindow, MSG, PM_NOREMOVE, PeekMessageW,
    };
    let hwnd = HWND(handle as _);
    if hwnd.0.is_null() {
        return false;
    }
    unsafe {
        if !IsWindowVisible(hwnd).as_bool() {
            return false;
        }
        if IsIconic(hwnd).as_bool() {
            let _ = ShowWindow(hwnd, SW_RESTORE);
        }
        if GetForegroundWindow() == hwnd {
            return true;
        }
        if SetForegroundWindow(hwnd).as_bool() || GetForegroundWindow() == hwnd {
            return true;
        }
        // Open runs on a worker thread. Temporarily join the foreground
        // input queue so Windows can transfer focus after the user's click.
        let current = GetCurrentThreadId();
        let mut message = MSG::default();
        let _ = PeekMessageW(&mut message, None, 0, 0, PM_NOREMOVE);
        let foreground = GetWindowThreadProcessId(GetForegroundWindow(), None);
        let target = GetWindowThreadProcessId(hwnd, None);
        let attached = current != foreground
            && foreground != 0
            && AttachThreadInput(current, foreground, true).as_bool();
        let target_attached = current != target
            && target != foreground
            && target != 0
            && AttachThreadInput(current, target, true).as_bool();
        let _ = BringWindowToTop(hwnd);
        let activated = SetForegroundWindow(hwnd).as_bool();
        #[cfg(test)]
        eprintln!(
            "Activate: current={current}, foreground={foreground}, target={target}, attached={attached}/{target_attached}, activated={activated}, foreground_window={:?}",
            GetForegroundWindow()
        );
        if target_attached {
            let _ = AttachThreadInput(current, target, false);
        }
        if attached {
            let _ = AttachThreadInput(current, foreground, false);
        }
        activated || GetForegroundWindow() == hwnd
    }
}

/// Raises the first visible top-level window of process `pid`.
pub fn raise_process_window(pid: u32) -> bool {
    struct Search {
        pid: u32,
        found: HWND,
    }
    unsafe extern "system" fn visit(hwnd: HWND, lparam: LPARAM) -> BOOL {
        let search = unsafe { &mut *(lparam.0 as *mut Search) };
        let mut owner = 0u32;
        unsafe { GetWindowThreadProcessId(hwnd, Some(&mut owner)) };
        let unowned = unsafe { GetWindow(hwnd, GW_OWNER) }.map_or(true, |o| o.0.is_null());
        if owner == search.pid && unsafe { IsWindowVisible(hwnd) }.as_bool() && unowned {
            search.found = hwnd;
            return BOOL(0);
        }
        BOOL(1)
    }
    let mut search = Search {
        pid,
        found: HWND::default(),
    };
    unsafe {
        let _ = EnumWindows(Some(visit), LPARAM(&mut search as *mut Search as isize));
    }
    raise(search.found.0 as isize)
}

/// Windows Terminal's hidden console HWND cannot select a background tab.
/// Select the uniquely named tab through its native accessibility provider.
pub fn select_terminal_tab(pids: &[u32], title: &str) -> bool {
    use windows::Win32::System::Com::{CLSCTX_INPROC_SERVER, CoCreateInstance};
    use windows::Win32::UI::Accessibility::{
        CUIAutomation8, IUIAutomation, IUIAutomationSelectionItemPattern, TreeScope_Descendants,
        UIA_ControlTypePropertyId, UIA_SelectionItemPatternId, UIA_TabItemControlTypeId,
    };
    let title = title.trim().to_lowercase();
    if title.is_empty() {
        return false;
    }
    let Ok(_apartment) = crate::com::Apartment::mta() else {
        return false;
    };
    let result = (|| -> windows::core::Result<bool> {
        unsafe {
            let automation: IUIAutomation =
                CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER)?;
            let condition = automation.CreatePropertyCondition(
                UIA_ControlTypePropertyId,
                &UIA_TabItemControlTypeId.0.into(),
            )?;
            let mut found = Vec::new();
            for (handle, _) in host_windows(pids) {
                let hwnd = HWND(handle as _);
                let root = automation.ElementFromHandle(hwnd)?;
                let tabs = root.FindAll(TreeScope_Descendants, &condition)?;
                for index in 0..tabs.Length()? {
                    let tab = tabs.GetElement(index)?;
                    if tab
                        .CurrentName()?
                        .to_string()
                        .to_lowercase()
                        .contains(&title)
                    {
                        found.push((handle, tab));
                    }
                }
            }
            if found.len() != 1 {
                return Ok(false);
            }
            let (handle, tab) = &found[0];
            let pattern = tab.GetCurrentPatternAs::<IUIAutomationSelectionItemPattern>(
                UIA_SelectionItemPatternId,
            )?;
            pattern.Select()?;
            Ok(raise(*handle))
        }
    })();
    result.unwrap_or(false)
}

#[cfg(test)]
mod shift_tab_tests {
    use super::*;

    #[test]
    fn a_cursor_read_ends_at_the_cursor_and_a_window_read_at_the_bottom() {
        // Claude Code in Windows Terminal: the cursor on the prompt's row
        // (23), the box's lower edge and the mode footer below it (24, 25).
        assert_eq!(
            last_row(23, 25, false),
            23,
            "Aider's reads keep the cursor's row"
        );
        assert_eq!(last_row(23, 25, true), 25);
        // A buffer scrolled past its window never reads above the cursor.
        assert_eq!(last_row(30, 25, true), 30);
    }

    #[test]
    fn a_window_read_takes_the_whole_window_however_tall() {
        // Aider's cursor reads keep their rows.
        assert_eq!(first_row(23, 40, 0, false), 0);
        assert_eq!(first_row(100, 40, 0, false), 61);
        // A 26-row window: all of it.
        assert_eq!(first_row(25, 40, 0, true), 0);
        // A maximized window, 70 rows, just after Claude Code starts: the
        // prompt and its footer near the top (rows 3 to 7) are read too.
        let (top, bottom) = (0, 69);
        let first = first_row(last_row(4, bottom, true), 40, top, true);
        assert!(first <= 3, "the footer's rows are read: from {first}");
        // A buffer scrolled far down: only its window, not the scrollback.
        assert_eq!(first_row(last_row(5010, 5029, true), 40, 4960, true), 4960);
        // An absurd window is capped.
        assert_eq!(first_row(9999, 40, 0, true), 9999 - 400 + 1);
    }

    #[test]
    fn a_screen_action_without_window_reads_to_the_cursor() {
        let old: Action = serde_json::from_str(r#"{"action":"screen","rows":1}"#).unwrap();
        assert!(matches!(
            old,
            Action::Screen {
                rows: 1,
                window: false
            }
        ));
        let sent = serde_json::to_string(&Action::Screen {
            rows: 40,
            window: true,
        })
        .unwrap();
        let back: Action = serde_json::from_str(&sent).unwrap();
        assert!(matches!(
            back,
            Action::Screen {
                rows: 40,
                window: true
            }
        ));
    }

    #[test]
    fn shift_tab_goes_as_its_terminal_sequence() {
        let units: Vec<u16> = records("\u{1b}[Z")
            .iter()
            .filter(|record| unsafe { record.Event.KeyEvent }.bKeyDown.as_bool())
            .map(|record| unsafe { record.Event.KeyEvent.uChar.UnicodeChar })
            .collect();
        assert_eq!(units, [0x1b, u16::from(b'['), u16::from(b'Z')]);
    }
}
