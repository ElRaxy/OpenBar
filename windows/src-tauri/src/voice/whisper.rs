// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! whisper.cpp on this PC's CPU. While the microphone is open, what it heard
//! is transcribed again about every second for the words as they come; once
//! it closes, one last time for the words that stay.

use super::capture::Audio;
use super::{PARTIAL_EVERY_MS, Problem, SAMPLE_RATE, clean};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant, SystemTime};
use whisper_rs::{
    FullParams, SamplingStrategy, WhisperContext, WhisperContextParameters, WhisperState,
};

fn load(model: &Path) -> Result<WhisperContext, Problem> {
    // whisper.cpp prints its progress to stderr; the island has no console.
    whisper_rs::install_logging_hooks();
    WhisperContext::new_with_params(model, WhisperContextParameters::default())
        .map_err(|_| Problem::Failed)
}

/// whisper.cpp asks this between its steps: true once `flag` (an
/// AtomicBool) is set, and it stops there.
unsafe extern "C" fn stop_when_set(flag: *mut std::ffi::c_void) -> bool {
    !flag.is_null() && unsafe { &*(flag as *const AtomicBool) }.load(Ordering::SeqCst)
}

fn transcribe(
    state: &mut WhisperState,
    language: Option<&str>,
    audio: &[f32],
) -> Result<String, Problem> {
    transcribe_until(state, language, audio, None)
}

/// `transcribe`, stopped early once `stop` is set. whisper-rs's own
/// closure-taking abort setter isn't used: it reads its boxed closure back
/// as another type.
fn transcribe_until(
    state: &mut WhisperState,
    language: Option<&str>,
    audio: &[f32],
    stop: Option<&AtomicBool>,
) -> Result<String, Problem> {
    let mut params = FullParams::new(SamplingStrategy::Greedy { best_of: 1 });
    if let Some(stop) = stop {
        // SAFETY: the flag outlives `state.full` below, which alone calls it,
        // and is only read there.
        unsafe {
            params.set_abort_callback(Some(stop_when_set));
            params.set_abort_callback_user_data(stop as *const AtomicBool as *mut std::ffi::c_void);
        }
    }
    params.set_language(Some(language.unwrap_or("auto")));
    params.set_translate(false);
    params.set_no_context(true);
    params.set_suppress_blank(true);
    params.set_suppress_nst(true);
    params.set_print_progress(false);
    params.set_print_realtime(false);
    params.set_print_special(false);
    params.set_print_timestamps(false);
    let threads = std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(4)
        .clamp(1, 8);
    params.set_n_threads(threads as i32);
    // Under a second of audio, whisper pads it; a short word still reads.
    let mut padded;
    let audio = if audio.len() < SAMPLE_RATE as usize {
        padded = audio.to_vec();
        padded.resize(SAMPLE_RATE as usize + SAMPLE_RATE as usize / 4, 0.0);
        &padded[..]
    } else {
        audio
    };
    state.full(params, audio).map_err(|_| Problem::Failed)?;
    if stop.is_some_and(|s| s.load(Ordering::SeqCst)) {
        return Err(Problem::Failed);
    }
    let mut text = String::new();
    for segment in state.as_iter() {
        if let Ok(piece) = segment.to_str_lossy() {
            text.push_str(&piece);
        }
    }
    Ok(clean(&text))
}

/// Transcribes as the audio comes, until it stops; None when cancelled.
pub fn listen(
    model: &Path,
    language: Option<&str>,
    audio: &Audio,
    stop: &AtomicBool,
    cancel: &AtomicBool,
    partial: impl Fn(String),
) -> Result<Option<String>, Problem> {
    let context = load(model)?;
    let mut state = context.create_state().map_err(|_| Problem::Failed)?;
    let mut last = Instant::now();
    let mut transcribed = 0usize;
    let mut said = String::new();
    loop {
        std::thread::sleep(Duration::from_millis(50));
        if cancel.load(Ordering::SeqCst) {
            return Ok(None);
        }
        if stop.load(Ordering::SeqCst) || audio.is_done() {
            break;
        }
        let length = audio.len();
        let due = last.elapsed() >= Duration::from_millis(PARTIAL_EVERY_MS);
        // Half a second more since the last time, and a voice somewhere in it.
        if due && length >= transcribed + SAMPLE_RATE as usize / 2 && audio.heard_speech() {
            let text = transcribe(&mut state, language, &audio.snapshot())?;
            transcribed = length;
            last = Instant::now();
            if text != said && !cancel.load(Ordering::SeqCst) {
                said = text.clone();
                partial(text);
            }
        }
    }
    // Wait for the microphone thread, so the last words are all in.
    while !audio.is_done() {
        std::thread::sleep(Duration::from_millis(10));
    }
    if cancel.load(Ordering::SeqCst) {
        return Ok(None);
    }
    if !audio.heard_speech() {
        return Ok(Some(String::new()));
    }
    transcribe(&mut state, language, &audio.snapshot()).map(Some)
}

