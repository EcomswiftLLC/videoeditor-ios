import Foundation
import AVFoundation
import UIKit
import Photos

/// The export choices.
struct ExportSettings: Equatable, Codable {
    enum Resolution: Int, CaseIterable, Codable, Identifiable {
        case p720 = 720, p1080 = 1080, p2160 = 2160
        var id: Int { rawValue }
        var shortSide: Int { rawValue }
        var title: String {
            switch self {
            case .p720: return "720p"
            case .p1080: return "1080p"
            case .p2160: return "4K"
            }
        }
    }

    enum Codec: String, CaseIterable, Codable, Identifiable {
        case h264, hevc
        var id: String { rawValue }
        var title: String { self == .h264 ? "H.264" : "HEVC" }
        /// One line for the picker.
        var detail: String { self == .h264 ? "Plays everywhere" : "Smaller files, newer devices" }
    }

    static let frameRates = [24, 30, 60]

    var resolution: Resolution = .p1080
    var fps: Int = 30
    var codec: Codec = .h264

    /// Average video bitrate the system encoder lands near for these settings (bits per second). Estimates only.
    var estimatedVideoBitrate: Double {
        let base: Double
        switch resolution {
        case .p720: base = 6_000_000
        case .p1080: base = 12_000_000
        case .p2160: base = 40_000_000
        }
        let fpsFactor: Double = fps >= 50 ? 1.5 : (fps <= 24 ? 0.85 : 1)
        return base * fpsFactor * (codec == .hevc ? 0.6 : 1)
    }

    /// Approximate file size in bytes for `duration` seconds (video plus 128 kbps AAC audio).
    func estimatedBytes(duration: Double) -> Int64 {
        Int64(((estimatedVideoBitrate + 128_000) * max(0, duration)) / 8)
    }

    /// "About 24 MB".
    func estimatedSizeText(duration: Double) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowedUnits = [.useMB, .useGB]
        return "About " + f.string(fromByteCount: estimatedBytes(duration: duration))
    }
}

/// What this device can export.
enum ExportCapabilities {
    static var canUseHEVC: Bool {
        AVAssetExportSession.allExportPresets().contains(AVAssetExportPresetHEVCHighestQuality)
    }

    /// 4K is offered only when the device has the 4K presets.
    static var canExport4K: Bool {
        let presets = AVAssetExportSession.allExportPresets()
        return presets.contains(AVAssetExportPreset3840x2160) || presets.contains(AVAssetExportPresetHEVC3840x2160)
    }

    static var resolutions: [ExportSettings.Resolution] {
        canExport4K ? ExportSettings.Resolution.allCases : [.p720, .p1080]
    }

    static var codecs: [ExportSettings.Codec] { canUseHEVC ? [.h264, .hevc] : [.h264] }

    /// Which choice the person just made, so a conflicting one gives way to it.
    enum Keep { case resolution, fps, codec }

    /// Settings adjusted to what the device supports. An H.264 export at 4K comes out at 30 fps even when 60 is asked
    /// for (QA found the file at half the frame rate), so 4K at 60 fps is made in HEVC; when the person has just picked
    /// H.264, or the device has no HEVC, it stays H.264 at 30 fps instead.
    static func supported(_ s: ExportSettings, keep: Keep = .fps, hevc: Bool = canUseHEVC, uhd: Bool = canExport4K) -> ExportSettings {
        var r = s
        if r.resolution == .p2160 && !uhd { r.resolution = .p1080 }
        if r.codec == .hevc && !hevc { r.codec = .h264 }
        if !ExportSettings.frameRates.contains(r.fps) { r.fps = 30 }
        if r.resolution == .p2160 && r.fps > 30 && r.codec == .h264 {
            if keep == .codec || !hevc { r.fps = 30 } else { r.codec = .hevc }
        }
        return r
    }

    /// True when 4K at 60 fps has to be made in HEVC (shown under Format).
    static var fourK60NeedsHEVC: Bool { canExport4K && canUseHEVC }

