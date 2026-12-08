// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Events created in Openbar, independent of Windows' optional appointment store.
//! A failed read never becomes an empty file on the next save.
use crate::calendar::{Event, Shared, Snapshot};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{collections::HashMap, fs, path::PathBuf, sync::Mutex};
use tauri::Manager;

pub const ID: &str = "openbar-local";
const MAX_EVENTS: usize = 10_000;
const EARLIER_IMPORTS: &str = "earlier-imports";

#[derive(Deserialize)]
pub struct ImportedEvent {
    key: String,
    #[serde(flatten)]
    draft: Draft,
}

#[derive(Deserialize)]
pub struct ImportSource {
    key: String,
    title: String,
}

#[derive(Clone, Deserialize, Serialize)]
struct ImportTag {
    id: String,
    title: String,
}

#[derive(Serialize)]
pub struct ImportedCalendar {
    id: String,
    title: Option<String>,
    count: usize,
}

#[derive(Deserialize, Serialize)]
struct StoredEvent {
    #[serde(flatten)]
    event: Event,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    import: Option<ImportTag>,
}

impl StoredEvent {
    fn import_id(&self) -> Option<&str> {
        self.import.as_ref().map(|tag| tag.id.as_str()).or_else(|| {
            self.event
                .id
                .starts_with("imported-")
                .then_some(EARLIER_IMPORTS)
        })
    }
}

