import Foundation
import AVFoundation
import CoreGraphics

/// What a composition is for: the editor preview (canvas short side 720, project frame rate) or an export.
enum CompositionPurpose {
    case preview
    case export(ExportSettings)
}

/// Which composition track each item landed on, so visual-only changes can swap the video composition and audio
/// mix on the existing player item without rebuilding the tracks.
struct TrackLayout {
    var mainVideo: [UUID: CMPersistentTrackID] = [:]
    var overlayVideo: [UUID: CMPersistentTrackID] = [:]
    var mainAudio: [UUID: CMPersistentTrackID] = [:]
    var overlayAudio: [UUID: CMPersistentTrackID] = [:]
    var audioLane: [UUID: CMPersistentTrackID] = [:]
    /// Source track orientation per playback media id.
    var sourceInfo: [UUID: (transform: CGAffineTransform, natural: CGSize)] = [:]
    /// (track, start, end) for every stretch of a video track that has frames.
    var coverage: [(track: CMPersistentTrackID, start: Double, end: Double)] = []
    var pitchPreserved: [CMPersistentTrackID: Bool] = [:]
}

/// A built composition: everything AVPlayer or AVAssetExportSession needs.
struct BuiltComposition {
    let composition: AVComposition
    let videoComposition: AVVideoComposition
    let audioMix: AVAudioMix?
    /// Project duration in seconds.
    let duration: Double
    let renderSize: CGSize
    let frameRate: Int
    let plan: RenderPlan
    let layout: TrackLayout
    /// Fingerprint of everything that decides the tracks (see `CompositionBuilder.structureKey`).
    let structureKey: String
    /// Names of media files that were missing or unreadable (drawn as black / silent).
    let missingMedia: [String]

    func makePlayerItem() -> AVPlayerItem {
        let item = AVPlayerItem(asset: composition)
        item.videoComposition = videoComposition
        item.audioMix = audioMix
        item.audioTimePitchAlgorithm = .spectral
        item.seekingWaitsForVideoCompositionRendering = true
        return item
    }
}

/// Project -> AVMutableComposition + custom-compositor video composition + audio mix.
enum CompositionBuilder {
    static let previewShortSide = 720

    static func renderSize(for project: Project, purpose: CompositionPurpose) -> CGSize {
        switch purpose {
        case .preview: return project.canvas.aspect.renderSize(shortSide: previewShortSide)
        case .export(let s): return project.canvas.aspect.renderSize(shortSide: s.resolution.shortSide)
        }
    }

    static func frameRate(for project: Project, purpose: CompositionPurpose) -> Int {
        switch purpose {
        case .preview: return [24, 25, 30, 60].contains(project.canvas.frameRate) ? project.canvas.frameRate : 30
        case .export(let s): return s.fps
        }
    }

    // MARK: Build

    static func build(_ project: Project, store: ProjectStore, purpose: CompositionPurpose) async throws -> BuiltComposition {
        let total = TimeMath.quantize(project.duration)
        guard total >= TimeMath.minimumDuration / 2 else { throw MTEngineError.emptyProject }
        let comp = AVMutableComposition()
        var layout = TrackLayout()
        var cursors: [CMPersistentTrackID: CMTime] = [:]
        var missing: [String] = []
        let loader = AssetLoader()
        let filler = try await BlackFiller.shared.track()

        guard let videoA = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let videoB = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MTEngineError.compositionFailed("No video tracks could be created.")
        }
        var audioA: AVMutableCompositionTrack?
        var audioB: AVMutableCompositionTrack?

