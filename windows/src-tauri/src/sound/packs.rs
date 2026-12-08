// SPDX-License-Identifier: GPL-3.0-or-later
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, HashSet};
use std::fs::{self, File, Metadata};
use std::io::{Cursor, Read};
use std::path::{Path, PathBuf};
use std::sync::Mutex;

const MANIFEST: &str = "openbar-sounds.json";
const EVENTS: [&str; 6] = [
    "permission",
    "question",
    "finished",
    "error",
    "limit",
    "started",
];
const FILE_LIMIT: usize = 2_000_000;
const PACK_LIMIT: usize = 10_000_000;
const ZIP_LIMIT: usize = 12_000_000;
const COUNT_LIMIT: usize = 20;
const PCM_SUBFORMAT: [u8; 16] = [
    1, 0, 0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71,
];
static INSTALLATIONS: Mutex<()> = Mutex::new(());

#[derive(Debug, Deserialize)]
struct Manifest {
    name: String,
    #[serde(default)]
    author: Option<String>,
    sounds: BTreeMap<String, String>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Pack {
    id: String,
    name: String,
    events: Vec<String>,
}

fn is_link(meta: &Metadata) -> bool {
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt;
        // Includes junctions and other reparse points.
        meta.file_attributes() & 0x400 != 0
    }
    #[cfg(not(windows))]
    meta.file_type().is_symlink()
}

fn directory(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok_and(|m| m.is_dir() && !is_link(&m))
}

fn regular(path: &Path) -> bool {
    fs::symlink_metadata(path).is_ok_and(|m| m.is_file() && !is_link(&m))
}

fn safe_path(path: &str) -> bool {
    path.len() <= 1024
        && path.split('/').all(|part| {
            !part.is_empty()
                && part != "."
                && part != ".."
                && !part.ends_with([' ', '.'])
                && !part
                    .chars()
                    .any(|c| c.is_control() || "\\:*?\"<>|".contains(c))
        })
}

fn read_bounded(reader: impl Read, limit: usize, name: &str) -> Result<Vec<u8>, String> {
    let mut bytes = Vec::new();
    reader
        .take(limit as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| format!("{name}: {error}"))?;
    if bytes.len() > limit {
        return Err(format!(
            "{name}: file exceeds the {} MB limit.",
            limit / 1_000_000
        ));
    }
    Ok(bytes)
}

#[derive(Default)]
struct Input {
    files: BTreeMap<String, Vec<u8>>,
    names: HashSet<String>,
    total: usize,
}

impl Input {
    fn add(&mut self, name: &str, reader: impl Read, size: u64) -> Result<(), String> {
        if self.files.len() >= COUNT_LIMIT {
            return Err(format!(
                "{name}: a pack can contain at most {COUNT_LIMIT} files."
            ));
        }
        if name != MANIFEST && !name.to_ascii_lowercase().ends_with(".wav") {
            return Err(format!("{name}: only PCM WAV sound files are supported."));
        }
        if !self.names.insert(name.to_ascii_lowercase()) {
            return Err(format!("{name}: duplicate file name."));
        }
        if size > FILE_LIMIT as u64 {
            return Err(format!("{name}: file exceeds the 2 MB limit."));
        }
        if size > (PACK_LIMIT - self.total) as u64 {
            return Err(format!("{name}: pack exceeds the 10 MB limit."));
        }
        let bytes = read_bounded(reader, FILE_LIMIT, name)?;
        self.total += bytes.len();
        if self.total > PACK_LIMIT {
            return Err(format!("{name}: pack exceeds the 10 MB limit."));
        }
        if name != MANIFEST {
            validate_wave(name, &bytes)?;
        }
        self.files.insert(name.to_owned(), bytes);
        Ok(())
    }

