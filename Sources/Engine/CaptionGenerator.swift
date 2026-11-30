import Foundation
import AVFoundation
import Speech

/// Whether auto captions can run, and if not, why (each case has a plain message).
enum CaptionAvailability: Equatable {
    case available
    /// Permission not asked yet: call `CaptionGenerator.requestAuthorization()`.
    case needsPermission
    case denied
    /// No on-device recognizer for this language on this device. Montara never falls back to a server.
    case notSupported(language: String)
    case temporarilyUnavailable

    var message: String? {
        switch self {
        case .available, .needsPermission: return nil
        case .denied: return MTEngineError.captionsNotAuthorized.errorDescription
        case .notSupported(let language): return MTEngineError.captionsNotSupported(language).errorDescription
        case .temporarilyUnavailable: return MTEngineError.captionsUnavailableNow.errorDescription
        }
    }
}

/// One caption line in timeline seconds.
struct CaptionLine: Equatable {
    var text: String
    var start: Double
    var end: Double
}

/// A recognized word with timing (timeline seconds).
struct TimedWord: Equatable {
    var text: String
    var start: Double
    var duration: Double
    var end: Double { start + duration }
}

/// On-device speech captions (SFSpeechRecognizer with requiresOnDeviceRecognition). Nothing is uploaded.
enum CaptionGenerator {
    static let maxWordsPerLine = 6
    static let maxLineDuration = 2.5
    /// A pause longer than this starts a new line.
    static let pauseBreak = 0.6

    /// The availability decision (pure, unit tested).
    static func availability(status: SFSpeechRecognizerAuthorizationStatus, recognizerExists: Bool, supportsOnDevice: Bool,
                             isAvailable: Bool, language: String) -> CaptionAvailability {
        switch status {
        case .denied, .restricted: return .denied
        case .notDetermined: return recognizerExists && supportsOnDevice ? .needsPermission : .notSupported(language: language)
        case .authorized: break
        @unknown default: return .denied
        }
        guard recognizerExists, supportsOnDevice else { return .notSupported(language: language) }
        return isAvailable ? .available : .temporarilyUnavailable
    }

    static func languageName(_ locale: Locale) -> String {
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }

    static func currentAvailability(locale: Locale = .current) -> CaptionAvailability {
        let recognizer = SFSpeechRecognizer(locale: locale)
        return availability(status: SFSpeechRecognizer.authorizationStatus(), recognizerExists: recognizer != nil,
                            supportsOnDevice: recognizer?.supportsOnDeviceRecognition ?? false,
                            isAvailable: recognizer?.isAvailable ?? false, language: languageName(locale))
    }