        // Main track.
        let slots = Timeline.mainLayout(project.mainTrack)
        for (i, clip) in project.mainTrack.enumerated() {
            let slot = slots[i]
            let vTrack = i % 2 == 0 ? videoA : videoB
            var source: RenderSource = .none
            var placedVideo = false
            let playbackID = clip.isPhoto ? clip.mediaID : clip.playbackMediaID
            if let media = project.asset(playbackID) {
                let url = store.mediaURL(for: media, in: project.id)
                if clip.isPhoto || media.kind == .photo {
                    if FileManager.default.fileExists(atPath: url.path) { source = .photo(url) } else { missing.append(media.displayName) }
                } else if let info = await loader.info(url) {
                    let range = clip.playbackSourceRange(mediaDuration: media.duration)
                    if let video = info.video {
                        try insertSegments(clip: clip, sourceStart: range.start, from: video, limit: info.videoRange, into: vTrack,
                                           at: slot.start, duration: slot.duration, cursors: &cursors)
                        source = .track(vTrack.trackID, transform: info.transform, natural: info.natural)
                        layout.sourceInfo[playbackID] = (info.transform, info.natural)
                        placedVideo = true
                    }
                    let audible = !clip.audio.muted && clip.audio.volume > 0.0001
                    if audible, let audio = info.audio {
                        if i % 2 == 0, audioA == nil { audioA = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
                        if i % 2 == 1, audioB == nil { audioB = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) }
                        if let aTrack = i % 2 == 0 ? audioA : audioB {
                            try insertSegments(clip: clip, sourceStart: range.start, from: audio, limit: info.audioRange, into: aTrack,
                                               at: slot.start, duration: slot.duration, cursors: &cursors)
                            layout.mainAudio[clip.id] = aTrack.trackID
                            if !clip.speed.isNormal && !clip.speed.preservesPitch { layout.pitchPreserved[aTrack.trackID] = false }
                        }
                    }
                } else {
                    missing.append(media.displayName)
                }
            }
            if !placedVideo {
                // Photos, missing files: a scaled black clip keeps frames flowing; the compositor draws the photo.
                try insertFiller(filler, into: vTrack, at: slot.start, duration: slot.duration, cursors: &cursors)
            }
            layout.mainVideo[clip.id] = vTrack.trackID
            layout.coverage.append((vTrack.trackID, slot.start, slot.end))
        }
        // Frames after the main track (overlays or music running longer) and for projects without main clips.
        let mainEnd = slots.last?.end ?? 0
        if total - mainEnd > TimeMath.epsilon {
            try insertFiller(filler, into: videoA, at: mainEnd, duration: total - mainEnd, cursors: &cursors)
            layout.coverage.append((videoA.trackID, mainEnd, total))
        }

