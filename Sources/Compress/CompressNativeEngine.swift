import Foundation
import AVFoundation
import VideoToolbox
import CoreMedia

/// AVAssetReader + AVAssetWriter engine: hardware H.264 / HEVC, streams frame by frame (never loads a file into memory).
final class CompressNativeEngine: CompressEngine {
    func transcode(_ job: CompressJob, progress: @escaping @Sendable (CompressProgress) -> Void) async throws -> URL {
        let session = CompressNativeSession(job: job, progress: progress)
        return try await withTaskCancellationHandler {
            do {
                return try await session.run()
            } catch {
                session.removeOutput()
                throw CompressError.map(error)
            }
        } onCancel: {
            session.cancel()
        }
    }
}

final class CompressNativeSession: @unchecked Sendable {
    private let job: CompressJob
    private let progress: @Sendable (CompressProgress) -> Void
    private let lock = NSLock()
    private var cancelledFlag = false
    private let pumps = PumpSet()
    private var lastReported: Double = -1

    init(job: CompressJob, progress: @escaping @Sendable (CompressProgress) -> Void) {
        self.job = job
        self.progress = progress
    }

    /// Only raises the flag and asks the pumps to stop. The reader and writer are cancelled by `run()` after both pumps
    /// have finished: cancelling the writer from here could leave a waiting pump that is never called again (the job
    /// then never returns), and could land in the middle of a read or an append.
    func cancel() {
        lock.lock()
        cancelledFlag = true
        lock.unlock()
        pumps.stopAll()
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelledFlag
    }