fn digest(key: &str) -> String {
    Sha256::digest(key.as_bytes())
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Draft {
    pub id: Option<String>,
    pub title: String,
    pub start: i64,
    pub end: i64,
    pub all_day: bool,
    pub location: String,
    pub description: String,
    pub color: String,
}

impl Draft {
    fn validate(&self) -> Result<(), String> {
        if self.title.trim().is_empty() || self.title.chars().count() > 200 {
            return Err("Enter an event title (up to 200 characters).".into());
        }
        if self.start < 0 || self.end <= self.start || self.end > 7_258_118_400_000 {
            return Err("Choose an end after the start, between 1970 and 2200.".into());
        }
        if self.location.chars().count() > 500 || self.description.chars().count() > 10_000 {
            return Err("The location or description is too long.".into());
        }
        if !matches!(
            self.color.as_str(),
            "#ff5c63" | "#ffb45b" | "#78cf98" | "#59a6ff" | "#b896ef"
        ) {
            return Err("Choose an event colour.".into());
        }
        Ok(())
    }

    fn event(self, id: String) -> Event {
        Event {
            id: id.clone(),
            local_id: id.clone(),
            countdown_key: id,
            title: self.title.trim().into(),
            calendar: "Openbar".into(),
            calendar_id: ID.into(),
            start: self.start,
            end: self.end,
            all_day: self.all_day,
            location: self.location.trim().into(),
            description: self.description.trim().into(),
            color: self.color,
            instance_start: None,
        }
    }
}

pub struct Store {
    path: Option<PathBuf>,
    gate: Mutex<()>,
}

impl Store {
    pub fn new(app: &tauri::AppHandle) -> Self {
        Self {
            path: app
                .path()
                .app_config_dir()
                .ok()
                .map(|p| p.join("calendar").join("events.json")),
            gate: Mutex::new(()),
        }
    }

    fn read(&self) -> Result<Vec<StoredEvent>, String> {
        let path = self
            .path
            .as_ref()
            .ok_or("The calendar data folder is unavailable.")?;
        match fs::read(path) {
            Ok(bytes) => serde_json::from_slice(&bytes)
                .map_err(|e| format!("Cannot read saved calendar: {e}")),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Vec::new()),
            Err(e) => Err(format!("Cannot read saved calendar: {e}")),
        }
    }

    pub fn load(&self) -> Result<Vec<Event>, String> {
        let _guard = self.gate.lock().unwrap();
        Ok(self
            .read()?
            .into_iter()
            .map(|stored| stored.event)
            .collect())
    }

    fn write(&self, events: &[StoredEvent]) -> Result<(), String> {
        let path = self
            .path
            .as_ref()
            .ok_or("The calendar data folder is unavailable.")?;
        let result = (|| -> std::io::Result<()> {
            fs::create_dir_all(path.parent().unwrap())?;
            let tmp = path.with_extension("json.tmp");
            let mut file = fs::File::create(&tmp)?;
            use std::io::Write;
            file.write_all(&serde_json::to_vec(events)?)?;
            file.sync_all()?;
            fs::rename(tmp, path)
        })();
        result.map_err(|e| format!("Cannot save calendar: {e}"))
    }

    fn save(&self, draft: Draft) -> Result<Event, String> {
        draft.validate()?;
        let _guard = self.gate.lock().unwrap();
        let mut events = self.read()?;
        let index = match draft.id.as_ref() {
            Some(id) => Some(
                events
                    .iter()
                    .position(|e| &e.event.id == id)
                    .ok_or("This event no longer exists.")?,
            ),
            None => None,
        };
        let id = match draft.id.clone() {
            Some(id) => id,
            None => {
                if events.len() >= MAX_EVENTS {
                    return Err("The local calendar is full.".into());
                }
                let mut bytes = [0u8; 16];
                getrandom::fill(&mut bytes).map_err(|e| e.to_string())?;
                format!(
                    "local-{}",
                    bytes.iter().map(|b| format!("{b:02x}")).collect::<String>()
                )
            }
        };
        let event = draft.event(id);
        if let Some(index) = index {
            events[index].event = event.clone();
        } else {
            events.push(StoredEvent {
                event: event.clone(),
                import: None,
            });
        }
        self.write(&events)?;
        Ok(event)
    }

    fn delete(&self, id: &str) -> Result<(), String> {
        let _guard = self.gate.lock().unwrap();
        let mut events = self.read()?;
        let index = events
            .iter()
            .position(|e| e.event.id == id)
            .ok_or("This event no longer exists.")?;
        events.remove(index);
        self.write(&events)
    }

    fn list_imports(&self) -> Result<Vec<ImportedCalendar>, String> {
        let _guard = self.gate.lock().unwrap();
        let mut imports = std::collections::BTreeMap::new();
        for event in self.read()? {
            let Some(id) = event.import_id() else {
                continue;
            };
            let group = imports
                .entry(id.to_owned())
                .or_insert_with(|| ImportedCalendar {
                    id: id.to_owned(),
                    title: event.import.as_ref().map(|tag| tag.title.clone()),
                    count: 0,
                });
            group.count += 1;
        }
        Ok(imports.into_values().collect())
    }

    fn delete_import(&self, id: &str) -> Result<(), String> {
        let _guard = self.gate.lock().unwrap();
        let mut events = self.read()?;
        let before = events.len();
        events.retain(|event| event.import_id() != Some(id));
        if events.len() == before {
            return Err("This calendar import no longer exists.".into());
        }
        self.write(&events)
    }

    fn import(
        &self,
        drafts: Vec<ImportedEvent>,
        source: Option<ImportSource>,
    ) -> Result<(), String> {
        if drafts.is_empty() || drafts.len() > MAX_EVENTS {
            return Err("The import contains too many events.".into());
        }
        let tag = match source {
            Some(source) => {
                let title = source.title.trim();
                if source.key.is_empty()
                    || source.key.len() > 4096
                    || title.is_empty()
                    || title.chars().count() > 200
                {
                    return Err("The imported calendar has an invalid name or identifier.".into());
                }
                Some(ImportTag {
                    id: digest(&source.key),
                    title: title.into(),
                })
            }
            None => None,
        };
        let _guard = self.gate.lock().unwrap();
        let mut events = self.read()?;
        let mut positions: HashMap<_, _> = events
            .iter()
            .enumerate()
            .map(|(index, event)| (event.event.id.clone(), index))
            .collect();
        for ImportedEvent { key, draft } in drafts {
            if key.is_empty() || key.len() > 4096 {
                return Err("An imported event has an invalid identifier.".into());
            }
            draft.validate()?;
            let legacy_id = format!("imported-{}", digest(&key));
            let scoped_id = tag.as_ref().map_or_else(
                || legacy_id.clone(),
                |tag| format!("imported-{}", digest(&format!("{}:{key}", tag.id))),
            );
            // Reimporting an older occurrence adopts it into the named calendar without duplicating it.
            let legacy = positions.get(&legacy_id).filter(|&&index| {
                events[index]
                    .import
                    .as_ref()
                    .is_none_or(|old| tag.as_ref().is_some_and(|new| old.id == new.id))
            });
            let existing = positions.get(&scoped_id).or(legacy).copied();
            if let Some(index) = existing {
                let existing = &mut events[index];
                existing.event = draft.event(existing.event.id.clone());
                if tag.is_some() {
                    existing.import = tag.clone();
                }
            } else {
                if events.len() >= MAX_EVENTS {
                    return Err("The local calendar is full.".into());
                }
                positions.insert(scoped_id.clone(), events.len());
                events.push(StoredEvent {
                    event: draft.event(scoped_id),
                    import: tag.clone(),
                });
            }
        }
        self.write(&events)
    }
}