/// The model voice notes from the phone are heard with, kept loaded between
/// them so each note doesn't load it again, and let go once unused a while.
struct Kept {
    path: PathBuf,
    modified: Option<SystemTime>,
    context: Arc<WhisperContext>,
    used: Instant,
}

static KEPT: Mutex<Option<Kept>> = Mutex::new(None);
static LETTING_GO: AtomicBool = AtomicBool::new(false);
const KEEP_FOR: Duration = Duration::from_secs(600);

/// The model at `model`, loaded once while it stays the same file.
fn kept(model: &Path) -> Result<Arc<WhisperContext>, Problem> {
    let modified = std::fs::metadata(model).and_then(|m| m.modified()).ok();
    let mut kept = KEPT.lock().unwrap();
    if let Some(held) = kept.as_mut()
        && held.path == model
        && held.modified == modified
    {
        held.used = Instant::now();
        return Ok(held.context.clone());
    }
    let context = Arc::new(load(model)?);
    *kept = Some(Kept {
        path: model.to_owned(),
        modified,
        context: context.clone(),
        used: Instant::now(),
    });
    // One watcher lets it go once it has gone unused KEEP_FOR.
    if !LETTING_GO.swap(true, Ordering::SeqCst) {
        std::thread::spawn(|| {
            loop {
                std::thread::sleep(Duration::from_secs(60));
                let mut kept = KEPT.lock().unwrap();
                if kept.as_ref().is_none_or(|k| k.used.elapsed() >= KEEP_FOR) {
                    *kept = None;
                    LETTING_GO.store(false, Ordering::SeqCst);
                    return;
                }
            }
        });
    }
    Ok(context)
}

/// A whole recording heard with the kept model, given up once `limit`
/// passes: whisper.cpp is told to stop, and the answer is a failure.
pub fn transcribe_within(
    model: &Path,
    language: Option<&str>,
    audio: &[f32],
    limit: Duration,
) -> Result<String, Problem> {
    let context = kept(model)?;
    let mut state = context.create_state().map_err(|_| Problem::Failed)?;
    let stop = Arc::new(AtomicBool::new(false));
    let finished = Arc::new((Mutex::new(false), Condvar::new()));
    let watcher = {
        let stop = stop.clone();
        let finished = finished.clone();
        std::thread::spawn(move || {
            let (lock, wake) = &*finished;
            let (_done, waited) = wake
                .wait_timeout_while(lock.lock().unwrap(), limit, |done| !*done)
                .unwrap();
            if waited.timed_out() {
                stop.store(true, Ordering::SeqCst);
            }
        })
    };
    let result = transcribe_until(&mut state, language, audio, Some(&stop));
    {
        let (lock, wake) = &*finished;
        *lock.lock().unwrap() = true;
        wake.notify_all();
    }
    let _ = watcher.join();
    if stop.load(Ordering::SeqCst) {
        return Err(Problem::Failed);
    }
    result
}

/// One transcription of a whole recording, for the probe.
pub fn transcribe_once(
    model: &Path,
    language: Option<&str>,
    audio: &[f32],
) -> Result<String, Problem> {
    let context = load(model)?;
    let mut state = context.create_state().map_err(|_| Problem::Failed)?;
    transcribe(&mut state, language, audio)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A real model, named by OPENBAR_WHISPER_MODEL; none here, nothing to run.
    fn model() -> Option<PathBuf> {
        std::env::var_os("OPENBAR_WHISPER_MODEL")
            .map(PathBuf::from)
            .filter(|p| p.exists())
    }

    #[test]
    fn a_note_past_its_limit_is_given_up_and_the_model_kept() {
        let Some(model) = model() else {
            eprintln!("no OPENBAR_WHISPER_MODEL: skipped");
            return;
        };
        // Loaded once while it stays the same file.
        let first = kept(&model).unwrap();
        let again = kept(&model).unwrap();
        assert!(
            Arc::ptr_eq(&first, &again),
            "the model is kept, not loaded again"
        );
        // A minute of noise with a limit far too short: given up, quickly.
        let noise: Vec<f32> = (0..60 * 16_000u64)
            .map(|i| ((i * 7919 % 1000) as f32 / 1000.0 - 0.5) * 0.2)
            .collect();
        let started = Instant::now();
        let got = transcribe_within(&model, Some("en"), &noise, Duration::from_millis(50));
        assert!(got.is_err(), "{got:?}");
        assert!(
            started.elapsed() < Duration::from_secs(20),
            "{:?}",
            started.elapsed()
        );
        // And with time enough, a short silence still comes back.
        let quiet = vec![0.0f32; 16_000];
        assert!(transcribe_within(&model, Some("en"), &quiet, Duration::from_secs(60)).is_ok());
    }
}