    /// Removes the output and the writer's hidden ".sb-" scratch file, which can outlive a cancelled write for a moment.
    func removeOutput() {
        let fm = FileManager.default
        let dir = job.output.deletingLastPathComponent()
        let prefix = job.output.lastPathComponent + ".sb-"
        // Sweep, give the writer a moment to finish tearing down, sweep again.
        for pass in 0..<3 {
            try? fm.removeItem(at: job.output)
            let scratch = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix(prefix) }
            for name in scratch { try? fm.removeItem(at: dir.appendingPathComponent(name)) }
            if pass < 2 { Thread.sleep(forTimeInterval: 0.15) }
        }
    }

    func run() async throws -> URL {
        if isCancelled { throw CompressError.cancelled }
        let info = job.info
        let spec = job.spec

        let asset = AVURLAsset(url: info.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard try await asset.load(.isReadable) else { throw CompressError.unsupportedFormat }
        if try await asset.load(.hasProtectedContent) { throw CompressError.protectedContent }
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else { throw CompressError.noVideoTrack }
        let aTrack = try await asset.loadTracks(withMediaType: .audio).first
        let assetDuration = try await asset.load(.duration)
        let natural = try await vTrack.load(.naturalSize)
        let transform = try await vTrack.load(.preferredTransform)

        // MARK: video composition (scale, rotate, frame rate, colour) done by the system on the GPU.
        let oriented = CGRect(origin: .zero, size: natural).applying(transform)
        let ow = max(1, abs(oriented.width))
        let oh = max(1, abs(oriented.height))
        var t = transform.concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
        t = t.concatenating(CGAffineTransform(scaleX: CGFloat(spec.width) / ow, y: CGFloat(spec.height) / oh))

        let comp = AVMutableVideoComposition()
        comp.renderSize = CGSize(width: spec.width, height: spec.height)
        comp.frameDuration = Self.frameDuration(for: spec.fps)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: assetDuration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
        layer.setTransform(t, at: .zero)
        instruction.layerInstructions = [layer]
        comp.instructions = [instruction]
        let convertHDR = info.isHDR
        if convertHDR {
            comp.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            comp.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            comp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        }

        // MARK: reader
        let reader = try AVAssetReader(asset: asset)
        var startSeconds = 0.0
        var span = assetDuration.seconds
        if let trim = spec.trim {
            startSeconds = trim.lowerBound
            span = trim.upperBound - trim.lowerBound
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: trim.lowerBound, preferredTimescale: 600),
                duration: CMTime(seconds: span, preferredTimescale: 600)
            )
        }
        let vOut = AVAssetReaderVideoCompositionOutput(
            videoTracks: [vTrack],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        )
        vOut.videoComposition = comp
        vOut.alwaysCopiesSampleData = false
        guard reader.canAdd(vOut) else { throw CompressError.failed("The video track can't be read.") }
        reader.add(vOut)

        var audioOut: AVAssetReaderAudioMixOutput?
        var audioSettings: [String: Any]?
        if case .keep(let bitrate) = spec.audio, let aTrack {
            let formats = try await aTrack.load(.formatDescriptions)
            var channels = 2
            var sampleRate = 44_100.0
            if let fd = formats.first, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
                channels = max(1, min(2, Int(asbd.mChannelsPerFrame)))
                sampleRate = asbd.mSampleRate > 46_000 ? 48_000 : 44_100
            }
            let pcm: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: channels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let out = AVAssetReaderAudioMixOutput(audioTracks: [aTrack], audioSettings: pcm)
            out.alwaysCopiesSampleData = false
            if reader.canAdd(out) {
                reader.add(out)
                audioOut = out
                audioSettings = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: channels,
                    AVEncoderBitRateKey: channels == 1 ? min(bitrate, 96_000) : bitrate
                ]
            }
        }

        // MARK: writer
        try? FileManager.default.removeItem(at: job.output)
        let writer = try AVAssetWriter(outputURL: job.output, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: spec.videoBitrate,
            AVVideoExpectedSourceFrameRateKey: Int(spec.fps.rounded()),
            AVVideoMaxKeyFrameIntervalDurationKey: 2
        ]
        if spec.codec == .h264 {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
            compression[AVVideoAllowFrameReorderingKey] = true
        } else {
            compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main_AutoLevel as String
        }
        var videoSettings: [String: Any] = [
            AVVideoCodecKey: spec.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: spec.width,
            AVVideoHeightKey: spec.height,
            AVVideoCompressionPropertiesKey: compression
        ]
        if convertHDR {
            videoSettings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ]
        }
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw spec.codec == .hevc ? CompressError.codecUnavailable("HEVC") : CompressError.failed("This device can't encode these settings.")
        }
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vIn.expectsMediaDataInRealTime = false
        guard writer.canAdd(vIn) else { throw CompressError.failed("The output video track can't be created.") }
        writer.add(vIn)

        var aIn: AVAssetWriterInput?
        if let audioSettings, audioOut != nil {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                aIn = input
            } else {
                // Rare: audio settings rejected. Ship the video without sound rather than fail.
                audioOut = nil
            }
        }
        if !spec.stripMetadata {
            if let items = try? await asset.load(.metadata) { writer.metadata = items }
        }

        if isCancelled { throw CompressError.cancelled }

        guard writer.startWriting() else {
            throw CompressError.map(writer.error ?? CompressError.failed("Writing could not start."))
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw CompressError.map(reader.error ?? CompressError.failed("Reading could not start."))
        }
        writer.startSession(atSourceTime: CMTime(seconds: startSeconds, preferredTimescale: 600))
        if isCancelled {
            writer.cancelWriting()
            reader.cancelReading()
            throw CompressError.cancelled
        }

        // MARK: pump samples
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            // Each pump joins the set as soon as it exists. A stop that came earlier (a cancel, or a writer failure seen
            // by the first pump while the second was still being set up) is applied to it on arrival.
            pumps.add(pump(input: vIn, output: vOut, writer: writer, label: "montara.compress.video", group: group, isVideo: true, start: startSeconds, span: span))
            if let aIn, let audioOut {
                pumps.add(pump(input: aIn, output: audioOut, writer: writer, label: "montara.compress.audio", group: group, isVideo: false, start: startSeconds, span: span))
            }
            // A writer that fails while neither pump is appending (a full disk, say) never calls a waiting pump again,
            // so nothing else would notice. Looking at the writer and reader a few times a second is cheap.
            let running = pumps
            let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
            watchdog.schedule(deadline: .now() + 0.25, repeating: 0.25)
            watchdog.setEventHandler {
                if writer.status == .failed || writer.status == .cancelled || reader.status == .failed { running.stopAll() }
            }
            watchdog.resume()
            // The group is left exactly once per pump, so this runs once and the continuation is resumed once.
            group.notify(queue: .global(qos: .userInitiated)) {
                watchdog.cancel()
                cont.resume()
            }
        }
        pumps.clear()

        if isCancelled {
            writer.cancelWriting()
            reader.cancelReading()
            throw CompressError.cancelled
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw CompressError.map(reader.error ?? CompressError.failed("Reading failed."))
        }
        if writer.status == .failed {
            throw CompressError.map(writer.error ?? CompressError.failed("Writing failed."))
        }
        guard writer.status == .writing else {
            throw CompressError.map(writer.error ?? CompressError.failed("Writing did not finish."))
        }
        await writer.finishWriting()
        // A cancel that landed while the file was being closed still counts; the caller removes the file.
        if isCancelled { throw CompressError.cancelled }
        if writer.status != .completed {
            throw CompressError.map(writer.error ?? CompressError.failed("Writing did not finish."))
        }
        progress(CompressProgress(fraction: 1))
        return job.output
    }

    /// Starts moving one track's samples from the reader to the writer.
    private func pump(
        input: AVAssetWriterInput,
        output: AVAssetReaderOutput,
        writer: AVAssetWriter,
        label: String,
        group: DispatchGroup,
        isVideo: Bool,
        start: Double,
        span: Double
    ) -> TrackPump {
        let pump = TrackPump(input: input, writer: writer, queue: DispatchQueue(label: label), group: group)
        pump.start { [weak self] in
            guard let self, !self.isCancelled, let sample = output.copyNextSampleBuffer() else { return false }
            if isVideo, span > 0 {
                let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                self.report((pts - start) / span)
            }
            if input.append(sample) { return true }
            // The writer failed: the other track would wait for it for ever.
            self.pumps.stopAll()
            return false
        }
        return pump
    }

    private func report(_ raw: Double) {
        let f = min(0.999, max(0, raw))
        lock.lock()
        let shouldSend = f - lastReported >= 0.004
        if shouldSend { lastReported = f }
        lock.unlock()
        if shouldSend { progress(CompressProgress(fraction: f)) }
    }

    static func frameDuration(for fps: Double) -> CMTime {
        switch fps {
        case 29.9..<30.0: return CMTime(value: 1001, timescale: 30_000)
        case 23.9..<24.0: return CMTime(value: 1001, timescale: 24_000)
        case 59.9..<60.0: return CMTime(value: 1001, timescale: 60_000)
        default: return CMTime(value: 1, timescale: CMTimeScale(max(1, Int(fps.rounded()))))
        }
    }
}

