import Foundation
import AVFoundation
import CoreGraphics
import CryptoKit

/// Filmstrip thumbnails for the timeline: small CGImages from AVAssetImageGenerator (or ImageIO for photos),
/// cached in memory with a size limit. Thread safe.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache: NSCache<NSString, ImageBox> = {
        let c = NSCache<NSString, ImageBox>()
        c.totalCostLimit = 40 * 1024 * 1024
        return c
    }()
    private let lock = NSLock()
    private var generators: [URL: AVAssetImageGenerator] = [:]

    func removeAll() {
        cache.removeAllObjects()
        lock.lock(); generators.removeAll(); lock.unlock()
    }

    private func generator(_ url: URL, height: CGFloat) -> AVAssetImageGenerator {
        lock.lock(); defer { lock.unlock() }
        if let g = generators[url] { return g }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: height * 3, height: height * 2)
        // Tolerant times: filmstrips do not need the exact frame and nearby keyframes decode much faster.
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
        g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
        if generators.count > 24 { generators.removeAll() }
        generators[url] = g
        return g
    }

    /// One thumbnail at a source time (seconds). `height` in pixels (for example 2× the strip height in points).
    func thumbnail(for url: URL, isPhoto: Bool, time: Double, height: CGFloat) async -> CGImage? {
        let h = max(16, height.rounded())
        let key = "\(url.path)|\(isPhoto ? 0 : (time * 4).rounded() / 4)|\(Int(h))" as NSString
        if let hit = cache.object(forKey: key) { return hit.image }
        let image: CGImage?
        if isPhoto {
            image = ImageFiles.downsampled(url, maxPixel: Int(h * 2))
        } else {
            image = try? await generator(url, height: h).image(at: CMTime(seconds: max(0, time), preferredTimescale: 600)).image
        }
        if let image { cache.setObject(ImageBox(image), forKey: key, cost: image.bytesPerRow * image.height) }
        return image
    }

    /// Thumbnails at several source times (nil where a frame could not be made).
    func thumbnails(for url: URL, isPhoto: Bool, times: [Double], height: CGFloat) async -> [CGImage?] {
        var out: [CGImage?] = []
        out.reserveCapacity(times.count)
        for t in times {
            if Task.isCancelled { break }
            out.append(await thumbnail(for: url, isPhoto: isPhoto, time: t, height: height))
        }
        return out
    }
}

/// Peak levels of a sound file for drawing waveforms and detecting beats.
struct Waveform: Equatable {
    /// 0...1 peak per bucket.
    var peaks: [Float]
    var peaksPerSecond: Double
    var duration: Double { Double(peaks.count) / peaksPerSecond }

    /// Peaks for a source range, resampled to `count` buckets (max of each bucket).
    func slice(start: Double, duration: Double, count: Int) -> [Float] {
        guard count > 0, !peaks.isEmpty else { return [] }
        let a = Int((start * peaksPerSecond).rounded(.down)).clamped(0, peaks.count)
        let b = Int(((start + duration) * peaksPerSecond).rounded(.up)).clamped(a, peaks.count)
        let src = Array(peaks[a..<b])
        guard !src.isEmpty else { return Array(repeating: 0, count: count) }
        return (0..<count).map { i in
            let lo = i * src.count / count, hi = max(lo + 1, (i + 1) * src.count / count)
            return src[lo..<min(hi, src.count)].max() ?? 0
        }
    }
}

/// Streams a file's audio with AVAssetReader (mono float, 8 kHz) into ~100 peaks per second; caches to disk.
final class WaveformCache: @unchecked Sendable {
    static let shared = WaveformCache()
    static let peaksPerSecond = 100.0

    private let memory = NSCache<NSString, DataBox>()
    let folder: URL

    init(folder: URL? = nil) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.folder = folder ?? caches.appendingPathComponent("Montara/Waveforms", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
        memory.countLimit = 64
    }

    private func key(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let raw = "\(url.lastPathComponent)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return String(digest.map { String(format: "%02x", $0) }.joined().prefix(32))
    }

    /// The waveform of a file (any media with sound). Throws `noAudioTrack` when it has none.
    func waveform(for url: URL) async throws -> Waveform {
        let k = key(url)
        if let hit = memory.object(forKey: k as NSString), let w = hit.value as? Waveform { return w }
        let file = folder.appendingPathComponent(k + ".peaks")
        if let data = try? Data(contentsOf: file), data.count >= 4 {
            let peaks = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            let w = Waveform(peaks: peaks, peaksPerSecond: Self.peaksPerSecond)
            memory.setObject(DataBox(w), forKey: k as NSString)
            return w
        }
        let w = try await Self.read(url)
        let data = w.peaks.withUnsafeBufferPointer { Data(buffer: $0) }
        try? data.write(to: file, options: .atomic)
        memory.setObject(DataBox(w), forKey: k as NSString)
        return w
    }

    static func read(_ url: URL) async throws -> Waveform {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
            throw MTEngineError.noAudioTrack(url.lastPathComponent)
        }
        let sampleRate = 8_000.0
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { throw MTEngineError.unreadableMedia(url.lastPathComponent) }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw MTEngineError.unreadableMedia(url.lastPathComponent) }
        reader.add(output)
        guard reader.startReading() else { throw MTEngineError.unreadableMedia(url.lastPathComponent) }
        let perPeak = Int(sampleRate / peaksPerSecond)
        var peaks: [Float] = []
        var current: Float = 0
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            let n = length / MemoryLayout<Float>.size
            guard n > 0 else { continue }
            var floats = [Float](repeating: 0, count: n)
            let status = floats.withUnsafeMutableBytes { raw -> OSStatus in
                guard let base = raw.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * MemoryLayout<Float>.size, destination: base)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            for v0 in floats {
                let v = abs(v0)
                if v > current { current = v }
                count += 1
                if count == perPeak {
                    peaks.append(min(1, current))
                    current = 0
                    count = 0
                }
            }
        }
        if count > 0 { peaks.append(min(1, current)) }
        if reader.status == .failed { throw MTEngineError.unreadableMedia(url.lastPathComponent) }
        return Waveform(peaks: peaks, peaksPerSecond: peaksPerSecond)
    }
}
