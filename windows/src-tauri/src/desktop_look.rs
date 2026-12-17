// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! How the person's desktop looks, for Settings › Layout's preview: the
//! wallpaper Windows shows and how it lays it out, the desktop colour, and
//! the taskbar's alignment, mode and search. Read when the page opens;
//! nothing is kept or sent anywhere. Linux has none yet, and the page draws
//! a stand-in desktop.

use serde::Serialize;

#[derive(Clone, Debug, Default, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DesktopLook {
    /// The picture as a data URL; none for a solid colour or one that can't be read.
    pub wallpaper: Option<String>,
    /// "Choose a fit for your desktop image": fill, fit, stretch, tile, center or span.
    pub fit: &'static str,
    /// "#rrggbb", around a fitted or centred picture, or the whole desktop without one.
    pub color: Option<String>,
    /// "center" (Windows 11's default) or "left".
    pub taskbar_align: &'static str,
    pub light_taskbar: bool,
    /// How the taskbar shows Search: hidden, icon, box or label.
    pub search: &'static str,
    /// The regional format ("pl-PL") the taskbar's clock is written in.
    pub locale: Option<String>,
}

/// A wallpaper larger than this is not sent to the page; the stand-in shows instead.
#[cfg_attr(not(windows), allow(dead_code))]
const LIMIT: u64 = 16 * 1024 * 1024;

/// The registry's WallpaperStyle and TileWallpaper as the fit Settings names.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn fit_from(style: &str, tile: &str) -> &'static str {
    match (style.trim(), tile.trim()) {
        ("0", "1") => "tile",
        ("0", _) => "center",
        ("2", _) => "stretch",
        ("6", _) => "fit",
        ("22", _) => "span",
        _ => "fill",
    }
}

/// "R G B" from Control Panel\Colors\Background as "#rrggbb".
#[cfg_attr(not(windows), allow(dead_code))]
pub fn color_from(rgb: &str) -> Option<String> {
    let parts: Vec<u8> = rgb
        .split_whitespace()
        .map(str::parse)
        .collect::<Result<_, _>>()
        .ok()?;
    let [r, g, b] = parts.as_slice() else {
        return None;
    };
    Some(format!("#{r:02x}{g:02x}{b:02x}"))
}

/// SearchboxTaskbarMode: 0 hidden, 1 icon, 2 box, 3 icon and label; unset is the box.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn search_from(mode: Option<u32>) -> &'static str {
    match mode {
        Some(0) => "hidden",
        Some(1) => "icon",
        Some(3) => "label",
        _ => "box",
    }
}

/// Looks like a locale name ("pl-PL", "zh-Hant-TW"): letters, digits and hyphens.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn is_locale_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 85
        && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
        && !name.starts_with('-')
}

/// A picture's bytes as a data URL, its type read from the bytes; anything else is none.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn picture_data_url(bytes: &[u8]) -> Option<String> {
    use base64::Engine;
    let kind = match bytes {
        [0xFF, 0xD8, 0xFF, ..] => "image/jpeg",
        [0x89, b'P', b'N', b'G', ..] => "image/png",
        [b'B', b'M', ..] => "image/bmp",
        [b'G', b'I', b'F', b'8', ..] => "image/gif",
        [
            b'R',
            b'I',
            b'F',
            b'F',
            _,
            _,
            _,
            _,
            b'W',
            b'E',
            b'B',
            b'P',
            ..,
        ] => "image/webp",
        _ => return None,
    };
    Some(format!(
        "data:{kind};base64,{}",
        base64::engine::general_purpose::STANDARD.encode(bytes)
    ))
}

/// A picture file, if it is one and not too large.
#[cfg_attr(not(windows), allow(dead_code))]
fn picture_file(path: &std::path::Path) -> Option<String> {
    let metadata = std::fs::metadata(path).ok()?;
    if !metadata.is_file() || metadata.len() == 0 || metadata.len() > LIMIT {
        return None;
    }
    picture_data_url(&std::fs::read(path).ok()?)
}

#[tauri::command]
pub async fn desktop_look() -> Option<DesktopLook> {
    tauri::async_runtime::spawn_blocking(read)
        .await
        .ok()
        .flatten()
}

#[cfg(windows)]
fn read() -> Option<DesktopLook> {
    use crate::taskbar::{windows_light_taskbar, windows_reg_dword, windows_taskbar_left_aligned};
    const DESKTOP: &str = r"Control Panel\Desktop";
    let source = hkcu_string(DESKTOP, "WallPaper").unwrap_or_default();
    // An empty WallPaper is a solid colour; Windows may keep an old copy around.
    let wallpaper = if source.trim().is_empty() {
        None
    } else {
        // What Windows shows: its own copy, made when the wallpaper was set,
        // which stays when the original file is moved.
        std::env::var_os("APPDATA")
            .map(|folder| {
                std::path::PathBuf::from(folder)
                    .join(r"Microsoft\Windows\Themes\TranscodedWallpaper")
            })
            .and_then(|copy| picture_file(&copy))
            .or_else(|| picture_file(std::path::Path::new(source.trim())))
    };
    Some(DesktopLook {
        wallpaper,
        fit: fit_from(
            &hkcu_string(DESKTOP, "WallpaperStyle").unwrap_or_default(),
            &hkcu_string(DESKTOP, "TileWallpaper").unwrap_or_default(),
        ),
        color: hkcu_string(r"Control Panel\Colors", "Background").and_then(|rgb| color_from(&rgb)),
        taskbar_align: if windows_taskbar_left_aligned() == Some(true) {
            "left"
        } else {
            "center"
        },
        light_taskbar: windows_light_taskbar() == Some(true),
        search: search_from(windows_reg_dword(
            r"Software\Microsoft\Windows\CurrentVersion\Search",
            "SearchboxTaskbarMode",
        )),
        locale: hkcu_string(r"Control Panel\International", "LocaleName")
            .filter(|name| is_locale_name(name)),
    })
}