    static var exportsFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return caches.appendingPathComponent("Exports", isDirectory: true)
    }

    /// Deletes finished exports older than a day and any partial file (called when an export starts).
    static func sweepExports(keep: URL? = nil) {
        let fm = FileManager.default
        let dir = exportsFolder
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for f in files where f != keep {
            let name = f.lastPathComponent
            let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            if name.hasPrefix(".partial") || name.contains(".sb-") || Date().timeIntervalSince(date) > 86_400 {
                try? fm.removeItem(at: f)
            }
        }
    }
}

/// Runs one AVAssetExportSession (usable from tests without the UI controller).
final class VideoExporter: @unchecked Sendable {
    private let lock = NSLock()
    private var session: AVAssetExportSession?
    private var cancelled = false

    var progress: Double {
        lock.lock(); defer { lock.unlock() }
        return Double(session?.progress ?? 0)
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let s = session
        lock.unlock()
        s?.cancelExport()
    }

    /// Exports `built` to an .mp4 at `url` (replaced if present). Throws a plain error; never leaves a partial file.
    func export(_ built: BuiltComposition, settings: ExportSettings, to url: URL) async throws {
        let preset = settings.codec == .hevc ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: built.composition, presetName: preset) else {
            throw MTEngineError.exportUnavailable("This device cannot export with these settings. Try H.264 at 1080p.")
        }
        session.videoComposition = built.videoComposition
        session.audioMix = built.audioMix
        session.audioTimePitchAlgorithm = .spectral
        session.outputFileType = session.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
        session.shouldOptimizeForNetworkUse = true
        session.outputURL = url
        session.timeRange = CMTimeRange(start: .zero, duration: .mt(built.duration))
        try? FileManager.default.removeItem(at: url)
        lock.lock()
        if cancelled { lock.unlock(); throw MTEngineError.exportCancelled }
        self.session = session
        lock.unlock()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        switch session.status {
        case .completed:
            guard FileManager.default.fileExists(atPath: url.path) else { throw MTEngineError.exportFailed("The file was not written.") }
        case .cancelled:
            Self.removePartial(url)
            throw MTEngineError.exportCancelled
        default:
            Self.removePartial(url)
            let detail = session.error.map { MTEngineError.describe($0) } ?? "Try again."
            throw MTEngineError.exportFailed(detail)
        }
    }

    static func removePartial(_ url: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        let dir = url.deletingLastPathComponent()
        let prefix = url.lastPathComponent
        for name in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasPrefix(prefix) || name.hasPrefix("." + prefix) {
            try? fm.removeItem(at: dir.appendingPathComponent(name))
        }
    }
}