    fn folder(&mut self, root: &Path, prefix: &str) -> Result<(), String> {
        for entry in fs::read_dir(root).map_err(|e| e.to_string())? {
            let entry = entry.map_err(|e| e.to_string())?;
            let part = entry
                .file_name()
                .into_string()
                .map_err(|_| "File name is not UTF-8.")?;
            let name = format!("{prefix}{part}");
            if !safe_path(&name) {
                return Err(format!("{name}: unsafe path."));
            }
            let path = entry.path();
            let meta = fs::symlink_metadata(&path).map_err(|e| format!("{name}: {e}"))?;
            if is_link(&meta) || !(meta.is_dir() || meta.is_file()) {
                return Err(format!("{name}: links and special files are not allowed."));
            }
            if meta.is_dir() {
                self.folder(&path, &format!("{name}/"))?;
            } else {
                self.add(
                    &name,
                    File::open(path).map_err(|e| format!("{name}: {e}"))?,
                    meta.len(),
                )?;
            }
        }
        Ok(())
    }

    fn zip(&mut self, bytes: Vec<u8>) -> Result<(), String> {
        let mut archive =
            zip::ZipArchive::new(Cursor::new(&bytes)).map_err(|e| format!("ZIP: {e}"))?;
        let mut central = archive.central_directory_start() as usize;
        for index in 0..archive.len() {
            let mut file = archive
                .by_index(index)
                .map_err(|e| format!("ZIP entry {}: {e}", index + 1))?;
            let name =
                std::str::from_utf8(file.name_raw()).map_err(|_| "ZIP entry name is not UTF-8.")?;
            // ZipArchive indexes by name. Check that it did not skip any duplicate headers.
            if file.central_header_start() != central as u64 {
                return Err(format!(
                    "{name}: duplicate ZIP entry or invalid central directory."
                ));
            }
            let header = bytes
                .get(central..central + 46)
                .ok_or_else(|| format!("{name}: invalid ZIP header."))?;
            central += 46
                + [28, 30, 32]
                    .into_iter()
                    .map(|i| u16::from_le_bytes([header[i], header[i + 1]]) as usize)
                    .sum::<usize>();
            let directory = file.is_dir();
            let path = if directory {
                name.strip_suffix('/').unwrap_or(name)
            } else {
                name
            };
            if !safe_path(path) {
                return Err(format!("{name}: unsafe ZIP path."));
            }
            let kind = file.unix_mode().unwrap_or(0) & 0o170000;
            if file.is_symlink()
                || (kind != 0 && kind != if directory { 0o040000 } else { 0o100000 })
            {
                return Err(format!(
                    "{name}: links and special ZIP entries are not allowed."
                ));
            }
            if directory {
                if file.size() != 0 {
                    return Err(format!("{name}: directory entry contains data."));
                }
                continue;
            }
            let name = name.to_owned();
            let size = file.size();
            self.add(&name, &mut file, size)?;
        }
        if bytes.get(central..central + 4) == Some(b"PK\x01\x02") {
            return Err("ZIP contains a duplicate entry.".into());
        }
        Ok(())
    }

    fn manifest(&self, fallback: Option<&str>) -> Result<Manifest, String> {
        let manifest = if let Some(data) = self.files.get(MANIFEST) {
            let json = data.strip_prefix(b"\xef\xbb\xbf").unwrap_or(data);
            serde_json::from_slice(json).map_err(|e| format!("{MANIFEST}: {e}"))?
        } else {
            let name = fallback.ok_or_else(|| format!("{MANIFEST}: missing from the ZIP root."))?;
            let sounds = EVENTS
                .into_iter()
                .filter_map(|event| {
                    let file = format!("{event}.wav");
                    self.files
                        .contains_key(&file)
                        .then(|| (event.to_owned(), file))
                })
                .collect();
            Manifest {
                name: name.to_owned(),
                author: None,
                sounds,
            }
        };
        if manifest.name.trim().is_empty() || manifest.name.chars().any(char::is_control) {
            return Err(format!(
                "{MANIFEST}: enter a non-empty pack name without control characters."
            ));
        }
        if manifest.sounds.is_empty() {
            return Err(format!(
                "{MANIFEST}: map at least one session event to a WAV file."
            ));
        }
        for (event, file) in &manifest.sounds {
            if !EVENTS.contains(&event.as_str()) {
                return Err(format!("{MANIFEST}: unknown session event {event}."));
            }
            if !safe_path(file) || file == MANIFEST || !self.files.contains_key(file) {
                return Err(format!(
                    "{MANIFEST}: {event} references a missing or invalid WAV file ({file})."
                ));
            }
        }
        Ok(manifest)
    }
}

