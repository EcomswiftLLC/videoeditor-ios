import Foundation
import AVFoundation
import SwiftUI
import UIKit

/// The editor preview: an AVPlayer on the project's composition, rebuilt when the project changes.
@MainActor
final class PlaybackController: ObservableObject {
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPlaying = false
    /// True while the first composition is being prepared.
    @Published private(set) var isPreparing = false
    /// A plain message when the preview could not be built.
    @Published private(set) var errorMessage: String?
    /// Names of media files that are missing or unreadable (shown as black / silent).
    @Published private(set) var missingMedia: [String] = []

    let player = AVPlayer()
    let store: ProjectStore

    private var project: Project?
    private var built: BuiltComposition?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var rebuildTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?
    private var generation = 0
    // Seek coalescing: one seek in flight, the latest target remembered.
    private var seekInFlight = false
    private var pendingSeek: (time: Double, precise: Bool)?

    /// Seconds to wait after the last change before rebuilding the tracks.
    static let rebuildDelay: UInt64 = 150_000_000

    init(store: ProjectStore) {
        self.store = store
        player.actionAtItemEnd = .pause
        player.automaticallyWaitsToMinimizeStalling = false
        let interval = CMTime(value: 1, timescale: 30)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, !self.seekInFlight else { return }
                let t = time.seconds
                if t.isFinite { self.currentTime = min(max(0, t), self.duration) }
                self.isPlaying = self.player.rate != 0
            }
        }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    // MARK: Project

    /// Call with every new project value. Structural changes rebuild the tracks after a short debounce (keeping the
    /// time); visual-only changes swap the video composition and redraw the current frame immediately.
    func update(project: Project) {
        let previous = self.project
        self.project = project
        guard previous != project || built == nil else { return }
        if let built, let fresh = CompositionBuilder.refreshed(built, project: project, store: store, purpose: .preview) {
            // The project is back on the built structure (for example Undo right after a delete): a rebuild that is
            // still waiting or running is for an older edit and must not replace this one.
            cancelPendingRebuild()
            apply(fresh, rebuild: false)
            return
        }
        debounceTask?.cancel()
        let first = built == nil
        debounceTask = Task { [weak self] in
            if !first { try? await Task.sleep(nanoseconds: Self.rebuildDelay) }
            guard !Task.isCancelled else { return }
            self?.rebuild()
        }
    }

    /// Re-renders the current frame after a visual-only change (same as `update` for such a change).
    func refreshFrame() {
        guard let project, let built, let item = player.currentItem else { return }
        if let fresh = CompositionBuilder.refreshed(built, project: project, store: store, purpose: .preview) {
            cancelPendingRebuild()
            self.built = fresh
            item.videoComposition = fresh.videoComposition
            item.audioMix = fresh.audioMix
        }
        redrawCurrentFrame()
    }

    /// Drops a debounced or running rebuild (its result would be older than the current project).
    private func cancelPendingRebuild() {
        debounceTask?.cancel()
        debounceTask = nil
        rebuildTask?.cancel()
        rebuildTask = nil
        generation += 1
        if built != nil { isPreparing = false }
    }

    private func rebuild() {
        guard let project else { return }
        generation += 1
        let gen = generation
        rebuildTask?.cancel()
        if built == nil { isPreparing = true }
        let store = self.store
        rebuildTask = Task { [weak self] in
            do {
                let result = try await CompositionBuilder.build(project, store: store, purpose: .preview)
                guard let self, gen == self.generation, !Task.isCancelled else { return }
                self.apply(result, rebuild: true)
            } catch {
                guard let self, gen == self.generation else { return }
                self.isPreparing = false
                if case MTEngineError.emptyProject = error {
                    self.clear()
                } else {
                    self.errorMessage = MTEngineError.describe(error)
                }
            }
        }
    }

    private func apply(_ result: BuiltComposition, rebuild: Bool) {
        errorMessage = nil
        missingMedia = result.missingMedia
        duration = result.duration
        built = result
        if rebuild {
            let wasPlaying = isPlaying
            let keep = min(currentTime, max(0, result.duration - 0.001))
            let item = result.makePlayerItem()
            player.replaceCurrentItem(with: item)
            observeEnd(of: item)
            isPreparing = false
            seek(to: keep, precise: true)
            if wasPlaying { player.play() }
        } else if let item = player.currentItem {
            item.videoComposition = result.videoComposition
            item.audioMix = result.audioMix
            if !isPlaying { redrawCurrentFrame() }
        }
    }

    private func clear() {
        player.replaceCurrentItem(with: nil)
        built = nil
        duration = 0
        currentTime = 0
        isPlaying = false
    }

    private func observeEnd(of item: AVPlayerItem) {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = false
                self.currentTime = self.duration
            }
        }
    }

    // MARK: Transport

    func play() {
        guard player.currentItem != nil else { return }
        // At the end, play from the start (loop is off; this is a fresh play).
        if currentTime >= duration - 0.05 { seek(to: 0, precise: true) }
        AudioSessionManager.activatePlayback()
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func toggle() { isPlaying ? pause() : play() }

    /// Seeks with coalescing: while a seek is in flight only the latest target is kept. Use precise: false while
    /// scrubbing fast and precise: true when the finger lifts.
    func seek(to time: Double, precise: Bool = true) {
        let t = time.clamped(0, max(0, duration))
        currentTime = t
        if seekInFlight {
            pendingSeek = (t, precise)
            return
        }
        performSeek(t, precise: precise)
    }

    private func performSeek(_ t: Double, precise: Bool) {
        guard let item = player.currentItem else { return }
        seekInFlight = true
        let tolerance = precise ? CMTime.zero : CMTime(value: 1, timescale: 10)
        item.seek(to: .mt(t), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.seekInFlight = false
                if let next = self.pendingSeek {
                    self.pendingSeek = nil
                    self.performSeek(next.time, precise: next.precise)
                }
            }
        }
    }

    /// One frame forward (+1) or back (-1) at the project frame rate.
    func step(by frames: Int) {
        pause()
        let fps = Double(built?.frameRate ?? 30)
        let frame = 1 / fps
        let snapped = (currentTime / frame).rounded() * frame
        seek(to: snapped + Double(frames) * frame, precise: true)
    }

    private func redrawCurrentFrame() {
        guard !seekInFlight else { return }
        performSeek(currentTime, precise: true)
    }
}

/// The preview picture. Place it anywhere; it letterboxes (resizeAspect).
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let v = PlayerLayerView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        v.backgroundColor = .clear
        v.isAccessibilityElement = true
        v.accessibilityLabel = "Video preview"
        return v
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer {
        // layerClass guarantees the type.
        layer as! AVPlayerLayer // swiftlint:disable:this force_cast
    }
}
