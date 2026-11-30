import Foundation
import AVFoundation
import CoreMedia

/// Makes a reversed copy of a whole video file (picture and sound), chunk by chunk so memory stays small even for
/// 4K. Cancel by cancelling the calling Task. Readers are started and stopped on one thread only (starting and
/// cancelling an AVAssetReader concurrently crashes AVFoundation).
enum ReverseRenderer {
    /// Reverses `media` into a new file in the project's media folder. Set the result as `clip.reversedMediaID`
    /// after adding it to `project.media`.
    static func makeReversedCopy(of media: MediaAsset, projectID: UUID, store: ProjectStore,
                                 progress: @escaping @Sendable (Double) -> Void) async throws -> MediaAsset {
        guard media.kind == .video else { throw MTEngineError.reverseFailed("Only videos can be reversed.") }
        let source = store.mediaURL(for: media, in: projectID)
        guard FileManager.default.fileExists(atPath: source.path) else { throw MTEngineError.mediaMissing(media.displayName) }
        let fileName = store.uniqueMediaFileName(projectID, ext: "mov")
        let output = store.mediaFolder(projectID).appendingPathComponent(fileName)
        try await reverse(source: source, to: output, progress: progress)
        var asset = try await MediaImporter.probe(output, kind: .video, displayName: media.displayName + " (reversed)")
        asset.fileName = fileName
        asset.reversedFrom = media.id
        // Keep the source's timing so reversed ranges mirror exactly.
        asset.duration = media.duration
        return asset
    }

