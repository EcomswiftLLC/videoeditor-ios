import Foundation
import AVFoundation

struct CompressJob {
    let info: CompressSource
    let spec: CompressSpec
    let output: URL
}

struct CompressProgress: Equatable {
    /// 0...1 within the current pass.
    var fraction: Double
    /// 1 normally, 2 when the size had to be fine-tuned with a second pass.
    var pass: Int = 1
}

/// One engine turns a source file plus an `CompressSpec` into a finished file. Cancel by cancelling the Task.
protocol CompressEngine {
    func transcode(_ job: CompressJob, progress: @escaping @Sendable (CompressProgress) -> Void) async throws -> URL
}

enum CompressEngineRouter {
    static func engine(for info: CompressSource) -> CompressEngine {
        switch info.route {
        case .native: return CompressFallbackEngine()
        case .ffmpeg: return CompressFFmpegEngine()
        }
    }
}

/// AVFoundation first. When it cannot read or encode a file it opened (an odd stream inside an MP4, say), the FFmpeg
/// engine gets one go at the same job before the person sees an error.
struct CompressFallbackEngine: CompressEngine {
    func transcode(_ job: CompressJob, progress: @escaping @Sendable (CompressProgress) -> Void) async throws -> URL {
        do {
            return try await CompressNativeEngine().transcode(job, progress: progress)
        } catch {
            let mapped = CompressError.map(error)
            switch mapped {
            case .cancelled, .diskFull, .protectedContent, .codecUnavailable: throw error
            default: break
            }
            if Task.isCancelled { throw CompressError.cancelled }
            try? FileManager.default.removeItem(at: job.output)
            return try await CompressFFmpegEngine().transcode(job, progress: progress)
        }
    }
}

/// Runs the chosen engine and, in target-size mode, fine-tunes the bitrate once when the first pass lands too big.
enum CompressionRunner {
    static func run(
        info: CompressSource,
        settings: CompressionSettings,
        outputDirectory: URL,
        progress: @escaping @Sendable (CompressProgress) -> Void
    ) async throws -> CompressionResult {
        let resolved = SettingsResolver.resolve(info: info, settings: settings)
        try ToolDisk.ensure(bytes: max(resolved.estimatedBytes * 2, 30_000_000), at: outputDirectory)

        var spec = resolved.spec
        let engine = CompressEngineRouter.engine(for: info)
        let output = CompressNaming.outputURL(for: info.displayName, in: outputDirectory)

        var targetBytes: Int64? = nil
        if case .targetSize(let b) = settings.mode { targetBytes = b }

        var pass = 1
        var url = try await engine.transcode(CompressJob(info: info, spec: spec, output: output)) { p in
            progress(CompressProgress(fraction: p.fraction, pass: 1))
        }
        var size = fileSize(url)

        // Size accuracy: a hardware encoder can overshoot a bitrate on hard footage. One corrective pass fixes that.
        if let target = targetBytes, size > Int64(Double(target) * 1.02), !resolved.targetTooSmall, pass == 1 {
            pass = 2
            spec.videoBitrate = SizeEstimator.correctedBitrate(current: spec.videoBitrate, actualBytes: size, targetBytes: target)
            let second = CompressNaming.outputURL(for: info.displayName + "-b", in: outputDirectory)
            let retry = try await engine.transcode(CompressJob(info: info, spec: spec, output: second)) { p in
                progress(CompressProgress(fraction: p.fraction, pass: 2))
            }
            let retrySize = fileSize(retry)
            if retrySize > 0 && retrySize < size {
                try? FileManager.default.removeItem(at: url)
                let finalURL = CompressNaming.outputURL(for: info.displayName, in: outputDirectory)
                try? FileManager.default.moveItem(at: retry, to: finalURL)
                url = FileManager.default.fileExists(atPath: finalURL.path) ? finalURL : retry
                size = retrySize
            } else {
                try? FileManager.default.removeItem(at: retry)
            }
        }
        return CompressionResult(
            id: UUID(), sourceName: info.displayName, outputURL: url,
            originalBytes: info.fileSize, outputBytes: size,
            width: spec.width, height: spec.height, codec: spec.codec, passes: pass,
            targetBytes: targetBytes
        )
    }

    static func fileSize(_ url: URL) -> Int64 {
        let v = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(v?.fileSize ?? 0)
    }
}

struct CompressionResult: Identifiable, Equatable {
    let id: UUID
    let sourceName: String
    let outputURL: URL
    let originalBytes: Int64
    let outputBytes: Int64
    let width: Int
    let height: Int
    let codec: CompressCodec
    let passes: Int
    let targetBytes: Int64?

    var savedBytes: Int64 { max(0, originalBytes - outputBytes) }
    var savedPercent: Int { SizeEstimator.savedPercent(original: originalBytes, now: outputBytes) }
    /// Within 5% of the requested size (or below it).
    var metTarget: Bool {
        guard let t = targetBytes else { return true }
        return Double(outputBytes) <= Double(t) * 1.05
    }
}