fn validate_wave(name: &str, bytes: &[u8]) -> Result<(), String> {
    let invalid = || format!("{name}: expected a valid PCM WAV file.");
    let u16_at = |i| u16::from_le_bytes([bytes[i], bytes[i + 1]]);
    let u32_at = |i| u32::from_le_bytes([bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3]]);
    if bytes.len() < 12
        || &bytes[..4] != b"RIFF"
        || &bytes[8..12] != b"WAVE"
        || u32_at(4) as u64 + 8 != bytes.len() as u64
    {
        return Err(invalid());
    }
    let mut offset = 12;
    let mut format = None;
    let mut data = None;
    while offset + 8 <= bytes.len() {
        let size = u32_at(offset + 4) as usize;
        let start = offset + 8;
        if size > bytes.len() - start {
            return Err(invalid());
        }
        match &bytes[offset..offset + 4] {
            b"fmt " if size >= 16 && format.is_none() && data.is_none() => {
                let channels = u16_at(start + 2) as u32;
                let rate = u32_at(start + 4);
                let width = u16_at(start + 14) as u32;
                let align = u16_at(start + 12) as u32;
                let tag = u16_at(start);
                let pcm = tag == 1
                    || (tag == 0xfffe
                        && size >= 40
                        && (22..=size - 18).contains(&(u16_at(start + 16) as usize))
                        && (1..=width).contains(&(u16_at(start + 18) as u32))
                        && bytes[start + 24..start + 40] == PCM_SUBFORMAT);
                if !pcm
                    || channels == 0
                    || rate == 0
                    || ![8, 16, 24, 32].contains(&width)
                    || align != channels * width / 8
                    || u32_at(start + 8) as u64 != u64::from(rate) * u64::from(align)
                {
                    return Err(invalid());
                }
                format = Some((rate, align));
            }
            b"data" if data.is_none() && format.is_some() => data = Some(size as u64),
            b"fmt " | b"data" => return Err(invalid()),
            _ => {}
        }
        offset = start + size + size % 2;
    }
    let (rate, align) = format.ok_or_else(invalid)?;
    let data = data.ok_or_else(invalid)?;
    if offset != bytes.len() || data == 0 || data % u64::from(align) != 0 {
        return Err(invalid());
    }
    if data > u64::from(rate) * u64::from(align) * 10 {
        return Err(format!("{name}: sound exceeds the 10 second limit."));
    }
    Ok(())
}

fn valid_id(id: &str) -> bool {
    id.len() == 64
        && id
            .bytes()
            .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
}

fn installed(root: &Path, id: &str) -> Option<Pack> {
    let dir = root.join(id);
    let info = dir.join(MANIFEST);
    if !valid_id(id) || !directory(root) || !directory(&dir) || !regular(&info) {
        return None;
    }
    let file = File::open(info).ok()?;
    let pack: Pack =
        serde_json::from_slice(&read_bounded(file, FILE_LIMIT, MANIFEST).ok()?).ok()?;
    (pack.id == id
        && !pack.events.is_empty()
        && pack.events.iter().all(|event| {
            EVENTS.contains(&event.as_str()) && regular(&dir.join(format!("{event}.wav")))
        }))
    .then_some(pack)
}

pub fn sound_file(root: &Path, choice: &str) -> Option<PathBuf> {
    let (id, event) = choice.strip_prefix("pack:")?.split_once('/')?;
    if !valid_id(id) || !EVENTS.contains(&event) || !directory(root) {
        return None;
    }
    let dir = root.join(id);
    let file = dir.join(format!("{event}.wav"));
    if !directory(&dir)
        || !regular(&file)
        || !installed(root, id)?
            .events
            .iter()
            .any(|mapped| mapped == event)
    {
        return None;
    }
    Some(file)
}

fn list(root: &Path) -> Vec<Pack> {
    if !directory(root) {
        return Vec::new();
    }
    let mut packs: Vec<_> = fs::read_dir(root)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|entry| installed(root, entry.file_name().to_str()?))
        .collect();
    packs.sort_by(|a, b| (&a.name, &a.id).cmp(&(&b.name, &b.id)));
    packs
}

fn temporary_path(root: &Path) -> Result<PathBuf, String> {
    let mut nonce = [0; 16];
    getrandom::fill(&mut nonce).map_err(|error| error.to_string())?;
    Ok(root.join(format!(".{:032x}", u128::from_be_bytes(nonce))))
}

