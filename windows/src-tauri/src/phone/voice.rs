// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

//! Voice notes from the phone (PhoneVoice.swift on the Mac): Telegram's and
//! Discord's are Opus in an Ogg file, decoded here to 16 kHz mono for
//! whisper.cpp, the voice replies' recognizer (src/voice). Nothing is kept:
//! the file and its samples are dropped once its words are known.

use serde_json::Value;
use std::io::Cursor;

/// The longest voice note that becomes a prompt, in seconds.
pub const MAX_SECONDS: u64 = 300;
/// The most of a voice note's words that go to the session: what any reply
/// to a session keeps (`reply_text`), so the echo never says more went than
/// did. Five minutes of speech can run past it.
pub const SPOKEN_LIMIT: usize = crate::sessions::service::REPLY_LIMIT;
/// The longest a voice note may take to be heard, as on the Mac.
pub const HEARING_PATIENCE: std::time::Duration = std::time::Duration::from_secs(180);

/// A recognizer's pieces as one text: a space where two pieces meet with
/// none between them, and every run of spaces and line breaks one space,
/// as on the Mac (PhoneVoice.joined).
pub fn joined(pieces: &[&str]) -> String {
    let mut text = String::new();
    for piece in pieces {
        if let (Some(last), Some(first)) = (text.chars().last(), piece.chars().next())
            && !last.is_whitespace()
            && !first.is_whitespace()
        {
            text.push(' ');
        }
        text.push_str(piece);
    }
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The words that go to the session, and whether they were cut at
/// SPOKEN_LIMIT, counted as `reply_text` counts (characters).
pub fn spoken(words: &str) -> (String, bool) {
    let text = joined(&[words]);
    if text.chars().count() <= SPOKEN_LIMIT {
        return (text, false);
    }
    let shown: String = text.chars().take(SPOKEN_LIMIT).collect();
    (shown.trim_end().to_owned(), true)
}
/// The rate whisper wants.
pub const RATE: u32 = crate::voice::SAMPLE_RATE;
/// Opus' own rate: pre-skip and granule positions count in it (RFC 7845).
const OPUS_RATE: u64 = 48_000;
/// The longest frame a packet holds, 120 ms, at 16 kHz.
const MAX_FRAME: usize = 120 * RATE as usize / 1000;
/// What a voice note's file may be called, beside "audio/ogg".
const OGG_TYPES: [&str; 4] = [
    "audio/ogg",
    "audio/opus",
    "audio/x-opus+ogg",
    "application/ogg",
];

/// Whether a voice note is worth fetching, from what the message says of it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Gate {
    Fetch,
    /// Longer than `MAX_SECONDS`.
    TooLong,
    /// Not an Ogg file (Telegram also takes MP3 and M4A as a voice).
    NotOgg,
}

pub fn gate(voice: &Value) -> Gate {
    if voice["duration"]
        .as_f64()
        .is_some_and(|d| d > MAX_SECONDS as f64)
    {
        return Gate::TooLong;
    }
    let kind = voice["mime_type"]
        .as_str()
        .unwrap_or("")
        .split(';')
        .next()
        .unwrap_or("")
        .trim()
        .to_ascii_lowercase();
    // Telegram leaves the type out at times; the file itself tells.
    if kind.is_empty() || OGG_TYPES.contains(&kind.as_str()) {
        Gate::Fetch
    } else {
        Gate::NotOgg
    }
}

/// Why a voice note's file gives no sound.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Unreadable {
    /// No Ogg page at its start.
    NotOgg,
    /// Ogg, but not Opus (Vorbis, say), or more than two channels.
    NotOpus,
    /// It ends inside a page, or a page is malformed.
    Broken,
    /// Opus that wouldn't decode, or no sound at all.
    Undecodable,
    /// Longer than its message said, past `MAX_SECONDS`.
    TooLong,
}

/// The identification header: its channels and pre-skip (RFC 7845 5.1).
fn opus_head(data: &[u8]) -> Result<(usize, u64), Unreadable> {
    if data.len() < 19 || !data.starts_with(b"OpusHead") {
        return Err(Unreadable::NotOpus);
    }
    // Version 0.x only: a higher major version may not be read alike.
    if data[8] > 15 {
        return Err(Unreadable::NotOpus);
    }
    let channels = data[9] as usize;
    let family = data[18];
    if !(1..=2).contains(&channels) || family > 1 {
        return Err(Unreadable::NotOpus);
    }
    let pre_skip = u16::from_le_bytes([data[10], data[11]]) as u64;
    Ok((channels, pre_skip))
}

