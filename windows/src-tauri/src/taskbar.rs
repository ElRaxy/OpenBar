// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Conservative taskbar geometry. A widget is shown only after the shell's
//! accessibility tree gives us both the app buttons and the notification area.
//! Nothing here moves Explorer's buttons or injects into its process.

use serde::Serialize;

#[derive(Clone, Copy, Debug, Default, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Layout {
    pub supported: bool,
    pub reason: &'static str,
    pub left_aligned: bool,
    pub x: f64,
    pub y: f64,
    pub height: f64,
    pub left_start: f64,
    pub left_end: f64,
    pub right_start: f64,
    pub right_end: f64,
    /// The taskbar's own theme (Windows mode), which can differ from the
    /// apps' (app mode) that the page's prefers-color-scheme follows.
    /// On Linux it is read from the panel's pixels; None where neither works:
    /// the page falls back to its own.
    pub light_taskbar: Option<bool>,
}

/// Occupied button rectangles already filtered to the bar, in physical pixels.
/// Keep the space beside the app cluster; never infer a gap through the tray.
fn free_slots(
    bar_left: i32,
    bar_right: i32,
    mut occupied: Vec<(i32, i32)>,
) -> Option<(bool, i32, i32, i32, i32)> {
    occupied.sort_unstable();
    occupied.dedup();
    let mut groups = Vec::<(i32, i32, usize)>::new();
    for (left, right) in occupied {
        if let Some(last) = groups.last_mut()
            && left <= last.1 + 16
        {
            last.1 = last.1.max(right);
            last.2 += 1;
            continue;
        }
        groups.push((left, right, 1));
    }
    let center = (bar_left + bar_right) / 2;
    let (apps_index, _) = groups
        .iter()
        .enumerate()
        .filter(|(i, group)| *i + 1 < groups.len() && group.2 >= 2)
        .min_by_key(|(_, group)| ((group.0 + group.1) / 2 - center).abs())?;
    let apps = groups[apps_index];
    let tray = groups.get(apps_index + 1)?;
    let left_start = if apps_index == 0 {
        bar_left + 8
    } else {
        groups[apps_index - 1].1 + 8
    };
    let left_end = apps.0 - 8;
    let right_start = apps.1 + 8;
    let right_end = tray.0 - 8;
    if right_end <= right_start {
        return None;
    }
    Some((
        apps.0 - bar_left < (bar_right - bar_left) / 5,
        left_start,
        left_end,
        right_start,
        right_end,
    ))
}

#[tauri::command]
pub async fn taskbar_probe<R: tauri::Runtime>(
    window: tauri::WebviewWindow<R>,
    primary: Option<bool>,
) -> Layout {
    #[cfg(windows)]
    {
        use windows::Win32::Foundation::RECT;
        let monitor = if primary.unwrap_or(false) {
            window.primary_monitor()
        } else {
            window.current_monitor()
        };
        let Ok(Some(monitor)) = monitor else {
            return Layout::default();
        };
        let position = monitor.position();
        let size = monitor.size();
        let display = RECT {
            left: position.x,
            top: position.y,
            right: position.x + size.width as i32,
            bottom: position.y + size.height as i32,
        };
        // HWND is not Send; the raw value crosses to the blocking thread.
        let own = window.hwnd().map(|hwnd| hwnd.0 as isize).unwrap_or(0);
        tauri::async_runtime::spawn_blocking(move || windows_probe(display, own))
            .await
            .unwrap_or_default()
    }
    #[cfg(target_os = "linux")]
    {
        let monitor = if primary.unwrap_or(false) {
            window.primary_monitor()
        } else {
            window.current_monitor()
        };
        let Ok(Some(monitor)) = monitor else {
            return Layout::default();
        };
        let position = monitor.position();
        let size = monitor.size();
        let display = (
            position.x,
            position.y,
            size.width as i32,
            size.height as i32,
        );
        tauri::async_runtime::spawn_blocking(move || linux_probe(display))
            .await
            .unwrap_or_default()
    }
    #[cfg(not(any(windows, target_os = "linux")))]
    {
        let _ = (window, primary);
        Layout::default()
    }
}