        // Overlay media (picture in picture): one video track each.
        for item in project.overlays {
            guard case .media(let clip) = item.content else { continue }
            let playbackID = clip.isPhoto ? clip.mediaID : clip.playbackMediaID
            guard let media = project.asset(playbackID) else { continue }
            let url = store.mediaURL(for: media, in: project.id)
            if clip.isPhoto || media.kind == .photo { continue }
            guard let info = await loader.info(url) else { missing.append(media.displayName); continue }
            let range = clip.playbackSourceRange(mediaDuration: media.duration)
            let duration = TimeMath.quantize(clip.timelineDuration)
            if let video = info.video, let track = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try insertSegments(clip: clip, sourceStart: range.start, from: video, limit: info.videoRange, into: track,
                                   at: item.start, duration: duration, cursors: &cursors)
                layout.overlayVideo[item.id] = track.trackID
                layout.sourceInfo[playbackID] = (info.transform, info.natural)
                layout.coverage.append((track.trackID, item.start, item.start + duration))
            }
            if !clip.audio.muted, clip.audio.volume > 0.0001, let audio = info.audio,
               let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try insertSegments(clip: clip, sourceStart: range.start, from: audio, limit: info.audioRange, into: track,
                                   at: item.start, duration: duration, cursors: &cursors)
                layout.overlayAudio[item.id] = track.trackID
                if !clip.speed.isNormal && !clip.speed.preservesPitch { layout.pitchPreserved[track.trackID] = false }
            }
        }

        // Music, sounds, voiceovers, extracted audio: one track per lane (clips on a lane never overlap).
        var laneTracks: [Int: [AVMutableCompositionTrack]] = [:]
        for a in project.audio.sorted(by: { ($0.lane, $0.start) < ($1.lane, $1.start) }) where !a.muted && a.volume > 0.0001 {
            guard let media = project.asset(a.mediaID) else { continue }
            let url = store.mediaURL(for: media, in: project.id)
            guard let info = await loader.info(url), let audio = info.audio else { missing.append(media.displayName); continue }
            // Clips on a lane never overlap; if one ever does, it gets its own track instead of pushing the other.
            let at = CMTime.mt(a.start)
            let track: AVMutableCompositionTrack
            if let t = laneTracks[a.lane]?.first(where: { (cursors[$0.trackID] ?? .zero) <= at }) {
                track = t
            } else if let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                laneTracks[a.lane, default: []].append(t)
                track = t
            } else { continue }
            var plain = Clip(mediaID: a.mediaID, sourceStart: a.sourceStart, sourceDuration: a.sourceDuration)
            plain.speed = SpeedSetting()
            try insertSegments(clip: plain, sourceStart: a.sourceStart, from: audio, limit: info.audioRange, into: track,
                               at: a.start, duration: TimeMath.quantize(a.sourceDuration), cursors: &cursors)
            layout.audioLane[a.id] = track.trackID
        }

        // Remove tracks that stayed empty (an empty video B for single-clip projects confuses nothing, but keeps it tidy).
        for track in comp.tracks where track.segments.isEmpty {
            comp.removeTrack(track)
        }

        let size = renderSize(for: project, purpose: purpose)
        let fps = frameRate(for: project, purpose: purpose)
        var isPreview = false
        if case .preview = purpose { isPreview = true }
        let plan = makePlan(project, store: store, layout: layout, renderSize: size, fps: fps, preview: isPreview)
        let video = makeVideoComposition(plan: plan, layout: layout, total: total, compositionDuration: comp.duration, renderSize: size, fps: fps)
        let mix = makeAudioMix(project, layout: layout, tracks: comp.tracks(withMediaType: .audio).map(\.trackID))
        return BuiltComposition(composition: comp, videoComposition: video, audioMix: mix, duration: total, renderSize: size,
                                frameRate: fps, plan: plan, layout: layout, structureKey: structureKey(project), missingMedia: missing)
    }

    /// New video composition and audio mix for an existing build, after a change that kept the structure
    /// (colour, transforms, text, stickers, volumes, fades, transition kind). Returns nil when the tracks must be rebuilt.
    static func refreshed(_ built: BuiltComposition, project: Project, store: ProjectStore, purpose: CompositionPurpose) -> BuiltComposition? {
        guard structureKey(project) == built.structureKey else { return nil }
        let total = TimeMath.quantize(project.duration)
        let size = renderSize(for: project, purpose: purpose)
        let fps = frameRate(for: project, purpose: purpose)
        var isPreview = false
        if case .preview = purpose { isPreview = true }
        var layout = built.layout
        // Overlay text/sticker timing is part of the plan only; coverage is unchanged by them.
        layout.coverage = built.layout.coverage
        let plan = makePlan(project, store: store, layout: layout, renderSize: size, fps: fps, preview: isPreview)
        let video = makeVideoComposition(plan: plan, layout: layout, total: total, compositionDuration: built.composition.duration,
                                         renderSize: size, fps: fps)
        let mix = makeAudioMix(project, layout: layout, tracks: built.composition.tracks(withMediaType: .audio).map(\.trackID))
        return BuiltComposition(composition: built.composition, videoComposition: video, audioMix: mix, duration: total, renderSize: size,
                                frameRate: fps, plan: plan, layout: layout, structureKey: built.structureKey, missingMedia: built.missingMedia)
    }

    // MARK: Track insertion

    /// Inserts a clip's source (split into speed segments, each scaled to its timeline length) at `start`.
    static func insertSegments(clip: Clip, sourceStart: Double, from source: AVAssetTrack, limit: CMTimeRange,
                               into track: AVMutableCompositionTrack, at start: Double, duration: Double,
                               cursors: inout [CMPersistentTrackID: CMTime]) throws {
        let segments = clip.speed.segments(forSource: clip.sourceDuration)
        var timelineAccumulated = 0.0
        var previousEnd = TimeMath.quantize(start)
        let clipEnd = TimeMath.quantize(start + duration)
        for (k, seg) in segments.enumerated() {
            timelineAccumulated += seg.length / seg.rate
            let segEnd = k == segments.count - 1 ? clipEnd : min(clipEnd, TimeMath.quantize(start + timelineAccumulated))
            let at = CMTime.mt(previousEnd)
            let target = CMTime.mt(segEnd) - at
            previousEnd = segEnd
            guard target > .zero else { continue }
            let requested = CMTimeRange.mt(start: sourceStart + seg.offset, duration: seg.length)
            var range = requested
            if limit.duration > .zero { range = requested.intersection(limit) }
            guard range.duration > CMTime(value: 1, timescale: 600) else { continue }
            var insertAt = at
            var insertTarget = target
            let late = (range.start - requested.start).seconds
            let short = (requested.duration - range.duration).seconds
            // Differences under 50 ms (encoder priming, a last frame's duration) are absorbed by the scale as before,
            // so the picture never blinks to black at a cut.
            if late > 0.05 || short > 0.05 {
                // The source track starts late or ends early: keep the media where it belongs in time and leave a
                // gap for the missing part, instead of stretching or shifting it.
                let s = (insertAt.seconds + late / seg.rate)
                let e = min(segEnd, s + range.duration.seconds / seg.rate)
                insertAt = CMTime.mt(s)
                insertTarget = CMTime.mt(e) - insertAt
                guard insertTarget > .zero else { continue }
            }
            padTrack(track, to: insertAt, cursors: &cursors)
            do {
                try track.insertTimeRange(range, of: source, at: insertAt)
            } catch {
                throw MTEngineError.compositionFailed("A clip could not be added to the timeline.")
            }
            if range.duration != insertTarget {
                track.scaleTimeRange(CMTimeRange(start: insertAt, duration: range.duration), toDuration: insertTarget)
            }
            cursors[track.trackID] = insertAt + insertTarget
        }
    }

    static func insertFiller(_ filler: (track: AVAssetTrack, range: CMTimeRange), into track: AVMutableCompositionTrack,
                             at start: Double, duration: Double, cursors: inout [CMPersistentTrackID: CMTime]) throws {
        let at = CMTime.mt(start)
        let target = CMTime.mt(start + duration) - at
        guard target > .zero else { return }
        padTrack(track, to: at, cursors: &cursors)
        do {
            try track.insertTimeRange(filler.range, of: filler.track, at: at)
        } catch {
            throw MTEngineError.compositionFailed("The background frames could not be prepared.")
        }
        if filler.range.duration != target {
            track.scaleTimeRange(CMTimeRange(start: at, duration: filler.range.duration), toDuration: target)
        }
        cursors[track.trackID] = at + target
    }

    /// Adds an empty edit so the next insert lands exactly at `time`.
    private static func padTrack(_ track: AVMutableCompositionTrack, to time: CMTime, cursors: inout [CMPersistentTrackID: CMTime]) {
        let end = cursors[track.trackID] ?? .zero
        if time > end {
            track.insertEmptyTimeRange(CMTimeRange(start: end, end: time))
            cursors[track.trackID] = time
        }
    }

    // MARK: Render plan

    static func makePlan(_ project: Project, store: ProjectStore, layout: TrackLayout, renderSize: CGSize, fps: Int, preview: Bool) -> RenderPlan {
        let slots = Timeline.mainLayout(project.mainTrack)
        var mains: [RenderMain] = []
        for (i, clip) in project.mainTrack.enumerated() {
            let slot = slots[i]
            let source = resolveSource(clip, project: project, store: store, trackID: layout.mainVideo[clip.id], layout: layout)
            let lutURL = project.lut(clip.visual.lutID).map { store.lutURL(for: $0, in: project.id) }
            mains.append(RenderMain(clipID: clip.id, start: slot.start, end: slot.end, overlapIn: slot.overlapIn,
                                    transition: i == 0 ? nil : clip.transitionIn, source: source, visual: clip.visual,
                                    lutURL: lutURL, placement: clip.placement))
        }
        var overlays: [RenderOverlay] = []
        for item in project.overlays {
            let content: RenderOverlay.Content
            switch item.content {
            case .media(let clip):
                let source = resolveSource(clip, project: project, store: store, trackID: layout.overlayVideo[item.id], layout: layout)
                let lutURL = project.lut(clip.visual.lutID).map { store.lutURL(for: $0, in: project.id) }
                content = .media(source, clip.visual, lutURL: lutURL)
            case .text(let t):
                content = .text(t)
            case .sticker(let s):
                content = .sticker(s)
            }
            overlays.append(RenderOverlay(id: item.id, lane: item.lane, start: item.start, end: item.end, content: content,
                                          placement: item.placement, animationIn: item.animationIn, animationOut: item.animationOut,
                                          animationDuration: item.animationDuration))
        }
        return RenderPlan(renderSize: renderSize, background: project.canvas.background, mains: mains, overlays: overlays,
                          frameRate: fps, isPreview: preview)
    }

    private static func resolveSource(_ clip: Clip, project: Project, store: ProjectStore, trackID: CMPersistentTrackID?, layout: TrackLayout) -> RenderSource {
        let playbackID = clip.isPhoto ? clip.mediaID : clip.playbackMediaID
        guard let media = project.asset(playbackID) else { return .none }
        if clip.isPhoto || media.kind == .photo { return .photo(store.mediaURL(for: media, in: project.id)) }
        guard let trackID, let info = layout.sourceInfo[playbackID] else { return .none }
        return .track(trackID, transform: info.transform, natural: info.natural)
    }

    static func makeVideoComposition(plan: RenderPlan, layout: TrackLayout, total: Double, compositionDuration: CMTime,
                                     renderSize: CGSize, fps: Int) -> AVVideoComposition {
        var bounds: Set<Double> = [0, total]
        for m in plan.mains { bounds.insert(TimeMath.quantize(m.start)); bounds.insert(TimeMath.quantize(m.end)) }
        for o in plan.overlays { bounds.insert(TimeMath.quantize(o.start)); bounds.insert(TimeMath.quantize(o.end)) }
        for c in layout.coverage { bounds.insert(TimeMath.quantize(c.start)); bounds.insert(TimeMath.quantize(c.end)) }
        let points = bounds.filter { $0 >= 0 && $0 <= total }.sorted()
        let finalEnd = max(CMTime.mt(total), compositionDuration)
        var instructions: [MTInstruction] = []
        for (i, a) in points.enumerated() where i < points.count - 1 {
            let b = points[i + 1]
            let start = CMTime.mt(a)
            let end = i == points.count - 2 ? finalEnd : CMTime.mt(b)
            guard end > start else { continue }
            var ids: [CMPersistentTrackID] = []
            for c in layout.coverage where c.start < b - TimeMath.epsilon / 2 && c.end > a + TimeMath.epsilon / 2 && !ids.contains(c.track) {
                ids.append(c.track)
            }
            instructions.append(MTInstruction(timeRange: CMTimeRange(start: start, end: end), trackIDs: ids, plan: plan))
        }
        if instructions.isEmpty {
            instructions.append(MTInstruction(timeRange: CMTimeRange(start: .zero, end: finalEnd), trackIDs: [], plan: plan))
        }
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = MTCompositor.self
        vc.renderSize = renderSize
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        vc.instructions = instructions
        vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return vc
    }

    // MARK: Audio mix

    static func makeAudioMix(_ project: Project, layout: TrackLayout, tracks: [CMPersistentTrackID]) -> AVAudioMix? {
        guard !tracks.isEmpty else { return nil }
        var params: [CMPersistentTrackID: AVMutableAudioMixInputParameters] = [:]
        func p(_ id: CMPersistentTrackID) -> AVMutableAudioMixInputParameters {
            if let x = params[id] { return x }
            let x = AVMutableAudioMixInputParameters()
            x.trackID = id
            x.audioTimePitchAlgorithm = layout.pitchPreserved[id] == false ? .varispeed : .spectral
            params[id] = x
            return x
        }
        let slots = Timeline.mainLayout(project.mainTrack)
        for (i, clip) in project.mainTrack.enumerated() {
            guard let id = layout.mainAudio[clip.id], tracks.contains(id) else { continue }
            addEnvelope(p(id), start: slots[i].start, duration: slots[i].duration, volume: clip.audio.volume, muted: clip.audio.muted,
                        fadeIn: clip.audio.fadeIn, fadeOut: clip.audio.fadeOut, keyframes: clip.audio.keyframes)
        }
        for item in project.overlays {
            guard let clip = item.clip, let id = layout.overlayAudio[item.id], tracks.contains(id) else { continue }
            addEnvelope(p(id), start: item.start, duration: item.duration, volume: clip.audio.volume, muted: clip.audio.muted,
                        fadeIn: clip.audio.fadeIn, fadeOut: clip.audio.fadeOut, keyframes: clip.audio.keyframes)
        }
        for a in project.audio {
            guard let id = layout.audioLane[a.id], tracks.contains(id) else { continue }
            addEnvelope(p(id), start: a.start, duration: a.duration, volume: a.volume, muted: a.muted,
                        fadeIn: a.fadeIn, fadeOut: a.fadeOut, keyframes: a.keyframes)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params.keys.sorted().compactMap { params[$0] }
        return mix
    }

    /// Volume ramps that follow fades and keyframes (sampled every 0.1 s inside eased stretches).
    static func addEnvelope(_ params: AVMutableAudioMixInputParameters, start: Double, duration: Double, volume: Double, muted: Bool,
                            fadeIn: Double, fadeOut: Double, keyframes: [VolumeKeyframe]) {
        func level(_ t: Double) -> Float {
            Float(VolumeEnvelope.level(at: t, duration: duration, volume: volume, muted: muted, fadeIn: fadeIn, fadeOut: fadeOut, keyframes: keyframes))
        }
        let times = VolumeEnvelope.sampleTimes(duration: duration, fadeIn: fadeIn, fadeOut: fadeOut, keyframes: keyframes)
        guard times.count >= 2 else {
            params.setVolume(level(0), at: .mt(start))
            return
        }
        for j in 0..<(times.count - 1) {
            let t0 = times[j], t1 = times[j + 1]
            let range = CMTimeRange(start: .mt(start + t0), end: .mt(start + t1))
            guard range.duration > .zero else { continue }
            params.setVolumeRamp(fromStartVolume: level(t0), toEndVolume: level(t1), timeRange: range)
        }
    }

    // MARK: Structure

    /// Everything that decides which tracks exist and what they contain. Changes to anything else (colour, transforms,
    /// text, stickers, volume, fades, transition kind) only need `refreshed`.
    static func structureKey(_ p: Project) -> String {
        var parts: [String] = []
        let slots = Timeline.mainLayout(p.mainTrack)
        for (i, c) in p.mainTrack.enumerated() {
            parts.append("m\(c.id)|\(c.playbackMediaID)|\(c.sourceStart)|\(c.sourceDuration)|\(c.speed.rate)|\(c.speed.curve?.rates ?? [])|\(c.speed.preservesPitch)|\(c.reversed)|\(c.isPhoto)|\(c.audio.muted)|\(c.audio.volume > 0.0001)|\(slots[i].start)")
        }
        for o in p.overlays {
            if let c = o.clip {
                parts.append("o\(o.id)|\(c.playbackMediaID)|\(c.sourceStart)|\(c.sourceDuration)|\(c.speed.rate)|\(c.speed.curve?.rates ?? [])|\(c.speed.preservesPitch)|\(c.reversed)|\(c.isPhoto)|\(c.audio.muted)|\(c.audio.volume > 0.0001)|\(o.start)")
            }
        }
        for a in p.audio {
            parts.append("a\(a.id)|\(a.mediaID)|\(a.lane)|\(a.start)|\(a.sourceStart)|\(a.sourceDuration)|\(a.muted)|\(a.volume > 0.0001)")
        }
        parts.append("d\(TimeMath.quantize(p.duration))")
        return parts.joined(separator: ";")
    }
}