/// A voice note's sound at 16 kHz, mono.
pub fn decode(bytes: &[u8]) -> Result<Vec<f32>, Unreadable> {
    decode_up_to(bytes, MAX_SECONDS)
}

fn decode_up_to(bytes: &[u8], max_seconds: u64) -> Result<Vec<f32>, Unreadable> {
    if !bytes.starts_with(b"OggS") {
        return Err(Unreadable::NotOgg);
    }
    let mut reader = ogg::PacketReader::new(Cursor::new(bytes));
    let head = reader
        .read_packet()
        .map_err(|_| Unreadable::Broken)?
        .ok_or(Unreadable::Broken)?;
    let serial = head.stream_serial();
    let (channels, pre_skip) = opus_head(&head.data)?;
    // The comment header comes next; another stream's pages are passed by.
    let tags = loop {
        let packet = reader
            .read_packet()
            .map_err(|_| Unreadable::Broken)?
            .ok_or(Unreadable::Broken)?;
        if packet.stream_serial() == serial {
            break packet;
        }
    };
    if !tags.data.starts_with(b"OpusTags") {
        return Err(Unreadable::NotOpus);
    }
    let mut decoder =
        opus_rs::OpusDecoder::new(RATE as i32, channels).map_err(|_| Unreadable::Undecodable)?;
    // A second over, for a duration its message rounded.
    let limit = (max_seconds as usize + 1) * RATE as usize;
    let mut frame = vec![0f32; MAX_FRAME * channels];
    let mut out: Vec<f32> = Vec::new();
    let mut granule = None;
    loop {
        let packet = match reader.read_packet() {
            Ok(Some(packet)) => packet,
            Ok(None) => break,
            Err(_) => return Err(Unreadable::Broken),
        };
        if packet.stream_serial() != serial || packet.data.is_empty() {
            continue;
        }
        granule = Some(packet.absgp_page());
        let n = decoder
            .decode(&packet.data, MAX_FRAME, &mut frame)
            .map_err(|_| Unreadable::Undecodable)?;
        let n = n.min(MAX_FRAME);
        out.extend((0..n).map(|i| {
            (0..channels).map(|c| frame[i * channels + c]).sum::<f32>() / channels as f32
        }));
        if out.len() > limit {
            return Err(Unreadable::TooLong);
        }
        if packet.last_in_stream() {
            break;
        }
    }
    let Some(granule) = granule else {
        return Err(Unreadable::Undecodable);
    };
    // The encoder's lead-in goes, and the end is where the last page says.
    let skip = (pre_skip * RATE as u64 / OPUS_RATE) as usize;
    let end = (granule.saturating_sub(pre_skip) * RATE as u64 / OPUS_RATE) as usize;
    let sound: Vec<f32> = out.into_iter().skip(skip).take(end).collect();
    if sound.is_empty() {
        return Err(Unreadable::Undecodable);
    }
    Ok(sound)
}

/// The language voice replies are heard in, as whisper names it: the one
/// picked in Settings, else the app's. "auto" (the app following the
/// system, or Settings' Detect) lets whisper tell, as it does a voice
/// note in a language the app isn't in.
#[cfg_attr(not(any(windows, target_os = "linux")), allow(dead_code))]
pub fn language(prefs: &Value) -> Option<&'static str> {
    let picked = prefs
        .pointer("/sessions/voiceLanguage")
        .and_then(Value::as_str)
        .unwrap_or("");
    let choice = if picked.is_empty() {
        prefs
            .pointer("/island/language")
            .and_then(Value::as_str)
            .unwrap_or("")
    } else {
        picked
    };
    crate::voice::whisper_language(choice)
}

