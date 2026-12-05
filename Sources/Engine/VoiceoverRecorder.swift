import Foundation
import AVFoundation

/// Records a voiceover (AAC .m4a) straight into the project's media folder, with a level meter.
@MainActor
final class VoiceoverRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    /// 0...1 for a meter.
    @Published private(set) var level: Float = 0
    /// Seconds recorded so far.
    @Published private(set) var elapsed: Double = 0

    private var recorder: AVAudioRecorder?
    private var meterTimer: Timer?
    private var fileURL: URL?
    private var fileName: String?

    init() {}

    /// Asks for the microphone. True when allowed.
    static func requestPermission() async -> Bool {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return true
            case .denied: return false
            default: return await AVAudioApplication.requestRecordPermission()
            }
        }
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted: return true
        case .denied: return false
        default:
            return await withCheckedContinuation { continuation in
                session.requestRecordPermission { continuation.resume(returning: $0) }
            }
        }
    }

    static var permissionDenied: Bool {
        if #available(iOS 17.0, *) { return AVAudioApplication.shared.recordPermission == .denied }
        return AVAudioSession.sharedInstance().recordPermission == .denied
    }

    /// Starts recording into `projectID`'s media folder.
    func start(projectID: UUID, store: ProjectStore) async throws {
        guard !isRecording else { return }
        guard await Self.requestPermission() else { throw MTEngineError.microphoneDenied }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            throw MTEngineError.recordingFailed("The microphone could not be started.")
        }
        try store.prepare(projectID)
        let name = store.uniqueMediaFileName(projectID, ext: "m4a")
        let url = store.mediaFolder(projectID).appendingPathComponent(name)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            AVEncoderBitRateKey: 128_000,
        ]
        let rec: AVAudioRecorder
        do {
            rec = try AVAudioRecorder(url: url, settings: settings)
        } catch {
            throw MTEngineError.recordingFailed("The recording file could not be created.")
        }
        rec.isMeteringEnabled = true
        guard rec.prepareToRecord(), rec.record() else { throw MTEngineError.recordingFailed("The microphone is busy. Try again.") }
        recorder = rec
        fileURL = url
        fileName = name
        isRecording = true
        AudioSessionManager.recordingStarted()
        elapsed = 0
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard let recorder, recorder.isRecording else { return }
        recorder.updateMeters()
        let db = recorder.averagePower(forChannel: 0)
        // -50 dB ... 0 dB to 0...1.
        level = max(0, min(1, (db + 50) / 50))
        elapsed = recorder.currentTime
    }

    /// Stops and returns the new audio media (add to `project.media`, then `project.addAudio(asset, role: .voiceover, at:)`).
    /// `displayName` e.g. "Voiceover 2".
    func stop(displayName: String) async throws -> MediaAsset {
        guard let recorder, let url = fileURL, let name = fileName else { throw MTEngineError.recordingFailed("Nothing was recorded.") }
        recorder.stop()
        cleanup()
        AudioSessionManager.activatePlayback()
        do {
            var asset = try await MediaImporter.probe(url, kind: .audio, displayName: displayName)
            asset.fileName = name
            return asset
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw MTEngineError.recordingFailed("The recording was too short.")
        }
    }

    /// Stops and deletes the recording.
    func cancel() {
        recorder?.stop()
        if let url = fileURL { try? FileManager.default.removeItem(at: url) }
        cleanup()
        AudioSessionManager.activatePlayback()
    }

    private func cleanup() {
        if isRecording { AudioSessionManager.recordingEnded() }
        meterTimer?.invalidate()
        meterTimer = nil
        recorder = nil
        fileURL = nil
        fileName = nil
        isRecording = false
        level = 0
    }
}