/// Loads each media file's tracks once per build.
final class AssetLoader {
    struct Info {
        let asset: AVURLAsset
        let video: AVAssetTrack?
        let audio: AVAssetTrack?
        let videoRange: CMTimeRange
        let audioRange: CMTimeRange
        let transform: CGAffineTransform
        let natural: CGSize
    }

    private var cache: [URL: Info?] = [:]

    func info(_ url: URL) async -> Info? {
        if let hit = cache[url] { return hit }
        let result = await load(url)
        cache[url] = result
        return result
    }

    private func load(_ url: URL) async -> Info? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let video = try? await asset.loadTracks(withMediaType: .video).first
        let audio = try? await asset.loadTracks(withMediaType: .audio).first
        guard video != nil || audio != nil else { return nil }
        var transform = CGAffineTransform.identity
        var natural = CGSize.zero
        var videoRange = CMTimeRange.zero
        var audioRange = CMTimeRange.zero
        if let video, let loaded = try? await video.load(.preferredTransform, .naturalSize, .timeRange) {
            transform = loaded.0
            natural = loaded.1
            videoRange = loaded.2
        }
        if let audio, let r = try? await audio.load(.timeRange) { audioRange = r }
        return Info(asset: asset, video: video, audio: audio, videoRange: videoRange, audioRange: audioRange, transform: transform, natural: natural)
    }
}