/// Whether there's a voice in it: whisper makes words up from a quiet room,
/// as the island's recorder knows (`SPEECH_RMS`).
pub fn heard_speech(sound: &[f32]) -> bool {
    // Loudness in 100 ms pieces: one loud piece is enough.
    sound.chunks(RATE as usize / 10).any(|piece| {
        let power = piece.iter().map(|s| s * s).sum::<f32>() / piece.len().max(1) as f32;
        power.sqrt() >= crate::voice::SPEECH_RMS
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    const EN: &[u8] = include_bytes!("voice_fixtures/en-20ms.ogg");
    const PL: &[u8] = include_bytes!("voice_fixtures/pl-60ms.ogg");
    const STEREO: &[u8] = include_bytes!("voice_fixtures/tone-stereo.ogg");

    fn seconds(sound: &[f32]) -> f64 {
        sound.len() as f64 / RATE as f64
    }

    #[test]
    fn voice_notes_decode_to_their_length_at_16_khz() {
        // ffprobe: 2.138 s, 2.986 s and 0.507 s.
        for (bytes, length) in [(EN, 2.138), (PL, 2.986), (STEREO, 0.507)] {
            let sound = decode(bytes).unwrap();
            assert!(
                (seconds(&sound) - length).abs() < 0.03,
                "{} s, not {length} s",
                seconds(&sound)
            );
            assert!(heard_speech(&sound));
            assert!(sound.iter().all(|s| s.is_finite() && s.abs() <= 1.5));
        }
    }

    #[test]
    fn a_page_per_packet_decodes_the_same() {
        // Repaged with every packet on a page of its own: the same sound.
        let mut reader = ogg::PacketReader::new(Cursor::new(EN));
        let mut repaged = Vec::new();
        {
            let mut writer = ogg::PacketWriter::new(Cursor::new(&mut repaged));
            let mut packets = Vec::new();
            while let Some(p) = reader.read_packet().unwrap() {
                packets.push(p);
            }
            let last = packets.len() - 1;
            for (i, p) in packets.into_iter().enumerate() {
                let end = if i == last {
                    ogg::PacketWriteEndInfo::EndStream
                } else {
                    ogg::PacketWriteEndInfo::EndPage
                };
                let granule = p.absgp_page();
                writer.write_packet(p.data, 7, end, granule).unwrap();
            }
        }
        assert_eq!(decode(&repaged).unwrap(), decode(EN).unwrap());
    }

    #[test]
    fn what_isnt_a_voice_note_says_why() {
        assert_eq!(decode(b"ID3\x03 not ogg"), Err(Unreadable::NotOgg));
        assert_eq!(decode(b""), Err(Unreadable::NotOgg));
        // Cut short inside its pages.
        assert_eq!(decode(&EN[..EN.len() / 2]), Err(Unreadable::Broken));
        assert_eq!(decode(&EN[..40]), Err(Unreadable::Broken));
        // Ogg, but Vorbis's header: not Opus.
        let mut vorbis = Vec::new();
        {
            let mut writer = ogg::PacketWriter::new(Cursor::new(&mut vorbis));
            writer
                .write_packet(
                    b"\x01vorbis\0\0\0\0\x01\x44\xac\0\0".to_vec(),
                    1,
                    ogg::PacketWriteEndInfo::EndStream,
                    0,
                )
                .unwrap();
        }
        assert_eq!(decode(&vorbis), Err(Unreadable::NotOpus));
        // Only its two headers: no sound.
        let mut headers = Vec::new();
        {
            let mut reader = ogg::PacketReader::new(Cursor::new(EN));
            let mut writer = ogg::PacketWriter::new(Cursor::new(&mut headers));
            let head = reader.read_packet().unwrap().unwrap();
            let tags = reader.read_packet().unwrap().unwrap();
            writer
                .write_packet(head.data, 1, ogg::PacketWriteEndInfo::EndPage, 0)
                .unwrap();
            writer
                .write_packet(tags.data, 1, ogg::PacketWriteEndInfo::EndStream, 0)
                .unwrap();
        }
        assert_eq!(decode(&headers), Err(Unreadable::Undecodable));
    }

    #[test]
    fn longer_than_it_said_is_cut_off() {
        // 2.14 s of sound: over a limit of 1 s (with its second over), not of 2 s.
        assert_eq!(decode_up_to(EN, 0), Err(Unreadable::TooLong));
        assert_eq!(decode_up_to(EN, 1), Err(Unreadable::TooLong));
        assert!(decode_up_to(EN, 2).is_ok());
    }

    #[test]
    fn opus_heads_of_other_kinds_are_turned_down() {
        let head = |channels: u8, family: u8, version: u8| {
            let mut h = b"OpusHead".to_vec();
            h.extend([
                version, channels, 0x38, 0x01, 0x80, 0xbb, 0, 0, 0, 0, family,
            ]);
            h
        };
        assert_eq!(opus_head(&head(1, 0, 1)), Ok((1, 312)));
        assert_eq!(opus_head(&head(2, 0, 1)), Ok((2, 312)));
        assert_eq!(opus_head(&head(6, 1, 1)), Err(Unreadable::NotOpus));
        assert_eq!(opus_head(&head(0, 0, 1)), Err(Unreadable::NotOpus));
        assert_eq!(opus_head(&head(2, 255, 1)), Err(Unreadable::NotOpus));
        assert_eq!(opus_head(&head(1, 0, 16)), Err(Unreadable::NotOpus));
        assert_eq!(opus_head(b"OpusHead"), Err(Unreadable::NotOpus));
    }

    #[test]
    fn damaged_sound_never_panics() {
        // Bytes changed all over the audio pages: an error or some sound,
        // never a panic (a release build aborts on one).
        let mut seed = 0x2545_f491_4f6c_dd1du64;
        let mut next = || {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };
        for fixture in [EN, PL, STEREO] {
            for _ in 0..400 {
                let mut bytes = fixture.to_vec();
                for _ in 0..1 + next() % 24 {
                    let at = 120 + (next() as usize % (bytes.len() - 120));
                    bytes[at] = next() as u8;
                }
                let _ = decode(&bytes);
            }
        }
    }

    #[test]
    fn damaged_opus_in_sound_pages_never_panics() {
        // The pages written again with their checksums right, so the damage
        // reaches opus-rs itself: changed, cut, lengthened, or made-up
        // packets. An error or some sound, never a panic.
        let mut seed = 0x9e37_79b9_7f4a_7c15u64;
        let mut next = || {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };
        let mut reached = 0;
        for fixture in [EN, PL, STEREO] {
            let mut reader = ogg::PacketReader::new(Cursor::new(fixture));
            let mut packets = Vec::new();
            while let Some(p) = reader.read_packet().unwrap() {
                packets.push((p.data.clone(), p.absgp_page()));
            }
            for _ in 0..300 {
                let mut changed = packets.clone();
                for (data, _) in changed.iter_mut().skip(2) {
                    match next() % 6 {
                        0 if !data.is_empty() => {
                            for _ in 0..1 + next() % 8 {
                                let at = next() as usize % data.len();
                                data[at] = next() as u8;
                            }
                        }
                        1 => data.truncate(next() as usize % (data.len() + 1)),
                        2 => data.extend((0..next() % 64).map(|_| next() as u8)),
                        3 => {
                            *data = (0..1 + next() % 1275).map(|_| next() as u8).collect();
                        }
                        4 if !data.is_empty() => data[0] = next() as u8,
                        _ => {}
                    }
                }
                let mut bytes = Vec::new();
                {
                    let mut writer = ogg::PacketWriter::new(Cursor::new(&mut bytes));
                    let last = changed.len() - 1;
                    for (i, (data, granule)) in changed.into_iter().enumerate() {
                        let end = if i == last {
                            ogg::PacketWriteEndInfo::EndStream
                        } else if i < 2 {
                            ogg::PacketWriteEndInfo::EndPage
                        } else {
                            ogg::PacketWriteEndInfo::NormalPacket
                        };
                        writer.write_packet(data, 7, end, granule).unwrap();
                    }
                }
                match decode(&bytes) {
                    Ok(sound) => {
                        reached += 1;
                        assert!(sound.iter().all(|s| s.is_finite()));
                    }
                    Err(Unreadable::Undecodable | Unreadable::TooLong) => reached += 1,
                    Err(_) => {}
                }
            }
        }
        assert!(reached > 300, "the damage reached the decoder: {reached}");
    }

    #[test]
    fn quiet_audio_has_no_speech() {
        assert!(!heard_speech(&vec![0.0; RATE as usize * 2]));
        assert!(!heard_speech(&vec![0.001; RATE as usize]));
        assert!(!heard_speech(&[]));
        let mut one_word = vec![0.0; RATE as usize * 2];
        for (i, s) in one_word[16_000..17_600].iter_mut().enumerate() {
            *s = 0.2 * ((i as f32) * 0.05).sin();
        }
        assert!(heard_speech(&one_word));
    }

    #[test]
    fn the_language_is_voice_replies_one() {
        let prefs = |voice: &str, app: &str| json!({"sessions": {"voiceLanguage": voice}, "island": {"language": app}});
        assert_eq!(language(&prefs("pl", "en")), Some("pl"));
        assert_eq!(language(&prefs("", "de")), Some("de"));
        assert_eq!(language(&prefs("auto", "de")), None);
        assert_eq!(language(&prefs("", "auto")), None);
        assert_eq!(language(&json!({})), None);
    }

    #[test]
    fn the_gate_reads_duration_and_type() {
        let cases: Value = serde_json::from_str(include_str!("phone_cases.json")).unwrap();
        for item in cases["voice"]["gate"].as_array().unwrap() {
            let expect = match item["expect"].as_str().unwrap() {
                "fetch" => Gate::Fetch,
                "tooLong" => Gate::TooLong,
                "notOgg" => Gate::NotOgg,
                other => panic!("{other}"),
            };
            assert_eq!(gate(&item["voice"]), expect, "{}", item["name"]);
        }
        assert_eq!(gate(&json!({})), Gate::Fetch);
    }
}