fn import(root: &Path, source: &Path) -> Result<Pack, String> {
    let mut input = Input::default();
    let fallback = if directory(source) {
        input.folder(source, "")?;
        Some(
            source
                .file_name()
                .and_then(|name| name.to_str())
                .unwrap_or("Sound pack"),
        )
    } else if regular(source)
        && source
            .extension()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("zip"))
    {
        let name = source.file_name().unwrap_or_default().to_string_lossy();
        let file = File::open(source).map_err(|e| format!("{name}: {e}"))?;
        input.zip(read_bounded(file, ZIP_LIMIT, &name)?)?;
        None
    } else {
        return Err("Select a folder or a ZIP file. Links are not allowed.".into());
    };
    let manifest = input.manifest(fallback)?;
    let events: Vec<_> = EVENTS
        .into_iter()
        .filter(|event| manifest.sounds.contains_key(*event))
        .collect();
    // Length-prefixed UTF-8 fields and audio bytes, in event order, are shared with Swift.
    let mut hash = Sha256::new();
    let mut field = |bytes: &[u8]| {
        hash.update((bytes.len() as u32).to_be_bytes());
        hash.update(bytes);
    };
    field(manifest.name.as_bytes());
    field(manifest.author.as_deref().unwrap_or("").as_bytes());
    for event in &events {
        field(event.as_bytes());
        field(&input.files[&manifest.sounds[*event]]);
    }
    let pack = Pack {
        id: format!("{:x}", hash.finalize()),
        name: manifest.name,
        events: events.into_iter().map(str::to_owned).collect(),
    };
    let _installation = INSTALLATIONS.lock().unwrap();
    fs::create_dir_all(root).map_err(|e| e.to_string())?;
    if !directory(root) {
        return Err("Sound pack storage must be a regular directory.".into());
    }
    if let Some(existing) = installed(root, &pack.id) {
        return Ok(existing);
    }
    let target = root.join(&pack.id);
    let stage = temporary_path(root)?;
    fs::create_dir(&stage).map_err(|e| e.to_string())?;
    let write = || -> Result<(), String> {
        for event in &pack.events {
            fs::write(
                stage.join(format!("{event}.wav")),
                &input.files[&manifest.sounds[event]],
            )
            .map_err(|e| format!("{event}.wav: {e}"))?;
        }
        let info = serde_json::to_vec(&pack).map_err(|e| e.to_string())?;
        fs::write(stage.join(MANIFEST), info).map_err(|e| e.to_string())?;
        fs::rename(&stage, &target).map_err(|e| e.to_string())
    };
    if let Err(error) = write() {
        let _ = fs::remove_dir_all(&stage);
        return installed(root, &pack.id).ok_or(error);
    }
    Ok(pack)
}

fn remove(
    root: &Path,
    id: &str,
    reset_preferences: impl FnOnce() -> Result<(), String>,
) -> Result<(), String> {
    let _installation = INSTALLATIONS.lock().unwrap();
    if !valid_id(id) || !directory(root) || !directory(&root.join(id)) {
        return Err("Sound pack is unavailable.".into());
    }
    let trash = temporary_path(root)?;
    let target = root.join(id);
    fs::rename(&target, &trash).map_err(|e| e.to_string())?;
    if let Err(error) = reset_preferences() {
        fs::rename(&trash, &target).map_err(|e| format!("{error}; could not restore pack: {e}"))?;
        return Err(error);
    }
    // The pack disappears as a unit. A player may still hold an open file.
    let _ = fs::remove_dir_all(trash);
    Ok(())
}

use tauri::{Manager, Runtime, WebviewWindow};
use tauri_plugin_dialog::DialogExt;

