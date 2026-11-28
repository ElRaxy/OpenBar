// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV and the Openbar contributors

//! The RSS section (NotchRSSService.swift, #339): the feeds the person follows,
//! the posts they last gave and what has been read, in
//! `<config>/rss/state.json`. The island tells it when the section is on and
//! how often to look; feeds are checked only then, each with the validators
//! its server gave last time, so an unchanged feed answers 304. A feed that
//! fails keeps its posts and says why in Settings. Every change goes to the
//! island and Settings as `rss://snapshot`.

pub mod http;
pub mod model;
#[cfg(test)]
mod tests;

use std::collections::BTreeSet;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, Manager, Runtime};

use model::{Document, Feed, Item, Problem};

pub const EVENT: &str = "rss://snapshot";
/// Feeds checked at once.
const PARALLEL: usize = 6;

#[derive(Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Stored {
    #[serde(default)]
    feeds: Vec<Feed>,
    #[serde(default)]
    items: Vec<Item>,
    #[serde(default)]
    read: BTreeSet<String>,
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    feeds: Vec<Feed>,
    items: Vec<Item>,
    read: Vec<String>,
    refreshing: bool,
    adding: bool,
}

#[derive(Debug, Serialize, PartialEq)]
#[serde(rename_all = "camelCase", tag = "kind")]
pub enum AddProblem {
    Address,
    Duplicate,
    Opml,
    Fetch { problem: Problem },
}

#[derive(Default)]
struct State {
    stored: Stored,
    refreshing: bool,
    adding: bool,
    /// The section is on and the island wants feeds read this often (minutes).
    active: Option<u32>,
}

#[derive(Default)]
pub struct Shared {
    state: Arc<Mutex<State>>,
    path: Mutex<Option<PathBuf>>,
}

fn now() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64() * 1000.0)
        .unwrap_or(0.0)
}

