// SPDX-License-Identifier: GPL-3.0-or-later

//! Import PNGs produced by Windows Snipping Tool into the private history.

use super::{Frame, LIMIT, MAX_IMPORT_BYTES, date, linked, regular, store_named, trim};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    fs,
    io::{ErrorKind, Read},
    path::{Path, PathBuf},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

const INDEX_FILE: &str = ".snipping-tool-index.json";
const WRITE_GRACE: Duration = Duration::from_secs(1);

/// Retain the identities independently of the thumbnails, including after
/// removal or Clear All. The cutoff bounds it when the Snips folder grows.
#[derive(Default, Deserialize, PartialEq, Serialize)]
struct Index {
    cutoff: u64,
    seen: Vec<String>,
}

fn candidates(source: &Path, now: SystemTime) -> Result<Vec<(String, PathBuf)>, String> {
    let mut files = Vec::new();
    for entry in fs::read_dir(source).map_err(|e| e.to_string())?.flatten() {
        let path = entry.path();
        if !path
            .extension()
            .is_some_and(|ext| ext.eq_ignore_ascii_case("png"))
        {
            continue;
        }
        let Ok(metadata) = fs::symlink_metadata(&path) else {
            continue;
        };
        if !metadata.is_file() || linked(&metadata) || metadata.len() > MAX_IMPORT_BYTES {
            continue;
        }
        let Ok(modified) = metadata.modified() else {
            continue;
        };
        if !now
            .duration_since(modified)
            .is_ok_and(|age| age >= WRITE_GRACE)
        {
            continue;
        }
        let Ok(stamp) = modified.duration_since(UNIX_EPOCH) else {
            continue;
        };
        let mut hash = Sha256::new();
        hash.update(entry.file_name().as_encoded_bytes());
        hash.update(stamp.as_nanos().to_le_bytes());
        hash.update(metadata.len().to_le_bytes());
        let digest = hash.finalize();
        let key: String = digest[..16].iter().map(|b| format!("{b:02x}")).collect();
        files.push((format!("{}-{key}", stamp.as_millis()), path));
    }
    files.sort_unstable_by(|a, b| date(&b.0).cmp(&date(&a.0)).then_with(|| a.0.cmp(&b.0)));
    files.truncate(LIMIT);
    Ok(files)
}

pub(super) fn sync(root: &Path, source: &Path, now: SystemTime) -> Result<bool, String> {
    match fs::symlink_metadata(source) {
        Err(e) if e.kind() == ErrorKind::NotFound => return Ok(false),
        Err(e) => return Err(e.to_string()),
        Ok(metadata) if linked(&metadata) || !metadata.is_dir() => return Ok(false),
        Ok(_) => {}
    }
    let index_path = root.join(INDEX_FILE);
    let previous: Index = match fs::read(&index_path) {
        Ok(bytes) => serde_json::from_slice(&bytes).map_err(|e| e.to_string())?,
        Err(e) if e.kind() == ErrorKind::NotFound => Index::default(),
        Err(e) => return Err(e.to_string()),
    };
    let files = candidates(source, now)?;
    let cutoff = if files.len() == LIMIT {
        previous.cutoff.max(date(&files[LIMIT - 1].0))
    } else {
        previous.cutoff
    };
    let mut seen: Vec<String> = previous
        .seen
        .iter()
        .filter(|id| date(id) >= cutoff)
        .cloned()
        .collect();
    let mut changed = false;
    for (id, file) in files {
        if date(&id) < cutoff || seen.contains(&id) {
            continue;
        }
        if !regular(&super::path(root, &id)?) {
            let mut png = Vec::new();
            if fs::File::open(&file)
                .and_then(|input| input.take(MAX_IMPORT_BYTES + 1).read_to_end(&mut png))
                .is_err()
                || png.len() as u64 > MAX_IMPORT_BYTES
            {
                continue;
            }
            if let Ok(image) = image::load_from_memory_with_format(&png, image::ImageFormat::Png) {
                let image = image.into_rgba8();
                let frame = Frame {
                    width: image.width(),
                    height: image.height(),
                    rgba: image.into_raw(),
                };
                if let Err(error) = store_named(root, &frame, &png, &id) {
                    eprintln!("could not store a Snipping Tool capture: {error}");
                    continue;
                }
                changed = true;
            }
        }
        // A corrupt PNG is remembered until its file metadata changes.
        seen.push(id);
    }
    let index = Index { cutoff, seen };
    if index != previous {
        let temporary = index_path.with_extension("tmp");
        fs::write(
            &temporary,
            serde_json::to_vec(&index).map_err(|e| e.to_string())?,
        )
        .and_then(|_| fs::rename(&temporary, &index_path))
        .map_err(|e| e.to_string())?;
    }
    if changed {
        trim(root)?;
    }
    Ok(changed)
}