#[cfg(target_os = "linux")]
fn linux_probe(display: (i32, i32, i32, i32)) -> Layout {
    use x11rb::connection::Connection;
    use x11rb::protocol::xproto::{AtomEnum, ConnectionExt as _};
    use x11rb::rust_connection::RustConnection;

    let mut result = Layout::default();
    let session = std::env::var("XDG_SESSION_TYPE").unwrap_or_default();
    let desktop = std::env::var("XDG_CURRENT_DESKTOP")
        .unwrap_or_default()
        .to_ascii_uppercase();
    if !session.eq_ignore_ascii_case("x11") {
        result.reason = "wayland";
        return result;
    }
    if desktop.contains("GNOME") {
        result.reason = "gnome";
        return result;
    }
    if !(desktop.contains("KDE") || desktop.contains("XFCE")) {
        return result;
    }
    let Ok((connection, screen)) = RustConnection::connect(None) else {
        return result;
    };
    let Some(root) = connection
        .setup()
        .roots
        .get(screen)
        .map(|screen| screen.root)
    else {
        return result;
    };
    let Some(list) = crate::linux::x11::atom(&connection, "_NET_CLIENT_LIST") else {
        return result;
    };
    let Some(kind) = crate::linux::x11::atom(&connection, "_NET_WM_WINDOW_TYPE") else {
        return result;
    };
    let Some(dock) = crate::linux::x11::atom(&connection, "_NET_WM_WINDOW_TYPE_DOCK") else {
        return result;
    };
    let Some(pid_atom) = crate::linux::x11::atom(&connection, "_NET_WM_PID") else {
        return result;
    };
    let Some(reply) = connection
        .get_property(false, root, list, AtomEnum::WINDOW, 0, 4096)
        .ok()
        .and_then(|cookie| cookie.reply().ok())
    else {
        return result;
    };
    let Some(windows) = reply.value32() else {
        return result;
    };
    let mut panel = None;
    for window in windows {
        let Some(types) = connection
            .get_property(false, window, kind, AtomEnum::ATOM, 0, 16)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
        else {
            continue;
        };
        if !types
            .value32()
            .is_some_and(|mut items| items.any(|item| item == dock))
        {
            continue;
        }
        let Some(geometry) = connection
            .get_geometry(window)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
        else {
            continue;
        };
        let Some(origin) = connection
            .translate_coordinates(window, root, 0, 0)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
        else {
            continue;
        };
        let (x, y, width, height) = (
            i32::from(origin.dst_x),
            i32::from(origin.dst_y),
            i32::from(geometry.width),
            i32::from(geometry.height),
        );
        if x < display.0
            || x + width > display.0 + display.2
            || y + height > display.1 + display.3 + 2
            || y < display.1 + display.3 - 120
            || width < display.2 / 2
            || !(24..=100).contains(&height)
        {
            continue;
        }
        let Some(pid_reply) = connection
            .get_property(false, window, pid_atom, AtomEnum::CARDINAL, 0, 1)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
        else {
            continue;
        };
        let Some(pid) = pid_reply.value32().and_then(|mut ids| ids.next()) else {
            continue;
        };
        panel = Some((window, x, y, width, height, pid));
        break;
    }
    let Some((panel_window, x, y, width, height, pid)) = panel else {
        return result;
    };
    let Some(a11y) = crate::linux::atspi::Accessibility::open() else {
        return result;
    };
    let Some(app) = a11y.application(pid) else {
        return result;
    };
    let mut queue = std::collections::VecDeque::from([app]);
    let mut occupied = Vec::new();
    let mut examined = 0;
    while let Some(node) = queue.pop_front() {
        examined += 1;
        if examined > 256 {
            break;
        }
        if let Some(message) = a11y.call(&node, "org.a11y.atspi.Component", "GetExtents", &(0u32,))
            && let Ok((left, top, w, h)) = message.body().deserialize::<(i32, i32, i32, i32)>()
            && w >= 12
            // A 40 px XFCE panel's workspace pager is 284 px wide: the cap
            // never drops below 400 px, and grows with a scaled bar.
            && w <= (height * 6).max(400)
            && h >= 12
            && h <= height + 12
            && left >= x
            && left + w <= x + width
            && top < y + height - 8
            && top + h > y + 8
        {
            occupied.push((left, left + w));
        }
        queue.extend(a11y.children(&node));
    }
    let Some((left_aligned, left_start, left_end, right_start, right_end)) =
        free_slots(x, x + width, occupied)
    else {
        return result;
    };
    result.supported = true;
    // The panel's theme can differ from the apps' (a light panel under a dark
    // GTK theme): read it from the panel's own pixels in the free space.
    let (free_start, free_end) = if right_end > right_start {
        (right_start, right_end)
    } else {
        (left_start, left_end)
    };
    result.light_taskbar = panel_pixel_light(
        &connection,
        panel_window,
        (free_start + free_end) / 2 - x,
        height / 2,
    );
    result.left_aligned = left_aligned;
    result.x = f64::from(x - display.0);
    result.y = f64::from(y - display.1);
    result.height = f64::from(height);
    result.left_start = f64::from(left_start - display.0);
    result.left_end = f64::from(left_end - display.0);
    result.right_start = f64::from(right_start - display.0);
    result.right_end = f64::from(right_end - display.0);
    result
}