    /// File-level reverse. Writes `output` (.mov); removes it on failure or cancel.
    static func reverse(source: URL, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        let work = output.deletingLastPathComponent().appendingPathComponent(".reverse-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let videoOut = work.appendingPathComponent("video.mov")
        let audioOut = work.appendingPathComponent("audio.m4a")
        do {
            let asset = AVURLAsset(url: source, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            if (try? await asset.load(.hasProtectedContent)) == true { throw MTEngineError.protectedMedia(source.lastPathComponent) }
            guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else { throw MTEngineError.noVideoTrack(source.lastPathComponent) }
            let aTrack = try await asset.loadTracks(withMediaType: .audio).first
            let duration = try await asset.load(.duration)
            let hasAudio = aTrack != nil
            try await reverseVideo(asset: asset, track: vTrack, duration: duration, to: videoOut) { f in progress(f * (hasAudio ? 0.8 : 0.95)) }
            try Task.checkCancellation()
            if let aTrack {
                try await reverseAudio(asset: asset, track: aTrack, duration: duration, to: audioOut) { f in progress(0.8 + f * 0.15) }
                try Task.checkCancellation()
                try await merge(video: videoOut, audio: audioOut, to: output)
            } else {
                try? fm.removeItem(at: output)
                try fm.moveItem(at: videoOut, to: output)
                ProjectStore.touch(output)
            }
            progress(1)
        } catch {
            try? fm.removeItem(at: output)
            if error is CancellationError { throw MTEngineError.reverseCancelled }
            if let e = error as? MTEngineError { throw e }
            throw MTEngineError.reverseFailed(MTEngineError.describe(error))
        }
    }

    // MARK: Video

    private static func reverseVideo(asset: AVURLAsset, track: AVAssetTrack, duration: CMTime, to url: URL,
                                     progress: (Double) -> Void) async throws {
        let (natural, transform, dataRate, fps) = try await track.load(.naturalSize, .preferredTransform, .estimatedDataRate, .nominalFrameRate)
        // Pass 1: every frame's presentation time (compressed samples, nothing decoded).
        let times = try frameTimes(asset: asset, track: track)
        guard times.count >= 1 else { throw MTEngineError.reverseFailed("The video has no frames.") }
        let n = times.count
        // Where the last frame stops showing. Some files (edit lists, HDR clips from other tools) report a duration
        // that ends at, or before, the last frame's own time; that made two reversed frames share a time, which the
        // writer refuses ("The operation could not be completed").
        let lastSpan = n > 1 ? CMTimeSubtract(times[n - 1], times[n - 2])
                             : CMTime(seconds: 1 / Double(max(1, fps)), preferredTimescale: 600_000)
        let end = CMTimeMaximum(duration, CMTimeAdd(times[n - 1], lastSpan))

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let width = max(2, Int(natural.width.rounded()) / 2 * 2), height = max(2, Int(natural.height.rounded()) / 2 * 2)
        let bitrate = max(4_000_000, Double(dataRate) * 1.3)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: max(1, Int(fps.rounded())),
                AVVideoMaxKeyFrameIntervalDurationKey: 1,
            ],
        ])
        input.expectsMediaDataInRealTime = false
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw MTEngineError.reverseFailed("The reversed video could not be created.") }
        writer.add(input)
        guard writer.startWriting() else { throw MTEngineError.reverseFailed(writer.error.map { MTEngineError.describe($0) } ?? "Writing could not start.") }
        writer.startSession(atSourceTime: times[0])

        // Pass 2: decode chunks from the end, append each chunk's frames in reverse order.
        let pixels = natural.width * natural.height
        let chunk = pixels > 2_200_000 ? 8 : (pixels > 1_000_000 ? 16 : 30)
        var written = 0
        var lastPTS = CMTime.invalid
        var hi = n
        do {
            while hi > 0 {
                try Task.checkCancellation()
                let lo = max(0, hi - chunk)
                // Decode a little past both edges: a reader trimmed exactly to a chunk can leave out a boundary frame
                // of reordered (B-frame) HEVC, which used to drop about one frame per chunk and freeze the ending.
                let padLo = max(0, lo - 2)
                let rangeEnd = hi + 2 < n ? times[hi + 2] : end
                var frames = try decodeFrames(asset: asset, track: track, range: CMTimeRange(start: times[padLo], end: rangeEnd))
                frames.sort { $0.time < $1.time }
                guard !frames.isEmpty else { throw MTEngineError.reverseFailed("The video could not be decoded.") }
                // Exactly one output frame per source frame, newest first, each mirrored on the source's own timing.
                for i in stride(from: hi - 1, through: lo, by: -1) {
                    guard written < n else { break }
                    let frame = nearestFrame(in: frames, to: times[i])
                    while !input.isReadyForMoreMediaData {
                        try Task.checkCancellation()
                        try await Task.sleep(nanoseconds: 2_000_000)
                    }
                    // Source frame i shows from times[i] until the next frame; reversed, it shows for the same span
                    // starting at end - next. Right for variable frame rates too (phone clips often drop to 30 fps).
                    let next = i + 1 < n ? times[i + 1] : end
                    var pts = CMTimeAdd(times[0], CMTimeSubtract(end, next))
                    // Never repeat or go back in time, whatever the source's timestamps look like.
                    if lastPTS.isValid && pts <= lastPTS { pts = CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 600_000)) }
                    lastPTS = pts
                    if !adaptor.append(frame.buffer, withPresentationTime: pts) {
                        throw MTEngineError.reverseFailed(writer.error.map { MTEngineError.describe($0) } ?? "A frame could not be written.")
                    }
                    written += 1
                }
                progress(Double(written) / Double(n))
                hi = lo
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw MTEngineError.reverseFailed(writer.error.map { MTEngineError.describe($0) } ?? "The reversed video did not finish.")
        }
    }

    /// The decoded frame at `time`, or the closest one when the decoder did not return that exact frame.
    private static func nearestFrame(in frames: [DecodedFrame], to time: CMTime) -> DecodedFrame {
        var best = frames[0]
        var bestGap = abs((frames[0].time - time).seconds)
        for f in frames.dropFirst() {
            let gap = abs((f.time - time).seconds)
            if gap < bestGap { best = f; bestGap = gap }
            if gap == 0 { break }
        }
        return best
    }

    static func frameTimes(asset: AVAsset, track: AVAssetTrack) throws -> [CMTime] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw MTEngineError.reverseFailed("The video could not be read.") }
        reader.add(output)
        guard reader.startReading() else { throw MTEngineError.reverseFailed("The video could not be read.") }
        var times: [CMTime] = []
        while let sample = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) == 0 { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(sample)
            if t.isValid { times.append(t) }
        }
        guard reader.status != .failed else { throw MTEngineError.reverseFailed("The video could not be read.") }
        let sorted = times.map { $0.convertScale(600_000, method: .roundHalfAwayFromZero) }.sorted { $0 < $1 }
        var unique: [CMTime] = []
        for t in sorted where unique.last.map({ $0 != t }) ?? true { unique.append(t) }
        return unique
    }

    private struct DecodedFrame {
        let time: CMTime
        let buffer: CVPixelBuffer
    }

    private static func decodeFrames(asset: AVAsset, track: AVAssetTrack, range: CMTimeRange) throws -> [DecodedFrame] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
        ])
        // Copies, so holding a chunk of frames never starves the decoder's buffer pool.
        output.alwaysCopiesSampleData = true
        guard reader.canAdd(output) else { throw MTEngineError.reverseFailed("The video could not be decoded.") }
        reader.add(output)
        guard reader.startReading() else { throw MTEngineError.reverseFailed("The video could not be decoded.") }
        var frames: [DecodedFrame] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            let t = CMSampleBufferGetPresentationTimeStamp(sample).convertScale(600_000, method: .roundHalfAwayFromZero)
            frames.append(DecodedFrame(time: t, buffer: buffer))
        }
        guard reader.status != .failed else { throw MTEngineError.reverseFailed("The video could not be decoded.") }
        return frames
    }

    // MARK: Audio

    private static func reverseAudio(asset: AVAsset, track: AVAssetTrack, duration: CMTime, to url: URL,
                                     progress: (Double) -> Void) async throws {
        let formats = try await track.load(.formatDescriptions)
        var channels = 2
        var rate = 44_100.0
        if let fd = formats.first, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
            channels = max(1, min(2, Int(asbd.mChannelsPerFrame)))
            rate = asbd.mSampleRate >= 47_000 ? 48_000 : 44_100
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .m4a)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: channels == 1 ? 96_000 : 160_000,
        ])
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw MTEngineError.reverseFailed("The reversed sound could not be created.") }
        writer.add(input)
        guard writer.startWriting() else { throw MTEngineError.reverseFailed("The reversed sound could not be created.") }
        writer.startSession(atSourceTime: .zero)

        var asbd = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                               mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                               mBytesPerPacket: UInt32(2 * channels), mFramesPerPacket: 1,
                                               mBytesPerFrame: UInt32(2 * channels), mChannelsPerFrame: UInt32(channels),
                                               mBitsPerChannel: 16, mReserved: 0)
        var formatOut: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &formatOut)
        guard let format = formatOut else { throw MTEngineError.reverseFailed("The reversed sound could not be created.") }

        let total = duration.seconds
        let chunkSeconds = 2.0
        var chunkEnd = total
        var outputFrame: Int64 = 0
        do {
            while chunkEnd > 0.0001 {
                try Task.checkCancellation()
                let chunkStart = max(0, chunkEnd - chunkSeconds)
                var samples = try readPCM(asset: asset, track: track, start: chunkStart, end: chunkEnd, rate: rate, channels: channels)
                let frames = samples.count / channels
                if frames > 0 {
                    reverseFrames(&samples, channels: channels)
                    let sample = try makeSampleBuffer(samples, frames: frames, format: format, pts: CMTime(value: outputFrame, timescale: CMTimeScale(rate)))
                    while !input.isReadyForMoreMediaData {
                        try Task.checkCancellation()
                        try await Task.sleep(nanoseconds: 2_000_000)
                    }
                    guard input.append(sample) else { throw MTEngineError.reverseFailed("The reversed sound could not be written.") }
                    outputFrame += Int64(frames)
                }
                progress(total > 0 ? (total - chunkStart) / total : 1)
                chunkEnd = chunkStart
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw MTEngineError.reverseFailed("The reversed sound did not finish.") }
    }

    private static func readPCM(asset: AVAsset, track: AVAssetTrack, start: Double, end: Double, rate: Double, channels: Int) throws -> [Int16] {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600_000), end: CMTime(seconds: end, preferredTimescale: 600_000))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(output) else { throw MTEngineError.reverseFailed("The sound could not be read.") }
        reader.add(output)
        guard reader.startReading() else { throw MTEngineError.reverseFailed("The sound could not be read.") }
        let wanted = Int(((end - start) * rate).rounded()) * channels
        var out: [Int16] = []
        out.reserveCapacity(wanted)
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            let count = length / 2
            guard count > 0 else { continue }
            var chunk = [Int16](repeating: 0, count: count)
            let status = chunk.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * 2, destination: base)
            }
            if status == kCMBlockBufferNoErr { out.append(contentsOf: chunk) }
        }
        guard reader.status != .failed else { throw MTEngineError.reverseFailed("The sound could not be read.") }
        // Readers may decode a little past the range edge; keep exactly the chunk's length.
        if out.count > wanted { out.removeLast(out.count - wanted) }
        return out
    }

    static func reverseFrames(_ samples: inout [Int16], channels: Int) {
        let frames = samples.count / channels
        var i = 0, j = frames - 1
        while i < j {
            for c in 0..<channels { samples.swapAt(i * channels + c, j * channels + c) }
            i += 1
            j -= 1
        }
    }

    private static func makeSampleBuffer(_ samples: [Int16], frames: Int, format: CMAudioFormatDescription, pts: CMTime) throws -> CMSampleBuffer {
        let bytes = samples.count * 2
        var blockOut: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes, blockAllocator: kCFAllocatorDefault,
                                                 customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &blockOut) == kCMBlockBufferNoErr,
              let block = blockOut else { throw MTEngineError.reverseFailed("The reversed sound could not be created.") }
        let copied = samples.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard copied == kCMBlockBufferNoErr else { throw MTEngineError.reverseFailed("The reversed sound could not be created.") }
        var sampleOut: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
                                                                          sampleCount: frames, presentationTimeStamp: pts, packetDescriptions: nil,
                                                                          sampleBufferOut: &sampleOut)
        guard status == noErr, let sample = sampleOut else { throw MTEngineError.reverseFailed("The reversed sound could not be created.") }
        return sample
    }

    // MARK: Merge

    /// Puts the reversed picture and sound into one file without re-encoding.
    private static func merge(video: URL, audio: URL, to output: URL) async throws {
        let comp = AVMutableComposition()
        let v = AVURLAsset(url: video), a = AVURLAsset(url: audio)
        guard let vSrc = try await v.loadTracks(withMediaType: .video).first,
              let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MTEngineError.reverseFailed("The reversed video could not be assembled.")
        }
        let vRange = try await vSrc.load(.timeRange)
        try vTrack.insertTimeRange(vRange, of: vSrc, at: vRange.start)
        vTrack.preferredTransform = try await vSrc.load(.preferredTransform)
        if let aSrc = try await a.loadTracks(withMediaType: .audio).first,
           let aTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let aRange = try await aSrc.load(.timeRange)
            let limited = aRange.intersection(CMTimeRange(start: .zero, end: vRange.end))
            if limited.duration > .zero { try aTrack.insertTimeRange(limited, of: aSrc, at: .zero) }
        }
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            throw MTEngineError.reverseFailed("The reversed video could not be assembled.")
        }
        try? FileManager.default.removeItem(at: output)
        session.outputURL = output
        session.outputFileType = .mov
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw MTEngineError.reverseFailed(session.error.map { MTEngineError.describe($0) } ?? "The reversed video could not be assembled.")
        }
    }
}