fn google_calendar_url(text: &str) -> Option<url::Url> {
    if text.len() > 4096 {
        return None;
    }
    let url = url::Url::parse(text.trim()).ok()?;
    (url.scheme() == "https"
        && url.host_str() == Some("calendar.google.com")
        && url.port().is_none()
        && url.username().is_empty()
        && url.password().is_none()
        && url.path().starts_with("/calendar/ical/")
        && url.path().ends_with(".ics"))
    .then_some(url)
}

#[tauri::command]
pub async fn calendar_download_google(address: String) -> Result<String, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let url = google_calendar_url(&address)
            .ok_or("Paste the iCal address from Google Calendar’s settings.")?;
        let answer = crate::rss::http::get(url.as_str(), None, None)
            .filter(|answer| answer.status == 200 && google_calendar_url(&answer.url).is_some())
            .ok_or(
                "Could not download this Google Calendar. Check that the iCal address is current.",
            )?;
        String::from_utf8(answer.body)
            .map_err(|_| "The downloaded calendar is not a valid .ics file.".into())
    })
    .await
    .map_err(|_| "Could not download the calendar.".to_string())?
}

#[tauri::command]
pub async fn calendar_import_events(
    app: tauri::AppHandle,
    events: Vec<ImportedEvent>,
    source: Option<ImportSource>,
) -> Result<Snapshot, String> {
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<Store>().import(events, source)?;
        Ok(app.state::<Shared>().refresh())
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn calendar_list_imports(app: tauri::AppHandle) -> Result<Vec<ImportedCalendar>, String> {
    tauri::async_runtime::spawn_blocking(move || app.state::<Store>().list_imports())
        .await
        .map_err(|error| error.to_string())?
}

#[tauri::command]
pub async fn calendar_delete_import(app: tauri::AppHandle, id: String) -> Result<Snapshot, String> {
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<Store>().delete_import(&id)?;
        Ok(app.state::<Shared>().refresh())
    })
    .await
    .map_err(|error| error.to_string())?
}