pub(super) fn root<R: Runtime>(app: &tauri::AppHandle<R>) -> Result<PathBuf, String> {
    app.path()
        .app_data_dir()
        .map(|base| base.join("SoundPacks"))
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn sound_pack_list<R: Runtime>(app: tauri::AppHandle<R>) -> Result<Vec<Pack>, String> {
    let root = root(&app)?;
    tauri::async_runtime::spawn_blocking(move || list(&root))
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn sound_pack_import<R: Runtime>(
    window: WebviewWindow<R>,
    folder: bool,
) -> Result<Option<Pack>, String> {
    let root = root(window.app_handle())?;
    tauri::async_runtime::spawn_blocking(move || {
        let dialog = window.dialog().file().set_parent(&window);
        let picked = if folder {
            dialog.blocking_pick_folder()
        } else {
            dialog
                .add_filter("Sound pack ZIP", &["zip"])
                .blocking_pick_file()
        };
        picked
            .map(|file| {
                let path = file.into_path().map_err(|e| e.to_string())?;
                import(&root, &path)
            })
            .transpose()
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn sound_pack_remove<R: Runtime>(
    app: tauri::AppHandle<R>,
    id: String,
) -> Result<(), String> {
    let root = root(&app)?;
    tauri::async_runtime::spawn_blocking(move || {
        remove(&root, &id, || {
            crate::prefs::reset_removed_sound_pack(&app, &id)
        })
    })
    .await
    .map_err(|e| e.to_string())?
}

#[cfg(test)]
mod tests {
    use super::*;

    const EXAMPLE: &[u8] = include_bytes!("../../../../docs/examples/session-sounds-retro.zip");
    const EXAMPLE_ID: &str = "d5f780d03a9095400207a0c10fc13f22e23f48141fd057b51662ba79ca149db0";

    struct Sandbox(PathBuf);

    impl Sandbox {
        fn new() -> Self {
            let path = temporary_path(&std::env::temp_dir()).unwrap();
            fs::create_dir(&path).unwrap();
            Self(path)
        }

        fn file(&self, name: &str, bytes: &[u8]) -> PathBuf {
            let path = self.0.join(name);
            fs::write(&path, bytes).unwrap();
            path
        }
    }

    impl Drop for Sandbox {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn pcm(rate: u32, frames: u32) -> Vec<u8> {
        let data = frames * 2;
        let mut bytes = b"RIFF".to_vec();
        bytes.extend((36 + data).to_le_bytes());
        bytes.extend(b"WAVEfmt ");
        bytes.extend(16u32.to_le_bytes());
        bytes.extend(1u16.to_le_bytes()); // PCM
        bytes.extend(1u16.to_le_bytes()); // mono
        bytes.extend(rate.to_le_bytes());
        bytes.extend((rate * 2).to_le_bytes());
        bytes.extend(2u16.to_le_bytes());
        bytes.extend(16u16.to_le_bytes());
        bytes.extend(b"data");
        bytes.extend(data.to_le_bytes());
        bytes.resize(44 + data as usize, 0);
        bytes
    }

    #[test]
    fn imports_the_shared_zip_and_resolves_only_mapped_ids() {
        let temp = Sandbox::new();
        let root = temp.0.join("installed");
        let archive = temp.file("retro.zip", EXAMPLE);
        let pack = import(&root, &archive).unwrap();
        assert_eq!(pack.id, EXAMPLE_ID);
        assert_eq!(pack.events, EVENTS);
        assert_eq!(import(&root, &archive).unwrap().id, pack.id);
        fs::remove_file(archive).unwrap();
        assert_eq!(list(&root).len(), 1);
        let choice = format!("pack:{}/permission", pack.id);
        assert_eq!(
            sound_file(&root, &choice),
            Some(root.join(&pack.id).join("permission.wav"))
        );
        for forged in [
            "pack:../permission",
            "pack:/permission",
            &format!("pack:{}/../permission", pack.id),
            &format!("pack:{}/unknown", pack.id),
        ] {
            assert!(sound_file(&root, forged).is_none());
        }
        assert!(remove(&root, &pack.id, || Err("settings blocked".into())).is_err());
        assert!(sound_file(&root, &choice).is_some());
        remove(&root, &pack.id, || Ok(())).unwrap();
        assert!(sound_file(&root, &choice).is_none());
        assert!(list(&root).is_empty());
    }

    #[test]
    fn folder_fallback_and_manifest_errors() {
        let temp = Sandbox::new();
        let root = temp.0.join("installed");
        let source = temp.0.join("My sounds");
        fs::create_dir(&source).unwrap();
        fs::write(source.join("question.wav"), pcm(8_000, 500)).unwrap();
        let pack = import(&root, &source).unwrap();
        assert_eq!(pack.name, "My sounds");
        assert_eq!(pack.events, ["question"]);
        assert!(sound_file(&root, &format!("pack:{}/permission", pack.id)).is_none());
        for manifest in [
            "{",
            r#"{"name":"broken","sounds":{"finished":"missing.wav"}}"#,
            r#"{"name":"broken","sounds":{"bogus":"question.wav"}}"#,
            r#"{"name":"broken","sounds":{"question":"../question.wav"}}"#,
        ] {
            fs::write(source.join(MANIFEST), manifest).unwrap();
            assert!(import(&root, &source).unwrap_err().contains(MANIFEST));
            assert_eq!(list(&root).len(), 1);
        }
    }

    #[test]
    fn rejects_non_pcm_and_enforces_every_pack_limit() {
        let short = pcm(8_000, 1);
        let mut non_pcm = short.clone();
        non_pcm[20] = 3;
        assert!(
            validate_wave("float.wav", &non_pcm)
                .unwrap_err()
                .contains("PCM")
        );
        let mut extended = short.clone();
        extended[4..8].copy_from_slice(&((short.len() + 16) as u32).to_le_bytes());
        extended[16..20].copy_from_slice(&40u32.to_le_bytes());
        extended[20..22].copy_from_slice(&0xfffeu16.to_le_bytes());
        let extension = [22, 0, 16, 0, 4, 0, 0, 0].into_iter().chain(PCM_SUBFORMAT);
        extended.splice(36..36, extension);
        assert!(validate_wave("extended.wav", &extended).is_ok());
        assert!(validate_wave("boundary.wav", &pcm(8_000, 80_000)).is_ok());
        assert!(
            validate_wave("long.wav", &pcm(8_000, 80_001))
                .unwrap_err()
                .contains("10 second")
        );
        let mut input = Input::default();
        assert!(
            input
                .add("notes.txt", b"no".as_slice(), 2)
                .unwrap_err()
                .contains("notes.txt")
        );
        assert!(
            input
                .add("large.wav", std::io::empty(), FILE_LIMIT as u64 + 1)
                .unwrap_err()
                .contains("2 MB")
        );
        let big = pcm(96_000, 900_000);
        for i in 0..5 {
            input
                .add(&format!("{i}.wav"), big.as_slice(), big.len() as u64)
                .unwrap();
        }
        assert!(
            input
                .add("sixth.wav", big.as_slice(), big.len() as u64)
                .unwrap_err()
                .contains("10 MB")
        );
        let mut input = Input::default();
        for i in 0..COUNT_LIMIT {
            input
                .add(&format!("{i}.wav"), short.as_slice(), short.len() as u64)
                .unwrap();
        }
        assert!(
            input
                .add("extra.wav", short.as_slice(), short.len() as u64)
                .unwrap_err()
                .contains("20 files")
        );
    }

    #[test]
    fn rejects_zip_traversal_absolute_paths_and_symlinks_before_installing() {
        let temp = Sandbox::new();
        let root = temp.0.join("installed");
        for bad in [b"../.wav", b"/ab.wav", b"C:/a.xx"] {
            let mut bytes = EXAMPLE.to_vec();
            let names: Vec<_> = EXAMPLE
                .windows(7)
                .enumerate()
                .filter_map(|(i, name)| (name == b"ask.wav").then_some(i))
                .collect();
            assert_eq!(names.len(), 2);
            for i in names {
                bytes[i..i + 7].copy_from_slice(bad);
            }
            let archive = temp.file("bad.zip", &bytes);
            assert!(
                import(&root, &archive)
                    .unwrap_err()
                    .contains("unsafe ZIP path")
            );
        }
        let mut bytes = EXAMPLE.to_vec();
        let name = bytes
            .windows(7)
            .rposition(|name| name == b"ask.wav")
            .unwrap();
        let header = name - 46;
        bytes[header + 5] = 3; // Unix file attributes
        bytes[header + 38..header + 42].copy_from_slice(&(0o120777u32 << 16).to_le_bytes());
        let archive = temp.file("symlink.zip", &bytes);
        assert!(import(&root, &archive).unwrap_err().contains("links"));
        assert!(!root.exists());
    }
}
