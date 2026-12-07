// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! The settings window, opened from the tray or the island's gear.

use tauri::{AppHandle, Manager, Runtime, WebviewUrl, WebviewWindowBuilder};

pub const LABEL: &str = "settings";

/// Opens (or brings forward) the settings window. On Windows a webview
/// built on the thread that runs the event loop never loads (Tauri's
/// synchronous-command deadlock), so the building happens on a worker.
pub fn open<R: Runtime>(app: &AppHandle<R>) {
    let app = app.clone();
    tauri::async_runtime::spawn(async move { show(&app) });
}

fn show<R: Runtime>(app: &AppHandle<R>) {
    if let Some(window) = app.get_webview_window(LABEL) {
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
        return;
    }
    let window = WebviewWindowBuilder::new(app, LABEL, WebviewUrl::App("settings.html".into()))
        .title(format!(
            "Openbar — {}",
            crate::locale::text(app, "settings").trim_end_matches('…')
        ))
        .inner_size(860.0, 620.0)
        .min_inner_size(720.0, 480.0)
        .center();
    let window = glassy(app, window).build();
    if let Ok(window) = window {
        set_taskbar_identity(&window);
    }
}

/// On Windows the window is transparent, so Liquid Glass can show the
/// desktop through it (the classic page paints its own opaque background).
fn glassy<'a, R: Runtime, M: Manager<R>>(
    app: &AppHandle<R>,
    builder: WebviewWindowBuilder<'a, R, M>,
) -> WebviewWindowBuilder<'a, R, M> {
    let builder = builder.transparent(cfg!(windows));
    if !crate::glass::wants_glass(&app.state::<crate::prefs::Prefs>().get()) {
        return builder;
    }
    let builder = builder.theme(Some(tauri::Theme::Dark));
    match crate::glass::window_effects() {
        Some(effects) => builder.effects(effects),
        None => builder,
    }
}

/// The design changed while the window is open.
pub fn apply_design<R: Runtime>(app: &AppHandle<R>, glass: bool) {
    let Some(window) = app.get_webview_window(LABEL) else {
        return;
    };
    if glass {
        let _ = window.set_effects(crate::glass::window_effects());
        let _ = window.set_theme(Some(tauri::Theme::Dark));
    } else {
        let _ = window.set_effects(None);
        let _ = window.set_theme(None);
    }
}

#[tauri::command]
pub async fn open_settings<R: Runtime>(
    app: AppHandle<R>,
    page: Option<String>,
    section: Option<String>,
) {
    // Both go into a script, so only plain lowercase names are taken.
    let plain = |s: &String| !s.is_empty() && s.chars().all(|c| c.is_ascii_lowercase());
    let section = section.filter(plain);
    match page.filter(plain) {
        Some(page) => show_page(&app, &page, section.as_deref()),
        None => show(&app),
    }
}

/// Opens the settings window on one section of a page from outside a
/// command, as the sessions' tray menu does for theirs (#331).
pub fn open_section<R: Runtime>(app: &AppHandle<R>, page: &'static str, section: &'static str) {
    let app = app.clone();
    tauri::async_runtime::spawn(async move { show_page(&app, page, Some(section)) });
}

/// What the settings page runs to bring a section into view: asked for
/// before the page is drawn, and told to a page already showing it.
fn section_script(section: Option<&str>) -> String {
    match section {
        Some(section) => format!(
            "window.__openbarSection = '{section}'; window.dispatchEvent(new CustomEvent('openbar:settings-section', {{ detail: '{section}' }}));"
        ),
        None => String::new(),
    }
}

/// Opens the settings window on one page, as onboarding's link to the
/// usage stats switch in About does (#333).
fn show_page<R: Runtime>(app: &AppHandle<R>, page: &str, section: Option<&str>) {
    if let Some(window) = app.get_webview_window(LABEL) {
        let _ = window.eval(format!(
            "window.dispatchEvent(new CustomEvent('openbar:settings-page', {{ detail: '{page}' }})); {}",
            section_script(section)
        ));
        let _ = window.unminimize();
        let _ = window.show();
        let _ = window.set_focus();
        return;
    }
    let window = WebviewWindowBuilder::new(app, LABEL, WebviewUrl::App("settings.html".into()))
        .initialization_script(format!(
            "if (!location.hash) location.hash = '#{page}'; {}",
            section
                .map(|section| format!("window.__openbarSection = '{section}';"))
                .unwrap_or_default()
        ))
        .title(format!(
            "Openbar — {}",
            crate::locale::text(app, "settings").trim_end_matches('…')
        ))
        .inner_size(860.0, 620.0)
        .min_inner_size(720.0, 480.0)
        .center();
    let window = glassy(app, window).build();
    if let Ok(window) = window {
        set_taskbar_identity(&window);
    }
}

fn set_taskbar_identity<R: Runtime>(window: &tauri::WebviewWindow<R>) {
    #[cfg(windows)]
    {
        use windows::Win32::Foundation::PROPERTYKEY;
        use windows::Win32::System::Com::StructuredStorage::PROPVARIANT;
        use windows::Win32::System::Variant::VT_LPWSTR;
        use windows::Win32::UI::Shell::PropertiesSystem::{
            IPropertyStore, SHGetPropertyStoreForWindow,
        };
        use windows::Win32::UI::Shell::SHStrDupW;
        use windows::core::{GUID, HSTRING};

        const APP_ID: PROPERTYKEY = PROPERTYKEY {
            fmtid: GUID::from_u128(0x9f4c2855_9f79_4b39_a8d0_e1d42de1d5f3),
            pid: 5,
        };
        let settings = window.clone();
        let _ = window.run_on_main_thread(move || {
            // Group Settings with the desktop shortcut. The process keeps its
            // sparse-package identity for Windows notification and calendar APIs.
            let Ok(hwnd) = settings.hwnd() else { return };
            let identifier = HSTRING::from(settings.app_handle().config().identifier.as_str());
            let _ = unsafe {
                (|| {
                    let store: IPropertyStore = SHGetPropertyStoreForWindow(hwnd)?;
                    let mut value = PROPVARIANT::default();
                    let entry = &mut *value.Anonymous.Anonymous;
                    entry.Anonymous.pwszVal = SHStrDupW(&identifier)?;
                    entry.vt = VT_LPWSTR;
                    store.SetValue(&APP_ID, &value)?;
                    store.Commit()
                })()
            };
        });
    }
    #[cfg(not(windows))]
    let _ = window;
}
