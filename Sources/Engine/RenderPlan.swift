import Foundation
import AVFoundation
import CoreGraphics

/// Where a layer's pixels come from at render time.
enum RenderSource {
    /// A composition video track. `transform` is the source track's preferredTransform, `natural` its naturalSize.
    case track(CMPersistentTrackID, transform: CGAffineTransform, natural: CGSize)
    /// A still photo file (decoded and cached by the renderer).
    case photo(URL)
    /// Nothing to draw (missing media).
    case none
}

/// A main-track clip, resolved for rendering. Times are timeline seconds.
struct RenderMain {
    let clipID: UUID
    let start: Double
    let end: Double
    /// Seconds this clip overlaps the previous one (its transition length).
    let overlapIn: Double
    let transition: Transition?
    let source: RenderSource
    let visual: VisualSettings
    let lutURL: URL?
    let placement: Placement
}

/// An overlay item, resolved for rendering.
struct RenderOverlay {
    enum Content {
        case media(RenderSource, VisualSettings, lutURL: URL?)
        case text(TextContent)
        case sticker(StickerContent)
    }

    let id: UUID
    let lane: Int
    let start: Double
    let end: Double
    let content: Content
    let placement: Placement
    let animationIn: MotionPreset
    let animationOut: MotionPreset
    let animationDuration: Double
}

/// Immutable snapshot of everything the compositor needs for a frame. Built on the main thread by
/// `CompositionBuilder`, read on the compositor's thread. Never refers back to the live `Project`.
final class RenderPlan: @unchecked Sendable {
    let renderSize: CGSize
    let background: CanvasBackground
    let mains: [RenderMain]
    /// Sorted by lane (lowest first), then start.
    let overlays: [RenderOverlay]
    let frameRate: Int
    /// Preview renders skip the costliest effects at tiny sizes; export renders everything at full quality.
    let isPreview: Bool

    init(renderSize: CGSize, background: CanvasBackground, mains: [RenderMain], overlays: [RenderOverlay], frameRate: Int, isPreview: Bool) {
        self.renderSize = renderSize
        self.background = background
        self.mains = mains.sorted { $0.start < $1.start }
        self.overlays = overlays.sorted { ($0.lane, $0.start) < ($1.lane, $1.start) }
        self.frameRate = frameRate
        self.isPreview = isPreview
    }

    /// Main clips showing at `time` (two during a transition), in timeline order.
    func activeMains(at time: Double) -> [RenderMain] {
        mains.filter { time >= $0.start - TimeMath.epsilon / 2 && time < $0.end - TimeMath.epsilon / 2 }
    }

    func activeOverlays(at time: Double) -> [RenderOverlay] {
        overlays.filter { time >= $0.start - TimeMath.epsilon / 2 && time < $0.end - TimeMath.epsilon / 2 }
    }
}

/// The instruction each composition time range carries: which tracks to decode and the render snapshot.
final class MTInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing: Bool = false
    let containsTweening: Bool = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid
    let plan: RenderPlan

    init(timeRange: CMTimeRange, trackIDs: [CMPersistentTrackID], plan: RenderPlan) {
        self.timeRange = timeRange
        self.requiredSourceTrackIDs = trackIDs.map { NSNumber(value: $0) }
        self.plan = plan
        super.init()
    }
}
