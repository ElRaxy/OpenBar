// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import Foundation
import Speech

/// A voice note's words, heard on this Mac in voice replies' language. On
/// macOS 26 Dictation's own recognizer (SpeechAnalyzer) hears it, with no
/// permission to ask and many more languages on this Mac; before it, the
/// recognizer voice replies use, only once it's allowed (no one is at the
/// Mac to answer its question).
enum PhoneVoiceHearing {
    /// Why a voice note gave no words.
    enum Failure: Error, Equatable {
        case unreadable
        case tooLong
        case notAllowed
        case dictationOff
        /// Not heard in this language on this Mac.
        case language(String)
        case failed
    }

    /// The longest a voice note may take to be heard.
    static let patience: Duration = .seconds(180)

    /// Voice replies' language: the one picked, else the app's.
    @MainActor static func localeIdentifier() -> String {
        VoiceReplySupport.localeIdentifier(
            saved: UserDefaults.standard.string(forKey: DefaultsKey.notchSessionsVoiceLanguage) ?? "",
            app: L10n.shared.language)
    }

    /// The words in a voice note's file; "" when there are none.
    static func words(in data: Data, locale identifier: String) async throws -> String {
        let sound: [Float]
        do {
            sound = try await Task.detached(priority: .userInitiated) { try PhoneVoice.decode(data) }.value
        } catch PhoneVoice.Unreadable.tooLong {
            throw Failure.tooLong
        } catch {
            throw Failure.unreadable
        }
        // A quiet room gives no words, and none are made up from it.
        guard PhoneVoice.heardSpeech(sound) else { return "" }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("openbar-voice-\(UUID().uuidString)",
                                                                                   isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("note.wav")
        guard FileManager.default.createFile(atPath: file.path, contents: PhoneVoice.wav(sound),
                                             attributes: [.posixPermissions: 0o600]) else { throw Failure.failed }
        let locale = Locale(identifier: identifier)
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                if #available(macOS 26.0, *) { return try await dictated(file, locale: locale) }
                return try await recognized(file, locale: locale)
            }
            group.addTask {
                try await Task.sleep(for: patience)
                throw Failure.failed
            }
            defer { group.cancelAll() }
            return try await group.next() ?? ""
        }
    }

    /// The language's name, for the person.
    private static func name(_ locale: Locale) -> String {
        Locale(identifier: "en_US").localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    @available(macOS 26.0, *)
    private static func dictated(_ file: URL, locale: Locale) async throws -> String {
        guard let supported = await DictationTranscriber.supportedLocale(equivalentTo: locale) else {
            throw Failure.language(name(locale))
        }
        let transcriber = DictationTranscriber(locale: supported, preset: .longDictation)
        do {
            // The language's model, once, from Apple, if this Mac hasn't it yet.
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            async let words: String = transcriber.results.reduce("") { $0 + String($1.text.characters) }
            let audio = try AVAudioFile(forReading: file)
            try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
            return try await words
        } catch is CancellationError {
            throw Failure.failed
        } catch let error as NSError {
            throw VoiceReplySupport.problem(domain: error.domain, code: error.code) == .dictationOff
                ? Failure.dictationOff : Failure.failed
        }
    }

    /// Before macOS 26: the on-device recognizer, only once it's allowed.
    private static func recognized(_ file: URL, locale: Locale) async throws -> String {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { throw Failure.notAllowed }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw Failure.language(name(locale))
        }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation
        let recognition = Recognition()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                recognition.start(recognizer.recognitionTask(with: request) { result, error in
                    if let error = error as NSError? {
                        let failure: Failure = VoiceReplySupport.problem(domain: error.domain, code: error.code) == .dictationOff
                            ? .dictationOff : .failed
                        if recognition.take() { continuation.resume(throwing: failure) }
                    } else if let result, result.isFinal, recognition.take() {
                        continuation.resume(returning: result.bestTranscription.formattedString)
                    }
                })
            }
        } onCancel: {
            recognition.cancel()
        }
    }

    /// The recognizer's task, and its answer taken once whatever it calls back.
    private final class Recognition: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private var task: SFSpeechRecognitionTask?

        func start(_ task: SFSpeechRecognitionTask) {
            lock.lock()
            defer { lock.unlock() }
            self.task = task
        }

        func take() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }

        func cancel() {
            lock.lock()
            let task = task
            lock.unlock()
            task?.cancel()
        }
    }
}