fn identifier() -> String {
    let mut bytes = [0u8; 16];
    let _ = getrandom::fill(&mut bytes);
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

impl Shared {
    fn snapshot(&self) -> Snapshot {
        let state = self.state.lock().unwrap();
        Snapshot {
            feeds: state.stored.feeds.clone(),
            items: state.stored.items.clone(),
            read: state.stored.read.iter().cloned().collect(),
            refreshing: state.refreshing,
            adding: state.adding,
        }
    }

    fn save(&self) {
        let Some(path) = self.path.lock().unwrap().clone() else {
            return;
        };
        let data = {
            let state = self.state.lock().unwrap();
            serde_json::to_vec(&state.stored)
        };
        let Ok(data) = data else { return };
        if let Some(parent) = path.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        // Written beside and moved over, so a crash never leaves half a file.
        let temporary = path.with_extension("json.tmp");
        if std::fs::write(&temporary, data).is_ok() {
            let _ = std::fs::rename(&temporary, &path);
        }
    }
}

fn changed<R: Runtime>(app: &AppHandle<R>) {
    let shared = app.state::<Shared>();
    shared.save();
    let _ = app.emit(EVENT, shared.snapshot());
}

/// Reads the store and starts the clock that checks feeds while the section is on.
pub fn start<R: Runtime>(app: &AppHandle<R>) {
    let shared = app.state::<Shared>();
    let path = app
        .path()
        .app_config_dir()
        .ok()
        .map(|d| d.join("rss").join("state.json"));
    if let Some(stored) = path
        .as_ref()
        .and_then(|p| std::fs::read(p).ok())
        .and_then(|data| serde_json::from_slice::<Stored>(&data).ok())
    {
        shared.state.lock().unwrap().stored = stored;
    }
    *shared.path.lock().unwrap() = path;
    let app = app.clone();
    let _ = std::thread::Builder::new()
        .name("rss".into())
        .spawn(move || {
            loop {
                std::thread::sleep(Duration::from_secs(30));
                if due(&app.state::<Shared>().state.lock().unwrap(), now()) {
                    refresh(&app);
                }
            }
        });
}

/// On, and some feed's last check is a round or more ago.
fn due(state: &State, now: f64) -> bool {
    let Some(minutes) = state.active else {
        return false;
    };
    let round = f64::from(minutes) * 60_000.0;
    !state.refreshing
        && state
            .stored
            .feeds
            .iter()
            .any(|f| f.checked.is_none_or(|at| now - at >= round - 30_000.0))
}

/// What one check of a feed found.
enum Checked {
    NotModified,
    Feed(model::ParsedFeed, Option<String>, Option<String>),
    Failed(Problem),
}

fn check(url: &str, etag: Option<&str>, last_modified: Option<&str>) -> Checked {
    let Some(answer) = http::get(url, etag, last_modified) else {
        return Checked::Failed(Problem::Unreachable);
    };
    if answer.status == 304 {
        return Checked::NotModified;
    }
    if !(200..300).contains(&answer.status) {
        return Checked::Failed(Problem::Status {
            code: answer.status,
        });
    }
    match model::document(&answer.body, &answer.url) {
        Document::Feed(feed) => Checked::Feed(feed, answer.etag, answer.last_modified),
        _ => Checked::Failed(Problem::NotFeed),
    }
}

/// Checks every feed, a few at a time; a check already running is left to finish.
fn refresh<R: Runtime>(app: &AppHandle<R>) {
    let shared = app.state::<Shared>();
    let feeds: Vec<(String, String, Option<String>, Option<String>)> = {
        let mut state = shared.state.lock().unwrap();
        if state.refreshing || state.stored.feeds.is_empty() {
            return;
        }
        state.refreshing = true;
        let state = &*state;
        state
            .stored
            .feeds
            .iter()
            .map(|f| {
                // Validators are only worth sending while their posts are still kept.
                let cached = state.stored.items.iter().any(|i| i.feed == f.id);
                (
                    f.id.clone(),
                    f.url.clone(),
                    f.etag.clone().filter(|_| cached),
                    f.last_modified.clone().filter(|_| cached),
                )
            })
            .collect()
    };
    let _ = app.emit(EVENT, shared.snapshot());
    for group in feeds.chunks(PARALLEL) {
        let results: Vec<(String, Checked)> = std::thread::scope(|scope| {
            let handles: Vec<_> = group
                .iter()
                .map(|(id, url, etag, modified)| {
                    scope.spawn(move || {
                        (id.clone(), check(url, etag.as_deref(), modified.as_deref()))
                    })
                })
                .collect();
            handles.into_iter().filter_map(|h| h.join().ok()).collect()
        });
        let mut state = shared.state.lock().unwrap();
        for (id, checked) in results {
            apply(&mut state.stored, &id, checked, now());
        }
    }
    {
        let mut state = shared.state.lock().unwrap();
        let read = model::prune(&state.stored.read, &state.stored.items);
        state.stored.read = read;
        state.refreshing = false;
    }
    changed(app);
}

fn apply(stored: &mut Stored, id: &str, checked: Checked, now: f64) {
    let Some(feed) = stored.feeds.iter_mut().find(|f| f.id == id) else {
        return;
    };
    feed.checked = Some(now);
    match checked {
        Checked::NotModified => feed.problem = None,
        Checked::Failed(problem) => feed.problem = Some(problem),
        Checked::Feed(parsed, etag, last_modified) => {
            if !parsed.title.is_empty() {
                feed.title = parsed.title.clone();
            }
            feed.site = parsed.site.clone().or(feed.site.take());
            feed.icon = parsed.icon.clone().or(feed.icon.take());
            feed.etag = etag;
            feed.last_modified = last_modified;
            feed.problem = None;
            let previous: Vec<Item> = stored
                .items
                .iter()
                .filter(|i| i.feed == id)
                .cloned()
                .collect();
            stored.items.retain(|i| i.feed != id);
            stored
                .items
                .extend(model::merge(&parsed.items, id, &previous, now));
        }
    }
}

// MARK: Commands

#[tauri::command]
pub fn rss_snapshot(shared: tauri::State<'_, Shared>) -> Snapshot {
    shared.snapshot()
}

/// The island says whether the section is on and how often to look (15, 30 or 60 minutes).
#[tauri::command]
pub fn rss_set_active<R: Runtime>(app: AppHandle<R>, active: bool, minutes: u32) {
    let minutes = match minutes {
        15 | 30 | 60 => minutes,
        _ => 30,
    };
    let start = {
        let shared = app.state::<Shared>();
        let mut state = shared.state.lock().unwrap();
        state.active = active.then_some(minutes);
        due(&state, now())
    };
    if start {
        std::thread::spawn(move || refresh(&app));
    }
}

#[tauri::command]
pub async fn rss_refresh<R: Runtime>(app: AppHandle<R>) {
    let _ = tauri::async_runtime::spawn_blocking(move || refresh(&app)).await;
}

fn followed(shared: &Shared, url: &str) -> bool {
    shared
        .state
        .lock()
        .unwrap()
        .stored
        .feeds
        .iter()
        .any(|f| model::same_feed(&f.url, url))
}

/// Adds the feed at `url`, or the first of a site's feeds that reads.
#[tauri::command]
pub async fn rss_add<R: Runtime>(app: AppHandle<R>, url: String) -> Result<(), AddProblem> {
    let Some(address) = model::address(&url) else {
        return Err(AddProblem::Address);
    };
    if followed(&app.state::<Shared>(), address.as_str()) {
        return Err(AddProblem::Duplicate);
    }
    app.state::<Shared>().state.lock().unwrap().adding = true;
    let _ = app.emit(EVENT, app.state::<Shared>().snapshot());
    let worker = app.clone();
    let found = tauri::async_runtime::spawn_blocking(move || find(&worker, address.as_str()))
        .await
        .unwrap_or(Err(AddProblem::Fetch {
            problem: Problem::Unreachable,
        }));
    let shared = app.state::<Shared>();
    let result = found.and_then(|(url, parsed, etag, last_modified)| {
        let mut state = shared.state.lock().unwrap();
        if state
            .stored
            .feeds
            .iter()
            .any(|f| model::same_feed(&f.url, &url))
        {
            return Err(AddProblem::Duplicate);
        }
        let id = identifier();
        let at = now();
        state
            .stored
            .items
            .extend(model::merge(&parsed.items, &id, &[], at));
        state.stored.feeds.push(Feed {
            id,
            url,
            title: parsed.title,
            site: parsed.site,
            icon: parsed.icon,
            etag,
            last_modified,
            checked: Some(at),
            ..Feed::default()
        });
        Ok(())
    });
    shared.state.lock().unwrap().adding = false;
    changed(&app);
    result
}

type Found = (String, model::ParsedFeed, Option<String>, Option<String>);

fn find<R: Runtime>(app: &AppHandle<R>, url: &str) -> Result<Found, AddProblem> {
    let fetch = |problem| AddProblem::Fetch { problem };
    let answer = http::get(url, None, None).ok_or(fetch(Problem::Unreachable))?;
    if !(200..300).contains(&answer.status) {
        return Err(fetch(Problem::Status {
            code: answer.status,
        }));
    }
    match model::document(&answer.body, &answer.url) {
        Document::Feed(feed) => Ok((answer.url, feed, answer.etag, answer.last_modified)),
        Document::Page(named) => {
            for link in named.iter().take(3) {
                if followed(&app.state::<Shared>(), link) {
                    return Err(AddProblem::Duplicate);
                }
                let Some(answer) = http::get(link, None, None) else {
                    continue;
                };
                if !(200..300).contains(&answer.status) {
                    continue;
                }
                if let Document::Feed(feed) = model::document(&answer.body, &answer.url) {
                    return Ok((answer.url, feed, answer.etag, answer.last_modified));
                }
            }
            Err(fetch(Problem::NotFeed))
        }
        Document::Junk => Err(fetch(Problem::NotFeed)),
    }
}

#[tauri::command]
pub fn rss_remove<R: Runtime>(app: AppHandle<R>, id: String) {
    {
        let shared = app.state::<Shared>();
        let mut state = shared.state.lock().unwrap();
        state.stored.feeds.retain(|f| f.id != id);
        state.stored.items.retain(|i| i.feed != id);
        let read = model::prune(&state.stored.read, &state.stored.items);
        state.stored.read = read;
    }
    changed(&app);
}

#[tauri::command]
pub fn rss_rename<R: Runtime>(app: AppHandle<R>, id: String, name: String) {
    {
        let shared = app.state::<Shared>();
        let mut state = shared.state.lock().unwrap();
        let Some(feed) = state.stored.feeds.iter_mut().find(|f| f.id == id) else {
            return;
        };
        feed.name = name.trim().chars().take(80).collect();
    }
    changed(&app);
}

#[tauri::command]
pub fn rss_move<R: Runtime>(app: AppHandle<R>, id: String, by: i32) {
    {
        let shared = app.state::<Shared>();
        let mut state = shared.state.lock().unwrap();
        let feeds = &mut state.stored.feeds;
        let Some(from) = feeds.iter().position(|f| f.id == id) else {
            return;
        };
        let to = from as i64 + i64::from(by);
        if to < 0 || to >= feeds.len() as i64 {
            return;
        }
        feeds.swap(from, to as usize);
    }
    changed(&app);
}

#[tauri::command]
pub fn rss_set_read<R: Runtime>(app: AppHandle<R>, ids: Vec<String>, read: bool) {
    {
        let shared = app.state::<Shared>();
        let mut state = shared.state.lock().unwrap();
        for id in ids {
            if read {
                state.stored.read.insert(id);
            } else {
                state.stored.read.remove(&id);
            }
        }
    }
    changed(&app);
}

/// Dialogs start in Documents (the home folder without one), not wherever the app was started.
fn dialog_folder<R: Runtime>(app: &AppHandle<R>) -> Option<PathBuf> {
    app.path()
        .document_dir()
        .ok()
        .filter(|d| d.is_dir())
        .or_else(|| app.path().home_dir().ok())
}

fn dialog_parent<R: Runtime>(app: &AppHandle<R>) -> Option<tauri::WebviewWindow<R>> {
    app.get_webview_window(crate::settings::LABEL)
        .filter(|w| w.is_visible().unwrap_or(false))
        .or_else(|| app.get_webview_window(crate::island::LABEL))
}

/// Ok(None) when the person cancels; Ok(Some(n)) feeds added; Err when the file names none.
#[tauri::command]
pub async fn rss_import_opml<R: Runtime>(
    app: AppHandle<R>,
    title: String,
) -> Result<Option<usize>, AddProblem> {
    let worker = app.clone();
    let picked = tauri::async_runtime::spawn_blocking(move || {
        use tauri_plugin_dialog::DialogExt;
        let mut dialog = worker
            .dialog()
            .file()
            .set_title(title)
            .add_filter("OPML", &["opml", "xml"]);
        if let Some(folder) = dialog_folder(&worker) {
            dialog = dialog.set_directory(folder);
        }
        if let Some(window) = dialog_parent(&worker) {
            dialog = dialog.set_parent(&window);
        }
        dialog.blocking_pick_file().and_then(|p| p.into_path().ok())
    })
    .await
    .ok()
    .flatten();
    let Some(path) = picked else { return Ok(None) };
    let data = std::fs::read(&path).map_err(|_| AddProblem::Opml)?;
    let outlines = model::outlines(&data);
    if outlines.is_empty() {
        return Err(AddProblem::Opml);
    }
    let added = {
        let shared = app.state::<Shared>();
        let mut state = shared.state.lock().unwrap();
        let mut added = 0;
        for outline in outlines {
            if state
                .stored
                .feeds
                .iter()
                .any(|f| model::same_feed(&f.url, &outline.url))
            {
                continue;
            }
            state.stored.feeds.push(Feed {
                id: identifier(),
                url: outline.url,
                title: outline.title,
                site: outline.site,
                ..Feed::default()
            });
            added += 1;
        }
        added
    };
    changed(&app);
    if added > 0 {
        std::thread::spawn(move || refresh(&app));
    }
    Ok(Some(added))
}

/// True when the list was saved.
#[tauri::command]
pub async fn rss_export_opml<R: Runtime>(app: AppHandle<R>, title: String) -> bool {
    let text = {
        let shared = app.state::<Shared>();
        let state = shared.state.lock().unwrap();
        model::opml(&state.stored.feeds)
    };
    tauri::async_runtime::spawn_blocking(move || {
        use tauri_plugin_dialog::DialogExt;
        let mut dialog = app
            .dialog()
            .file()
            .set_title(title)
            .set_file_name("Openbar RSS.opml")
            .add_filter("OPML", &["opml"]);
        if let Some(folder) = dialog_folder(&app) {
            dialog = dialog.set_directory(folder);
        }
        if let Some(window) = dialog_parent(&app) {
            dialog = dialog.set_parent(&window);
        }
        let Some(path) = dialog.blocking_save_file().and_then(|p| p.into_path().ok()) else {
            return false;
        };
        let path = if path.extension().is_none() {
            path.with_extension("opml")
        } else {
            path
        };
        std::fs::write(path, text).is_ok()
    })
    .await
    .unwrap_or(false)
}
