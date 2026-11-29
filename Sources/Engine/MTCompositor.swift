import Foundation
import AVFoundation
import CoreImage
import CoreVideo

/// Montara's custom video compositor. Each request carries an `MTInstruction` with an immutable `RenderPlan`;
/// frames are rendered on one serial queue with the shared Metal-backed CIContext.
final class MTCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let renderQueue = DispatchQueue(label: "montara.compositor.render", qos: .userInitiated)
    private let lock = NSLock()
    private var renderContext: AVVideoCompositionRenderContext?
    /// Bumped by cancelAllPendingVideoCompositionRequests; queued requests from an older generation are cancelled.
    private var generation = 0

    private static let pixelAttributes: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA],
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
        kCVPixelBufferMetalCompatibilityKey as String: true,
    ]

    /// Source frames stay in the decoder's YUV formats (half the memory of BGRA, no conversion pass for 4K).
    /// Nothing reads raw source bytes: every frame goes through CIImage(cvPixelBuffer:), which handles all of these.
    private static let sourceAttributes: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: [
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelFormatType_32BGRA,
        ],
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
        kCVPixelBufferMetalCompatibilityKey as String: true,
    ]

    var sourcePixelBufferAttributes: [String: any Sendable]? { Self.sourceAttributes }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { Self.pixelAttributes }

    override init() {
        super.init()
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        lock.lock()
        renderContext = newRenderContext
        lock.unlock()
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        lock.lock()
        let gen = generation
        lock.unlock()
        renderQueue.async { [weak self] in
            guard let self else { request.finishCancelledRequest(); return }
            self.lock.lock()
            let current = self.generation
            let context = self.renderContext
            self.lock.unlock()
            if gen != current { request.finishCancelledRequest(); return }
            autoreleasepool {
                self.render(request, context: context)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        lock.lock()
        generation += 1
        lock.unlock()
    }

    private func render(_ request: AVAsynchronousVideoCompositionRequest, context: AVVideoCompositionRenderContext?) {
        guard let instruction = request.videoCompositionInstruction as? MTInstruction else {
            request.finish(with: NSError(domain: "Montara", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unknown video instruction."]))
            return
        }
        guard let output = context?.newPixelBuffer() else {
            request.finish(with: NSError(domain: "Montara", code: 2, userInfo: [NSLocalizedDescriptionKey: "No frame buffer is available."]))
            return
        }
        var frames: [CMPersistentTrackID: CIImage] = [:]
        for value in instruction.requiredSourceTrackIDs ?? [] {
            guard let number = value as? NSNumber else { continue }
            let id = CMPersistentTrackID(number.int32Value)
            if let buffer = request.sourceFrame(byTrackID: id) {
                frames[id] = CIImage(cvPixelBuffer: buffer)
            }
        }
        let plan = instruction.plan
        let time = request.compositionTime.seconds
        let image = FrameRenderer.shared.render(plan, time: time.isFinite ? time : 0, frames: frames)
        let size = CGSize(width: CVPixelBufferGetWidth(output), height: CVPixelBufferGetHeight(output))
        // The plan's render size and the buffer size agree; scale defensively if a context ever differs.
        var final = image
        if size != plan.renderSize, plan.renderSize.width > 0, plan.renderSize.height > 0 {
            final = image.transformed(by: CGAffineTransform(scaleX: size.width / plan.renderSize.width, y: size.height / plan.renderSize.height))
        }
        FrameRenderer.shared.context.render(final, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: FrameRenderer.shared.sRGB)
        request.finish(withComposedVideoFrame: output)
    }
}