#[tauri::command]
pub async fn calendar_save_event(app: tauri::AppHandle, draft: Draft) -> Result<Snapshot, String> {
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<Store>().save(draft)?;
        Ok(app.state::<Shared>().refresh())
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub async fn calendar_delete_event(app: tauri::AppHandle, id: String) -> Result<Snapshot, String> {
    tauri::async_runtime::spawn_blocking(move || {
        app.state::<Store>().delete(&id)?;
        Ok(app.state::<Shared>().refresh())
    })
    .await
    .map_err(|e| e.to_string())?
}

#[cfg(test)]
mod tests {
    use super::*;
    fn draft() -> Draft {
        Draft {
            id: None,
            title: " Meeting ".into(),
            start: 1_800_000_000_000,
            end: 1_800_003_600_000,
            all_day: false,
            location: " Office ".into(),
            description: " Agenda ".into(),
            color: "#ff5c63".into(),
        }
    }
    fn store(name: &str) -> Store {
        Store {
            path: Some(
                std::env::temp_dir()
                    .join(format!("vors-calendar-{}-{name}", std::process::id()))
                    .join("events.json"),
            ),
            gate: Mutex::new(()),
        }
    }
    #[test]
    fn create_update_reload_delete() {
        let store = store("crud");
        if let Some(path) = &store.path {
            let _ = fs::remove_file(path);
        }
        let event = store.save(draft()).unwrap();
        assert_eq!(event.title, "Meeting");
        let mut edit = draft();
        edit.id = Some(event.id.clone());
        edit.description = "Changed".into();
        store.save(edit).unwrap();
        // Reopen through a fresh store, as after completely exiting the app.
        let path = store.path.clone().unwrap();
        drop(store);
        let reopened = Store {
            path: Some(path.clone()),
            gate: Mutex::new(()),
        };
        assert_eq!(reopened.load().unwrap().len(), 1);
        assert_eq!(reopened.load().unwrap()[0].description, "Changed");
        reopened.delete(&event.id).unwrap();
        assert!(reopened.load().unwrap().is_empty());
        let _ = fs::remove_dir_all(path.parent().unwrap());
    }
    #[test]
    fn rejects_invalid_ranges_and_preserves_unreadable_data() {
        let mut invalid = draft();
        invalid.end = invalid.start;
        assert!(invalid.validate().is_err());
        invalid = draft();
        invalid.title = "  ".into();
        assert!(invalid.validate().is_err());
        let store = store("corrupt");
        let path = store.path.as_ref().unwrap();
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, b"broken").unwrap();
        assert!(store.save(draft()).is_err());
        assert!(store.delete("missing").is_err());
        assert_eq!(fs::read(path).unwrap(), b"broken");
        let _ = fs::remove_dir_all(path.parent().unwrap());
    }

    #[test]
    fn import_is_atomic_and_reuses_occurrence_ids() {
        let store = store("import");
        let path = store.path.as_ref().unwrap();
        let _ = fs::remove_file(path);
        let local = store.save(draft()).unwrap();
        let imported = |title: &str| ImportedEvent {
            key: "provider-uid/first-occurrence".into(),
            draft: Draft {
                title: title.into(),
                ..draft()
            },
        };
        store.import(vec![imported("First")], None).unwrap();
        let id = store.load().unwrap()[1].id.clone();
        assert!(
            store
                .import(vec![imported("Update"), imported("")], None)
                .is_err()
        );
        assert_eq!(store.load().unwrap()[1].title, "First");
        store.import(vec![imported("Update")], None).unwrap();
        let events = store.load().unwrap();
        assert_eq!(events.len(), 2);
        assert_eq!(events[0].id, local.id);
        assert_eq!(events[1].id, id);
        assert_eq!(events[1].title, "Update");
        let _ = fs::remove_dir_all(path.parent().unwrap());
    }

    #[test]
    fn removes_one_import_and_keeps_other_calendars_and_local_events() {
        let store = store("remove-import");
        let path = store.path.as_ref().unwrap();
        let _ = fs::remove_file(path);
        let local = store.save(draft()).unwrap();
        let imported = || ImportedEvent {
            key: "shared-uid".into(),
            draft: draft(),
        };
        let source = |key: &str| {
            Some(ImportSource {
                key: key.into(),
                title: key.into(),
            })
        };

        store.import(vec![imported()], None).unwrap();
        assert_eq!(store.list_imports().unwrap()[0].id, EARLIER_IMPORTS);
        store.import(vec![imported()], source("First")).unwrap();
        store.import(vec![imported()], source("First")).unwrap();
        store.import(vec![imported()], source("Second")).unwrap();
        let groups = store.list_imports().unwrap();
        assert_eq!(groups.len(), 2);
        assert!(groups.iter().all(|group| group.count == 1));
        let first = groups
            .iter()
            .find(|group| group.title.as_deref() == Some("First"))
            .unwrap();
        store.delete_import(&first.id).unwrap();
        assert_eq!(
            store.list_imports().unwrap()[0].title.as_deref(),
            Some("Second")
        );
        let events = store.load().unwrap();
        assert_eq!(events.len(), 2);
        assert_eq!(events[0].id, local.id);
        assert!(store.delete_import(&local.id).is_err());
        let _ = fs::remove_dir_all(path.parent().unwrap());
    }

    #[test]
    fn download_accepts_only_google_calendar_ics_addresses() {
        assert!(
            google_calendar_url("https://calendar.google.com/calendar/ical/id/public/basic.ics")
                .is_some()
        );
        for address in [
            "http://calendar.google.com/calendar/ical/id/public/basic.ics",
            "https://calendar.google.com.invalid/calendar/ical/id/public/basic.ics",
            "https://calendar.google.com@invalid.example/calendar/ical/id/public/basic.ics",
            "https://calendar.google.com/calendar/u/0/r",
        ] {
            assert!(google_calendar_url(address).is_none());
        }
    }
}