/// The export screen's engine: progress, cancel, background task, save to Photos, share URL.
@MainActor
final class ExportController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case preparing
        case exporting
        case finished(URL)
        case failed(String)
        case cancelled
    }

    @Published var settings: ExportSettings {
        didSet { if settings != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.settingsKey) } }
    }
    @Published private(set) var phase: Phase = .idle
    /// 0...1.
    @Published private(set) var progress: Double = 0

    static let settingsKey = "mt.export.settings"

    private var exporter: VideoExporter?
    private var timer: Timer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var stoppedInBackground = false
    private var task: Task<Void, Never>?
    private var backgroundObserver: NSObjectProtocol?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey), let s = try? JSONDecoder().decode(ExportSettings.self, from: data) {
            settings = ExportCapabilities.supported(s)
        } else {
            settings = ExportCapabilities.supported(ExportSettings())
        }
        // iOS does not let apps use the GPU in the background, so an export cannot continue there: stop it
        // cleanly the moment the app leaves the screen and say why.
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopForBackground() }
        }
    }

    var isRunning: Bool { phase == .preparing || phase == .exporting }

    func choose(resolution: ExportSettings.Resolution) {
        var s = settings; s.resolution = resolution
        settings = ExportCapabilities.supported(s, keep: .resolution)
    }

    func choose(fps: Int) {
        var s = settings; s.fps = fps
        settings = ExportCapabilities.supported(s, keep: .fps)
    }

    func choose(codec: ExportSettings.Codec) {
        var s = settings; s.codec = codec
        settings = ExportCapabilities.supported(s, keep: .codec)
    }
    var canUseHEVC: Bool { ExportCapabilities.canUseHEVC }
    var availableResolutions: [ExportSettings.Resolution] { ExportCapabilities.resolutions }
    var availableCodecs: [ExportSettings.Codec] { ExportCapabilities.codecs }

    func estimatedSizeText(for project: Project) -> String { settings.estimatedSizeText(duration: project.duration) }

    /// Starts exporting. Progress, completion and errors arrive through `phase` and `progress`.
    func start(project: Project, store: ProjectStore) {
        guard !isRunning else { return }
        let s = ExportCapabilities.supported(settings)
        phase = .preparing
        progress = 0
        stoppedInBackground = false
        ExportCapabilities.sweepExports()
        beginBackgroundTask()
        let exporter = VideoExporter()
        self.exporter = exporter
        task = Task { [weak self] in
            let folder = ExportCapabilities.exportsFolder
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let partial = folder.appendingPathComponent(".partial-\(UUID().uuidString).mp4")
            do {
                let built = try await CompositionBuilder.build(project, store: store, purpose: .export(s))
                guard let self else { return }
                if Task.isCancelled { throw MTEngineError.exportCancelled }
                self.phase = .exporting
                self.startPolling()
                try await exporter.export(built, settings: s, to: partial)
                let final = folder.appendingPathComponent(Self.fileName(for: project.name))
                try? FileManager.default.removeItem(at: final)
                try FileManager.default.moveItem(at: partial, to: final)
                self.finish(.finished(final))
            } catch {
                VideoExporter.removePartial(partial)
                guard let self else { return }
                if self.stoppedInBackground {
                    self.finish(.failed(MTEngineError.exportStoppedInBackground.errorDescription ?? ""))
                } else if case MTEngineError.exportCancelled = error {
                    self.finish(.cancelled)
                } else {
                    self.finish(.failed(MTEngineError.describe(error)))
                }
            }
        }
    }

    func cancel() {
        exporter?.cancel()
        task?.cancel()
    }

    /// Back to the settings form.
    func reset() {
        guard !isRunning else { return }
        phase = .idle
        progress = 0
    }

    deinit {
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
    }

    private func stopForBackground() {
        guard isRunning else { return }
        stoppedInBackground = true
        exporter?.cancel()
        task?.cancel()
    }

    private func finish(_ result: Phase) {
        timer?.invalidate()
        timer = nil
        if case .finished = result { progress = 1 }
        phase = result
        exporter = nil
        task = nil
        // Idempotent; the gate never depends on the view seeing every phase change.
        RewardedGate.shared.exportEnded()
        endBackgroundTask()
    }

    private func startPolling() {
        timer?.invalidate()
        let t = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let e = self.exporter else { return }
                self.progress = max(self.progress, min(0.99, e.progress))
            }
        }
        // .common so progress keeps moving while the person scrolls or touches the screen.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func beginBackgroundTask() {
        endBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Montara export") { [weak self] in
            // Runs on the main thread. End the task before returning, or iOS may end the app.
            MainActor.assumeIsolated {
                guard let self else { return }
                self.stoppedInBackground = true
                self.exporter?.cancel()
                self.endBackgroundTask()
            }
        }
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    static func fileName(for projectName: String, date: Date = Date()) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let cleaned = String(projectName.unicodeScalars.filter { allowed.contains($0) }).trimmingCharacters(in: .whitespaces)
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let base = cleaned.isEmpty ? "Montara" : String(cleaned.prefix(40))
        return "\(base) \(f.string(from: date)).mp4"
    }

    // MARK: Photos

    /// Saves a video to the photo library (add-only permission). Throws a plain error when not allowed.
    static func saveToPhotos(_ url: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw MTEngineError.photosAccessDenied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
        } catch {
            throw MTEngineError.photosSaveFailed
        }
    }
}
