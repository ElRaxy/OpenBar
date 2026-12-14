// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AudioToolbox
import AVFoundation
import Foundation

/// Voice notes from the phone (windows/src-tauri/src/phone/voice.rs on
/// Windows and Linux): Telegram's and Discord's are Opus in an Ogg file. The
/// Ogg pages are read here and the Opus packets decoded by Core Audio, which
/// has had an Opus decoder longer than it could open Ogg files (macOS 15.4).
/// Nothing is kept: the file and its sound are dropped once heard.
enum PhoneVoice {
    /// The longest voice note that becomes a prompt, in seconds.
    static let maxSeconds = 300
    /// The most of a voice note's words its answer shows: one short line.
    static let echoLimit = 300
    /// The most of a voice note's words that go to the session: what any
    /// reply to a session keeps (`NotchClaudeSessionsSupport.reply`), so the
    /// echo never says more went than did. Five minutes of speech can run
    /// past it.
    static let spokenLimit = NotchClaudeSessionsSupport.replyLimit
    /// The rate the recognizers get.
    static let rate: Double = 16000
    /// Opus' own rate: pre-skip and granule positions count in it (RFC 7845).
    static let opusRate = 48000

    // MARK: What the message says

    /// Whether a voice note is worth fetching, from what its message says.
    enum Gate: Equatable {
        case fetch
        /// Longer than `maxSeconds`.
        case tooLong
        /// Not an Ogg file (Telegram also takes MP3 and M4A as a voice).
        case notOgg
    }

    private static let oggTypes: Set<String> = ["audio/ogg", "audio/opus", "audio/x-opus+ogg", "application/ogg"]

    static func gate(_ voice: [String: Any]) -> Gate {
        if let duration = (voice["duration"] as? NSNumber)?.doubleValue, duration > Double(maxSeconds) { return .tooLong }
        let kind = (voice["mime_type"] as? String ?? "").split(separator: ";", omittingEmptySubsequences: false).first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        // Telegram leaves the type out at times; the file itself tells.
        return kind.isEmpty || oggTypes.contains(kind) ? .fetch : .notOgg
    }

    /// A recognizer's pieces as one text: a space where two pieces meet
    /// with none between them, and every run of spaces and line breaks one
    /// space, as Windows and Linux make whisper's.
    static func joined(_ pieces: [String]) -> String {
        var text = ""
        for piece in pieces {
            if let last = text.last, let first = piece.first, !last.isWhitespace, !first.isWhitespace { text += " " }
            text += piece
        }
        return text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The words that go to the session, and whether they were cut at
    /// `spokenLimit`, counted as `reply` counts (characters).
    static func spoken(_ words: String) -> (text: String, cut: Bool) {
        let text = joined([words])
        guard text.count > spokenLimit else { return (text, false) }
        return (String(text.prefix(spokenLimit)).trimmingCharacters(in: .whitespaces), true)
    }

    /// Whether a message waits behind a voice note still being heard, so it
    /// can't overtake its words: everything but a command, which carries
    /// nothing for a session. A photo waits whatever its caption starts with.
    static func waits(_ text: String, picture: Bool) -> Bool {
        picture || !text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/")
    }

    /// A voice note's words, as the answer to it: one short line of what
    /// went to the session, and a word when not all of it could go.
    static func echo(_ words: String, cut: Bool = false) -> String {
        let trimmed = joined([words])
        let (shown, left) = PhoneHTML.clip(trimmed, utf16: echoLimit)
        let text = left > 0 ? shown.trimmingCharacters(in: .whitespaces) + "…" : shown
        let line = "<i>\(PhoneHTML.escape(text))</i>"
        return cut ? line + "\n" + PhoneMessages.voiceCut : line
    }

    /// `work`'s answer, or `late` once `limit` passes, whether or not the
    /// work heeds being cancelled: a recognizer that keeps going never holds
    /// the answer (or the voice notes after it) up. A task group would wait
    /// for it to finish.
    static func within(_ limit: Duration, otherwise late: Error,
                       _ work: @escaping @Sendable () async throws -> String) async throws -> String {
        let answer = FirstAnswer()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            let working = Task.detached(priority: .userInitiated) {
                do {
                    let words = try await work()
                    if answer.take() { continuation.resume(returning: words) }
                } catch {
                    if answer.take() { continuation.resume(throwing: error) }
                }
            }
            Task.detached {
                try? await Task.sleep(for: limit)
                if answer.take() {
                    working.cancel()
                    continuation.resume(throwing: late)
                }
            }
        }
    }

    /// The first of two answers, taken once.
    private final class FirstAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var given = false