/// A 1-second black video generated once into Caches, scaled to cover photos and gaps.
actor BlackFiller {
    static let shared = BlackFiller()
    private var cached: (track: AVAssetTrack, range: CMTimeRange)?
    /// An AVAssetTrack only weakly references its asset: keep the asset alive or inserts from the track fail.
    private var asset: AVURLAsset?

    static var url: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return caches.appendingPathComponent("Montara/filler-black-v2.mov")
    }

    func track() async throws -> (track: AVAssetTrack, range: CMTimeRange) {
        if let cached { return cached }
        let url = Self.url
        if !FileManager.default.fileExists(atPath: url.path) {
            try await Self.generate(to: url)
        }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let range = try? await track.load(.timeRange), range.duration > .zero else {
            try? FileManager.default.removeItem(at: url)
            throw MTEngineError.compositionFailed("The background frames could not be prepared.")
        }
        self.asset = asset
        cached = (track, range)
        return (track, range)
    }

    static func generate(to url: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = url.deletingLastPathComponent().appendingPathComponent("filler-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: temp, fileType: .mov)
        let size = 128
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size,
            AVVideoHeightKey: size,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size,
            kCVPixelBufferHeightKey as String: size,
        ])
        guard writer.canAdd(input) else { throw MTEngineError.compositionFailed("The background frames could not be prepared.") }
        writer.add(input)
        guard writer.startWriting() else { throw MTEngineError.compositionFailed("The background frames could not be prepared.") }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, size, size, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey as String: [String: String]()] as CFDictionary, &buffer)
        guard let black = buffer else { throw MTEngineError.compositionFailed("The background frames could not be prepared.") }
        CVPixelBufferLockBaseAddress(black, [])
        if let base = CVPixelBufferGetBaseAddress(black) {
            let bytes = CVPixelBufferGetBytesPerRow(black) * size
            memset(base, 0, bytes)
            // Opaque black (BGRA alpha = 255).
            let p = base.assumingMemoryBound(to: UInt8.self)
            for i in stride(from: 3, to: bytes, by: 4) { p[i] = 255 }
        }
        CVPixelBufferUnlockBaseAddress(black, [])
        // Two frames are enough: the track is stretched to any length and every frame is the same.
        for i in 0..<2 {
            var waited = 0
            while !input.isReadyForMoreMediaData && waited < 400 {
                try await Task.sleep(nanoseconds: 5_000_000)
                waited += 1
            }
            if !adaptor.append(black, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 2)) { break }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? fm.removeItem(at: temp)
            throw MTEngineError.compositionFailed("The background frames could not be prepared.")
        }
        try? fm.removeItem(at: url)
        try fm.moveItem(at: temp, to: url)
    }
}