    static func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
    }

    /// Recognizes the project's sound and returns caption lines. Apply with `project.replaceCaptions(lines.map { ($0.text, $0.start, $0.end) })`.
    static func generate(project: Project, store: ProjectStore, locale: Locale = .current) async throws -> [CaptionLine] {
        switch currentAvailability(locale: locale) {
        case .available: break
        case .needsPermission:
            let status = await requestAuthorization()
            guard status == .authorized else { throw MTEngineError.captionsNotAuthorized }
            if case .notSupported(let l) = currentAvailability(locale: locale) { throw MTEngineError.captionsNotSupported(l) }
        case .denied: throw MTEngineError.captionsNotAuthorized
        case .notSupported(let language): throw MTEngineError.captionsNotSupported(language)
        case .temporarilyUnavailable: throw MTEngineError.captionsUnavailableNow
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw MTEngineError.captionsNotSupported(languageName(locale))
        }
        let audioURL = try await exportAudio(project: project, store: store)
        defer { try? FileManager.default.removeItem(at: audioURL) }
        try Task.checkCancellation()
        let seconds = (try? await AVURLAsset(url: audioURL).load(.duration).seconds) ?? 0
        let words = try await recognize(audioURL, recognizer: recognizer, stallTimeout: stallTimeout(forAudioSeconds: seconds))
        try Task.checkCancellation()
        let lines = makeLines(words: words)
        guard !lines.isEmpty else { throw MTEngineError.captionsNoSpeech }
        return lines
    }

    /// The timeline's mixed sound as a temporary .m4a (same volumes and fades as the preview).
    static func exportAudio(project: Project, store: ProjectStore) async throws -> URL {
        let built = try await CompositionBuilder.build(project, store: store, purpose: .preview)
        guard !built.composition.tracks(withMediaType: .audio).isEmpty else { throw MTEngineError.captionsNoSpeech }
        guard let session = AVAssetExportSession(asset: built.composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw MTEngineError.captionsFailed("The sound could not be prepared.")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("captions-\(UUID().uuidString).m4a")
        session.outputURL = url
        session.outputFileType = .m4a
        session.audioMix = built.audioMix
        session.timeRange = CMTimeRange(start: .zero, duration: .mt(built.duration))
        // Cancelling the caller (Cancel in the editor, or Close) stops the audio export too.
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously { cont.resume() }
            }
        } onCancel: {
            session.cancelExport()
        }
        guard session.status == .completed, !Task.isCancelled else {
            try? FileManager.default.removeItem(at: url)
            if Task.isCancelled || session.status == .cancelled { throw CancellationError() }
            throw MTEngineError.captionsFailed("The sound could not be prepared.")
        }
        return url
    }

    /// One result per recognition, and a cancel that works whether it arrives before or after the task exists.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        private var cancelled = false
        private var task: SFSpeechRecognitionTask?
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
        /// Stores the running task; cancels it at once when the caller was cancelled before it started.
        func set(_ t: SFSpeechRecognitionTask) {
            lock.lock()
            task = t
            let cancelNow = cancelled
            lock.unlock()
            if cancelNow { t.cancel() }
        }
        func cancel() {
            lock.lock()
            cancelled = true
            let t = task
            lock.unlock()
            t?.cancel()
        }
    }

    /// How long recognition may run without an answer before Montara gives up and says so: on-device recognition is
    /// faster than real time, so three times the sound's length (at least a minute) only trips when the speech service
    /// has stalled (seen when its model is still installing). Without it the panel would wait on "Making captions" forever.
    static func stallTimeout(forAudioSeconds seconds: Double) -> TimeInterval {
        let s = seconds.isFinite && seconds > 0 ? seconds : 0
        return max(60, s * 3)
    }

    static func recognize(_ url: URL, recognizer: SFSpeechRecognizer, stallTimeout: TimeInterval) async throws -> [TimedWord] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation
        let once = Once()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[TimedWord], Error>) in
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        guard once.claim() else { return }
                        let words = result.bestTranscription.segments.map {
                            TimedWord(text: $0.substring, start: $0.timestamp, duration: $0.duration)
                        }
                        cont.resume(returning: words)
                    } else if let error {
                        guard once.claim() else { return }
                        let ns = error as NSError
                        // 1110: no speech detected.
                        if ns.code == 1110 || ns.code == 203 { cont.resume(throwing: MTEngineError.captionsNoSpeech) } else {
                            cont.resume(throwing: MTEngineError.captionsFailed(ns.localizedDescription))
                        }
                    }
                }
                once.set(task)
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + stallTimeout) {
                    guard once.claim() else { return }
                    once.cancel()
                    cont.resume(throwing: MTEngineError.captionsUnavailableNow)
                }
            }
        } onCancel: {
            once.cancel()
        }
    }

    /// Groups words into lines of at most `maxWords` words and `maxDuration` seconds, breaking at pauses and after
    /// sentence punctuation.
    static func makeLines(words: [TimedWord], maxWords: Int = maxWordsPerLine, maxDuration: Double = maxLineDuration,
                          pause: Double = pauseBreak) -> [CaptionLine] {
        var lines: [CaptionLine] = []
        var current: [TimedWord] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            let text = current.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            if !text.isEmpty {
                let end = max(last.end, first.start + TimeMath.minimumDuration)
                lines.append(CaptionLine(text: text, start: TimeMath.quantize(first.start), end: TimeMath.quantize(end)))
            }
            current.removeAll()
        }
        for w in words where !w.text.trimmingCharacters(in: .whitespaces).isEmpty {
            if let first = current.first, let last = current.last {
                let tooLong = w.end - first.start > maxDuration
                let tooMany = current.count >= maxWords
                let paused = w.start - last.end > pause
                let sentence = last.text.last.map { ".!?".contains($0) } ?? false
                if tooLong || tooMany || paused || sentence { flush() }
            }
            current.append(w)
        }
        flush()
        // Lines never overlap.
        for i in lines.indices.dropLast() where lines[i].end > lines[i + 1].start {
            lines[i].end = lines[i + 1].start
        }
        return lines.filter { $0.end - $0.start >= TimeMath.minimumDuration }
    }
}