        func take() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if given { return false }
            given = true
            return true
        }
    }

    // MARK: The file

    /// Why a voice note's file gives no sound.
    enum Unreadable: Error, Equatable {
        /// No Ogg page at its start.
        case notOgg
        /// Ogg, but not Opus (Vorbis, say), or more than two channels.
        case notOpus
        /// It ends inside a page or a packet, or a page is malformed.
        case broken
        /// Opus that wouldn't decode, or no sound at all.
        case undecodable
        /// Longer than its message said, past `maxSeconds`.
        case tooLong
    }

    /// An Ogg Opus file's first stream: its header's facts and its audio packets.
    struct Stream: Equatable {
        var channels: Int
        var preSkip: Int
        var packets: [Data]
        /// The last page's granule position: where the sound ends, in 48 kHz samples.
        var granule: Int64
    }

    /// The packets of an Ogg file's first logical stream (RFC 3533): its
    /// pages' segment tables joined, a packet ending at a lacing value under
    /// 255, one spanning pages carried over to the next.
    static func packets(_ data: Data) throws -> (packets: [Data], granule: Int64) {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, bytes[0] == 0x4F, bytes[1] == 0x67, bytes[2] == 0x67, bytes[3] == 0x53 else {
            throw Unreadable.notOgg
        }
        var packets: [Data] = []
        var partial = Data()
        var serial: UInt32?
        var granule: Int64 = -1
        var at = 0
        while at < bytes.count {
            guard at + 27 <= bytes.count, bytes[at] == 0x4F, bytes[at + 1] == 0x67, bytes[at + 2] == 0x67, bytes[at + 3] == 0x53,
                  bytes[at + 4] == 0 else { throw Unreadable.broken }
            let continued = bytes[at + 5] & 0x01 != 0
            let pageGranule = (0..<8).reduce(Int64(0)) { $0 | Int64(bytes[at + 6 + $1]) << (8 * $1) }
            let pageSerial = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[at + 14 + $1]) << (8 * $1) }
            let segments = Int(bytes[at + 26])
            guard at + 27 + segments <= bytes.count else { throw Unreadable.broken }
            let table = bytes[(at + 27)..<(at + 27 + segments)]
            let length = table.reduce(0) { $0 + Int($1) }
            var body = at + 27 + segments
            guard body + length <= bytes.count else { throw Unreadable.broken }
            defer { at = body }
            if serial == nil { serial = pageSerial }
            // Another stream's page (a chained or multiplexed file): passed by.
            guard pageSerial == serial else {
                body += length
                continue
            }
            // A page that doesn't carry on a packet drops one left unfinished.
            if !continued { partial = Data() }
            var ended = false
            for lace in table {
                partial.append(contentsOf: bytes[body..<(body + Int(lace))])
                body += Int(lace)
                if lace < 255 {
                    packets.append(partial)
                    partial = Data()
                    ended = true
                }
            }
            if ended, pageGranule >= 0 { granule = pageGranule }
        }
        // The file ends inside a packet.
        guard partial.isEmpty else { throw Unreadable.broken }
        return (packets, granule)
    }

    /// The identification header: its channels and pre-skip (RFC 7845 5.1).
    static func head(_ packet: Data) throws -> (channels: Int, preSkip: Int) {
        let b = [UInt8](packet)
        guard b.count >= 19, b.starts(with: Array("OpusHead".utf8)), b[8] <= 15 else { throw Unreadable.notOpus }
        let channels = Int(b[9])
        // Mono or stereo only, in their own order or Vorbis's.
        guard (1...2).contains(channels), b[18] <= 1 else { throw Unreadable.notOpus }
        return (channels, Int(b[10]) | Int(b[11]) << 8)
    }

    static func stream(_ data: Data) throws -> Stream {
        let (all, granule) = try packets(data)
        guard let first = all.first else { throw Unreadable.broken }
        let (channels, preSkip) = try head(first)
        guard all.count >= 2 else { throw Unreadable.broken }
        guard all[1].starts(with: Array("OpusTags".utf8)) else { throw Unreadable.notOpus }
        return Stream(channels: channels, preSkip: preSkip, packets: Array(all.dropFirst(2)).filter { !$0.isEmpty },
                      granule: granule)
    }

    /// Samples at 48 kHz in an Opus packet, from its TOC byte (RFC 6716 3.1);
    /// nil for a packet that can't be one.
    static func frames(_ packet: Data) -> Int? {
        guard let toc = packet.first else { return nil }
        let config = Int(toc >> 3)
        let size: Int
        if config < 12 {
            size = [480, 960, 1920, 2880][config % 4]
        } else if config < 16 {
            size = [480, 960][config % 2]
        } else {
            size = [120, 240, 480, 960][config % 4]
        }
        let count: Int
        switch toc & 3 {
        case 0: count = 1
        case 1, 2: count = 2
        default:
            guard packet.count >= 2 else { return nil }
            count = Int(packet[packet.startIndex + 1] & 0x3F)
        }
        // At most 120 ms in a packet.
        guard count > 0, size * count <= 5760 else { return nil }
        return size * count
    }

    // MARK: The sound

    /// A voice note's sound at 16 kHz, mono.
    static func decode(_ data: Data, maxSeconds: Int = maxSeconds) throws -> [Float] {
        let stream = try stream(data)
        guard let firstFrames = stream.packets.first.flatMap(frames) else { throw Unreadable.undecodable }
        var description = AudioStreamBasicDescription(
            mSampleRate: Double(opusRate), mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(firstFrames), mBytesPerFrame: 0, mChannelsPerFrame: UInt32(stream.channels),
            mBitsPerChannel: 0, mReserved: 0)
        guard let opus = AVAudioFormat(streamDescription: &description),
              let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(opusRate),
                                      channels: AVAudioChannelCount(stream.channels), interleaved: false),
              let converter = AVAudioConverter(from: opus, to: pcm),
              let chunk = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 5760 * 4) else { throw Unreadable.undecodable }
        let largest = max(stream.packets.map(\.count).max() ?? 1, 1)
        let limit = (maxSeconds + 1) * opusRate
        var mono: [Float] = []
        var next = 0
        var bad = false
        while true {
            chunk.frameLength = 0
            var failure: NSError?
            let status = converter.convert(to: chunk, error: &failure) { _, state in
                while next < stream.packets.count {
                    let packet = stream.packets[next]
                    next += 1
                    guard let frames = frames(packet) else {
                        bad = true
                        continue
                    }
                    let input = AVAudioCompressedBuffer(format: opus, packetCapacity: 1, maximumPacketSize: largest)
                    packet.withUnsafeBytes { input.data.copyMemory(from: $0.baseAddress!, byteCount: packet.count) }
                    input.packetDescriptions?[0] = AudioStreamPacketDescription(
                        mStartOffset: 0, mVariableFramesInPacket: UInt32(frames), mDataByteSize: UInt32(packet.count))
                    input.packetCount = 1
                    input.byteLength = UInt32(packet.count)
                    state.pointee = .haveData
                    return input
                }
                state.pointee = .endOfStream
                return nil
            }
            if status == .error || bad { throw Unreadable.undecodable }
            let count = Int(chunk.frameLength)
            if count > 0, let channels = chunk.floatChannelData {
                for i in 0..<count {
                    var sum: Float = 0
                    for c in 0..<stream.channels { sum += channels[c][i] }
                    mono.append(sum / Float(stream.channels))
                }
                if mono.count > limit { throw Unreadable.tooLong }
            }
            if status == .endOfStream || (count == 0 && next >= stream.packets.count) { break }
        }
        // The encoder's lead-in goes, and the end is where the last page says.
        let end = stream.granule >= 0 ? max(0, Int(stream.granule) - stream.preSkip) : mono.count
        let trimmed = Array(mono.dropFirst(stream.preSkip).prefix(end))
        guard !trimmed.isEmpty else { throw Unreadable.undecodable }
        return try resampled(trimmed)
    }

    /// 48 kHz mono to 16 kHz mono.
    private static func resampled(_ sound: [Float]) throws -> [Float] {
        guard let from = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(opusRate), channels: 1,
                                       interleaved: false),
              let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: from, to: to),
              let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(sound.count)),
              let output = AVAudioPCMBuffer(pcmFormat: to,
                                            frameCapacity: AVAudioFrameCount(Double(sound.count) * rate / Double(opusRate)) + 1024)
        else { throw Unreadable.undecodable }
        sound.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: sound.count) }
        input.frameLength = AVAudioFrameCount(sound.count)
        var given = false
        var failure: NSError?
        let status = converter.convert(to: output, error: &failure) { _, state in
            if given {
                state.pointee = .endOfStream
                return nil
            }
            given = true
            state.pointee = .haveData
            return input
        }
        guard status != .error, let samples = output.floatChannelData else { throw Unreadable.undecodable }
        return Array(UnsafeBufferPointer(start: samples[0], count: Int(output.frameLength)))
    }

    /// Whether there's a voice in it, loud enough in some 100 ms piece: the
    /// island's recorder takes quieter audio for a quiet room (as Windows'
    /// `SPEECH_RMS`, about -44 dBFS).
    static func heardSpeech(_ sound: [Float]) -> Bool {
        let piece = Int(rate / 10)
        return stride(from: 0, to: sound.count, by: piece).contains { start in
            let part = sound[start..<min(start + piece, sound.count)]
            let power = part.reduce(Float(0)) { $0 + $1 * $1 } / Float(part.count)
            return power.squareRoot() >= 0.006
        }
    }

    /// The sound as a 16-bit WAV file at 16 kHz, with 0.8 s of quiet after
    /// it: Apple's recognizers drop a last word that ends with the file.
    static func wav(_ sound: [Float]) -> Data {
        let padded = sound + [Float](repeating: 0, count: Int(rate * 0.8))
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(padded.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); data.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(bytes)
        data.reserveCapacity(data.count + padded.count * 2)
        for sample in padded { u16(UInt16(bitPattern: Int16(max(-1, min(1, sample)) * 32767))) }
        return data
    }
}