#[cfg(not(windows))]
fn read() -> Option<DesktopLook> {
    None
}

/// A string under HKEY_CURRENT_USER, None when it is not set.
#[cfg(windows)]
fn hkcu_string(key: &str, name: &str) -> Option<String> {
    use windows::Win32::System::Registry::{
        HKEY_CURRENT_USER, RRF_RT_REG_EXPAND_SZ, RRF_RT_REG_SZ, RegGetValueW,
    };
    use windows::core::HSTRING;
    let (key, name) = (HSTRING::from(key), HSTRING::from(name));
    let flags = RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ;
    let mut size = 0u32;
    unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            &key,
            &name,
            flags,
            None,
            None,
            Some(&mut size),
        )
        .ok()
        .ok()?;
        let mut buffer = vec![0u16; size as usize / 2 + 1];
        RegGetValueW(
            HKEY_CURRENT_USER,
            &key,
            &name,
            flags,
            None,
            Some(buffer.as_mut_ptr().cast()),
            Some(&mut size),
        )
        .ok()
        .ok()?;
        let end = buffer.iter().position(|c| *c == 0).unwrap_or(buffer.len());
        Some(String::from_utf16_lossy(&buffer[..end]))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fits_follow_windows_settings() {
        assert_eq!(fit_from("10", "0"), "fill");
        assert_eq!(fit_from("6", "0"), "fit");
        assert_eq!(fit_from("2", "0"), "stretch");
        assert_eq!(fit_from("0", "1"), "tile");
        assert_eq!(fit_from("0", "0"), "center");
        assert_eq!(fit_from("22", "0"), "span");
        // Unset or unknown values show as Windows' default.
        assert_eq!(fit_from("", ""), "fill");
        assert_eq!(fit_from("7", "1"), "fill");
    }

    #[test]
    fn desktop_colours_become_hex() {
        assert_eq!(color_from("0 0 0").as_deref(), Some("#000000"));
        assert_eq!(color_from(" 0 120 215 ").as_deref(), Some("#0078d7"));
        assert_eq!(color_from("255 255").as_deref(), None);
        assert_eq!(color_from("256 0 0").as_deref(), None);
        assert_eq!(color_from("red").as_deref(), None);
    }

    #[test]
    fn search_modes_map_to_what_the_taskbar_shows() {
        assert_eq!(search_from(Some(0)), "hidden");
        assert_eq!(search_from(Some(1)), "icon");
        assert_eq!(search_from(Some(2)), "box");
        assert_eq!(search_from(Some(3)), "label");
        assert_eq!(search_from(None), "box");
    }

    #[test]
    fn locale_names_are_plain() {
        assert!(is_locale_name("pl-PL"));
        assert!(is_locale_name("zh-Hant-TW"));
        assert!(!is_locale_name(""));
        assert!(!is_locale_name("-PL"));
        assert!(!is_locale_name("pl_PL"));
        assert!(!is_locale_name("pl-PL\"><script>"));
    }

    #[test]
    fn only_pictures_become_data_urls() {
        assert!(
            picture_data_url(&[0xFF, 0xD8, 0xFF, 0xE0, 0, 0])
                .unwrap()
                .starts_with("data:image/jpeg;base64,")
        );
        assert!(
            picture_data_url(b"BM\0\0\0\0")
                .unwrap()
                .starts_with("data:image/bmp;base64,")
        );
        assert!(
            picture_data_url(b"RIFF\0\0\0\0WEBPVP8 ")
                .unwrap()
                .starts_with("data:image/webp;base64,")
        );
        assert_eq!(picture_data_url(b"<svg onload=alert(1)>"), None);
        assert_eq!(picture_data_url(b""), None);
    }

    #[test]
    fn missing_or_empty_files_are_no_picture() {
        let folder =
            std::env::temp_dir().join(format!("openbar-desktop-look-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        let empty = folder.join("empty");
        std::fs::write(&empty, b"").unwrap();
        let text = folder.join("text");
        std::fs::write(&text, b"not a picture").unwrap();
        let png = folder.join("picture");
        std::fs::write(&png, [0x89, b'P', b'N', b'G', 1, 2, 3]).unwrap();
        assert_eq!(picture_file(&folder.join("missing")), None);
        assert_eq!(picture_file(&folder), None);
        assert_eq!(picture_file(&empty), None);
        assert_eq!(picture_file(&text), None);
        assert!(
            picture_file(&png)
                .unwrap()
                .starts_with("data:image/png;base64,")
        );
        let _ = std::fs::remove_dir_all(&folder);
    }
}