/// Whether the panel window is light at (x, y) of its own: one pixel read
/// from the window (its own contents, under a compositor too).
#[cfg(target_os = "linux")]
fn panel_pixel_light(
    connection: &x11rb::rust_connection::RustConnection,
    window: u32,
    x: i32,
    y: i32,
) -> Option<bool> {
    use x11rb::protocol::xproto::{ConnectionExt as _, ImageFormat};
    let image = connection
        .get_image(
            ImageFormat::Z_PIXMAP,
            window,
            i16::try_from(x).ok()?,
            i16::try_from(y).ok()?,
            1,
            1,
            !0,
        )
        .ok()?
        .reply()
        .ok()?;
    // 24- and 32-bit visuals store a pixel as blue, green, red (and pad).
    let [blue, green, red, ..] = image.data[..] else {
        return None;
    };
    let luma = 0.2126 * f64::from(red) + 0.7152 * f64::from(green) + 0.0722 * f64::from(blue);
    Some(luma > 128.0)
}

#[cfg(windows)]
fn windows_probe(display: windows::Win32::Foundation::RECT, own: isize) -> Layout {
    use windows::Win32::Foundation::RECT;
    use windows::Win32::System::Com::{CLSCTX_INPROC_SERVER, CoCreateInstance};
    use windows::Win32::UI::Accessibility::{
        CUIAutomation8, IUIAutomation, TreeScope_Descendants, UIA_ButtonControlTypeId,
        UIA_CheckBoxControlTypeId, UIA_EditControlTypeId, UIA_ListItemControlTypeId,
    };
    use windows::Win32::UI::WindowsAndMessaging::{FindWindowExW, FindWindowW, GetWindowRect};
    use windows::core::{PCWSTR, w};

    let mut result = Layout::default();
    let mut candidates = Vec::new();
    if let Ok(hwnd) = unsafe { FindWindowW(w!("Shell_TrayWnd"), PCWSTR::null()) } {
        candidates.push(hwnd);
    }
    let mut previous = None;
    while let Ok(hwnd) =
        unsafe { FindWindowExW(None, previous, w!("Shell_SecondaryTrayWnd"), PCWSTR::null()) }
    {
        candidates.push(hwnd);
        previous = Some(hwnd);
    }
    let Some((hwnd, bar)) = candidates.into_iter().find_map(|hwnd| {
        let mut bar = RECT::default();
        if unsafe { GetWindowRect(hwnd, &mut bar) }.is_err() {
            return None;
        }
        let center = ((bar.left + bar.right) / 2, (bar.top + bar.bottom) / 2);
        (center.0 >= display.left
            && center.0 < display.right
            && center.1 >= display.top
            && center.1 < display.bottom)
            .then_some((hwnd, bar))
    }) else {
        return result;
    };
    if bar.right - bar.left < 400 || bar.bottom - bar.top < 24 {
        return result;
    }
    keep_above_taskbar(own, hwnd);
    if bar.top < display.bottom - 120 || bar.bottom < display.bottom - 4 {
        result.reason = "position";
        return result;
    }
    // A vertical or auto-hidden taskbar cannot safely host a visible widget.
    if bar.right - bar.left < (bar.bottom - bar.top) * 4 {
        result.reason = "position";
        return result;
    }
    let Ok(_apartment) = crate::com::Apartment::mta() else {
        return result;
    };
    let Ok(automation): Result<IUIAutomation, _> =
        (unsafe { CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER) })
    else {
        return result;
    };
    let Ok(root) = (unsafe { automation.ElementFromHandle(hwnd) }) else {
        return result;
    };
    let Ok(condition) = (unsafe { automation.CreateTrueCondition() }) else {
        return result;
    };
    let Ok(elements) = (unsafe { root.FindAll(TreeScope_Descendants, &condition) }) else {
        return result;
    };
    let mut occupied = Vec::<(i32, i32)>::new();
    let count = unsafe { elements.Length() }.unwrap_or(0).min(500);
    for index in 0..count {
        let Ok(element) = (unsafe { elements.GetElement(index) }) else {
            continue;
        };
        let Ok(kind) = (unsafe { element.CurrentControlType() }) else {
            continue;
        };
        if ![
            UIA_ButtonControlTypeId,
            UIA_CheckBoxControlTypeId,
            UIA_EditControlTypeId,
            UIA_ListItemControlTypeId,
        ]
        .contains(&kind)
        {
            continue;
        }
        let Ok(rect) = (unsafe { element.CurrentBoundingRectangle() }) else {
            continue;
        };
        let width = rect.right - rect.left;
        let height = rect.bottom - rect.top;
        // The cap keeps containers out. It is at least 400 px and grows with
        // the bar, so a search box at 200 % (440 px on a 96 px bar) still
        // counts as occupied.
        if width < 12
            || width > ((bar.bottom - bar.top) * 6).max(400)
            || height < 12
            || height > bar.bottom - bar.top + 12
            || rect.left < bar.left
            || rect.right > bar.right
            || rect.top > bar.bottom - 8
            || rect.bottom < bar.top + 8
        {
            continue;
        }
        occupied.push((rect.left, rect.right));
    }
    // Adjacent buttons form one group; the dense cluster nearest the middle
    // is the app list, and the rightmost cluster stays reserved for the tray.
    let Some((left_aligned, left_start, left_end, right_start, right_end)) =
        free_slots(bar.left, bar.right, occupied)
    else {
        return result;
    };
    result.supported = true;
    result.light_taskbar = windows_light_taskbar();
    // Many open windows push a centred app list to the left edge; the
    // setting says where it really is. The buttons' place decides only when
    // neither the setting nor the build can be read.
    result.left_aligned = windows_taskbar_left_aligned().unwrap_or(left_aligned);
    result.x = f64::from(bar.left - display.left);
    result.y = f64::from(bar.top - display.top);
    result.height = f64::from(bar.bottom - bar.top);
    result.left_start = f64::from(left_start - display.left);
    result.left_end = f64::from(left_end - display.left);
    result.right_start = f64::from(right_start - display.left);
    result.right_end = f64::from(right_end - display.left);
    result
}