/// Something a `PumpSet` can stop. `stop()` must be safe to call any number of times, from any thread.
protocol Stoppable: AnyObject {
    func stop()
}

/// The running pumps, with a latch: once `stopAll()` has been called, a pump added later is stopped as it arrives.
/// Without the latch, a stop that came while the second pump was still being set up found an empty list and the second
/// pump waited for ever.
final class PumpSet: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Stoppable] = []
    private var stopped = false

    func add(_ item: Stoppable) {
        lock.lock()
        let late = stopped
        if !late { items.append(item) }
        lock.unlock()
        if late { item.stop() }
    }

    func stopAll() {
        lock.lock()
        stopped = true
        let running = items
        lock.unlock()
        running.forEach { $0.stop() }
    }

    func clear() {
        lock.lock()
        items = []
        lock.unlock()
    }
}

/// One track's reader-to-writer loop. The writer input is only fed and finished on this pump's own serial queue, and the
/// pump leaves the group exactly once, whether it ran out of samples, failed or was stopped.
private final class TrackPump: @unchecked Sendable, Stoppable {
    private let input: AVAssetWriterInput
    private let writer: AVAssetWriter
    private let queue: DispatchQueue
    private let group: DispatchGroup
    /// Read and written on `queue` only.
    private var finished = false

    init(input: AVAssetWriterInput, writer: AVAssetWriter, queue: DispatchQueue, group: DispatchGroup) {
        self.input = input
        self.writer = writer
        self.queue = queue
        self.group = group
    }

    /// `moveOne` moves one sample across and returns false when there is nothing more to move.
    func start(_ moveOne: @escaping () -> Bool) {
        group.enter()
        input.requestMediaDataWhenReady(on: queue) { [weak self] in
            guard let self else { return }
            while !self.finished, self.input.isReadyForMoreMediaData {
                if !moveOne() { self.finish() }
            }
        }
    }

    /// Ends the loop from outside. A waiting writer input may never run its block again, so the pump finishes itself.
    func stop() {
        queue.async { self.finish() }
    }

    private func finish() {
        if finished { return }
        finished = true
        // markAsFinished raises an exception on a writer that is no longer writing.
        if writer.status == .writing { input.markAsFinished() }
        group.leave()
    }
}
