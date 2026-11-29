import Foundation
import AVFoundation
import CoreGraphics

/// Freeze frame: the exact source frame under a timeline time, saved as a JPEG photo in the project.
/// `Project.insertFreezeFrame` then copies the clip's look and placement onto the still.
enum FrameGrabber {
    /// Where the main-track frame at `time` comes from: media and source seconds.
    static func sourceLocation(in project: Project, at time: Double) -> (media: MediaAsset, sourceTime: Double, isPhoto: Bool)? {
        guard let i = Timeline.mainIndex(at: time, in: project.mainTrack) else { return nil }
        let clip = project.mainTrack[i]
        let slot = Timeline.mainLayout(project.mainTrack)[i]
        if clip.isPhoto {
            guard let media = project.asset(clip.mediaID) else { return nil }
            return (media, 0, true)
        }
        guard let media = project.asset(clip.playbackMediaID) else { return nil }
        let local = (time - slot.start).clamped(0, slot.duration)
        let offset = clip.sourceOffset(forTimelineOffset: local)
        let range = clip.playbackSourceRange(mediaDuration: media.duration)
        let frame = 1 / max(1, media.frameRate)
        // Stay one frame inside the clip so the last frame is a real frame.
        let t = (range.start + offset).clamped(range.start, max(range.start, range.start + range.duration - frame))
        return (media, t, false)
    }

    /// Captures the frame at `time` and writes it into media/. Add the result to `project.media`, then call
    /// `project.insertFreezeFrame(asset, at: time)`.
    static func grabFreezeFrame(project: Project, at time: Double, store: ProjectStore) async throws -> MediaAsset {
        guard let loc = sourceLocation(in: project, at: time) else { throw MTEngineError.frameGrabFailed }
        let url = store.mediaURL(for: loc.media, in: project.id)
        guard FileManager.default.fileExists(atPath: url.path) else { throw MTEngineError.mediaMissing(loc.media.displayName) }
        let image: CGImage
        if loc.isPhoto {
            guard let cg = ImageFiles.downsampled(url, maxPixel: MediaImporter.maxPhotoPixels) else { throw MTEngineError.frameGrabFailed }
            image = cg
        } else {
            image = try await frame(at: loc.sourceTime, of: url)
        }
        guard let data = ImageFiles.jpegData(image, quality: 0.92) else { throw MTEngineError.frameGrabFailed }
        try store.prepare(project.id)
        let fileName = store.uniqueMediaFileName(project.id, ext: "jpg")
        do {
            try data.write(to: store.mediaFolder(project.id).appendingPathComponent(fileName), options: .atomic)
        } catch {
            throw MTEngineError.notEnoughSpace
        }
        return MediaAsset(kind: .photo, fileName: fileName, displayName: "Freeze frame", duration: 0,
                          pixelWidth: Double(image.width), pixelHeight: Double(image.height), hasAudio: false, frameRate: loc.media.frameRate)
    }

    /// The exact frame at a source time, upright (track rotation applied), at full size.
    static func frame(at seconds: Double, of url: URL) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.maximumSize = CGSize(width: 4096, height: 4096)
        do {
            return try await generator.image(at: CMTime(seconds: max(0, seconds), preferredTimescale: 600)).image
        } catch {
            // The very last frame can be just past the reported end; try a little earlier with some tolerance.
            generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
            if let img = try? await generator.image(at: CMTime(seconds: max(0, seconds - 0.05), preferredTimescale: 600)).image { return img }
            throw MTEngineError.frameGrabFailed
        }
    }
}