/// Whether the taskbar's buttons sit at its left end (Taskbar behaviors ›
/// alignment). Unset: centred on Windows 11 (build 22000 on), left on
/// Windows 10; None when the build cannot be read either.
#[cfg(windows)]
pub(crate) fn windows_taskbar_left_aligned() -> Option<bool> {
    windows_reg_dword(
        r"Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced",
        "TaskbarAl",
    )
    .map(|value| value == 0)
    .or_else(|| {
        crate::diagnostics::registry(
            r"SOFTWARE\Microsoft\Windows NT\CurrentVersion",
            "CurrentBuild",
        )
        .and_then(|build| build.parse::<u32>().ok())
        .map(|build| build < 22000)
    })
}

/// Whether the taskbar is light: Settings › Personalization › Colors, "Choose
/// your default Windows mode" (SystemUsesLightTheme; absent before 1903,
/// when the taskbar was always dark).
#[cfg(windows)]
pub(crate) fn windows_light_taskbar() -> Option<bool> {
    windows_reg_dword(
        r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
        "SystemUsesLightTheme",
    )
    .map(|value| value != 0)
}

/// A DWORD under HKEY_CURRENT_USER, None when it is not set.
#[cfg(windows)]
pub(crate) fn windows_reg_dword(key: &str, name: &str) -> Option<u32> {
    use windows::Win32::System::Registry::{HKEY_CURRENT_USER, RRF_RT_REG_DWORD, RegGetValueW};
    use windows::core::HSTRING;
    let mut value = 0u32;
    let mut size = 4u32;
    unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            &HSTRING::from(key),
            &HSTRING::from(name),
            RRF_RT_REG_DWORD,
            None,
            Some((&mut value as *mut u32).cast()),
            Some(&mut size),
        )
    }
    .ok()
    .ok()?;
    Some(value)
}

/// Explorer raises the (also topmost) taskbar whenever it is touched or
/// refreshes, which leaves the widget drawn underneath it. Put our window back
/// on top only when the taskbar sits above it, without activating it.
#[cfg(windows)]
fn keep_above_taskbar(own: isize, taskbar: windows::Win32::Foundation::HWND) {
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::{
        GW_HWNDPREV, GetWindow, HWND_TOPMOST, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOOWNERZORDER,
        SWP_NOSIZE, SetWindowPos,
    };
    if own == 0 {
        return;
    }
    let own = HWND(own as *mut _);
    let mut above = unsafe { GetWindow(own, GW_HWNDPREV) };
    while let Ok(hwnd) = above {
        if hwnd.is_invalid() {
            return;
        }
        if hwnd == taskbar {
            let _ = unsafe {
                SetWindowPos(
                    own,
                    Some(HWND_TOPMOST),
                    0,
                    0,
                    0,
                    0,
                    SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER,
                )
            };
            return;
        }
        above = unsafe { GetWindow(hwnd, GW_HWNDPREV) };
    }
}

#[cfg(test)]
mod tests {
    use super::free_slots;

    #[test]
    fn centered_windows_buttons_leave_both_safe_gaps() {
        let buttons = vec![
            (8, 198),
            (919, 975),
            (978, 1253),
            (1255, 1310),
            (1310, 1365),
            (1365, 1420),
            (1420, 1475),
            (1475, 1530),
            (1530, 1585),
            (1585, 1640),
            (2338, 2378),
            (2383, 2413),
            (2418, 2448),
            (2458, 2540),
        ];
        assert_eq!(
            free_slots(0, 2560, buttons),
            Some((false, 206, 911, 1648, 2330))
        );
    }

    #[test]
    fn left_aligned_buttons_force_the_right_gap() {
        let buttons = vec![
            (8, 64),
            (65, 120),
            (120, 175),
            (175, 230),
            (900, 940),
            (945, 1000),
        ];
        assert_eq!(free_slots(0, 1024, buttons), Some((true, 8, 0, 238, 892)));
    }

    #[test]
    fn wide_search_box_stays_in_the_app_cluster() {
        // Windows 11 at 200 %: Widgets, Start, a 440 px search box, apps, tray.
        let buttons = vec![
            (12, 316),
            (1299, 1389),
            (1393, 1833),
            (1837, 1925),
            (1925, 2013),
            (2013, 2101),
            (3371, 3435),
            (3435, 3499),
        ];
        let (_, _, left_end, _, _) = free_slots(0, 3840, buttons).unwrap();
        assert_eq!(left_end, 1291);
    }

    #[test]
    fn unknown_tray_never_claims_space() {
        assert_eq!(free_slots(0, 1024, vec![(400, 456), (456, 512)]), None);
    }
}
