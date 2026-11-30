import XCTest
import AVFoundation
import CoreImage
import UIKit
@testable import Montara

/// The QA footage made by .github/scripts/make-qa-fixtures.sh. The folder comes from MT_FIXTURES (xcodebuild passes
/// TEST_RUNNER_MT_FIXTURES); tests that need it are skipped when it is missing, so the normal CI run is unchanged.
enum QAFixtures {
    static var folder: URL? {
        guard let path = ProcessInfo.processInfo.environment["MT_FIXTURES"], !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func url(_ name: String) throws -> URL {
        guard let folder else { throw XCTSkip("No QA footage (MT_FIXTURES is not set)") }
        let url = folder.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("QA footage \(name) is missing") }
        return url
    }

    static var isLongRun: Bool { ProcessInfo.processInfo.environment["MT_LONG"] == "1" }
}

/// Results written next to the run (MT_QA_OUT, a folder on the runner) so the workflow can upload them.
enum QAReport {
    static var folder: URL? {
        guard let path = ProcessInfo.processInfo.environment["MT_QA_OUT"], !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var device: String {
        let d = UIDevice.current
        return "\(ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? d.model) iOS \(d.systemVersion)"
    }

    private static let lock = NSLock()

    /// One JSON line per result in qa-results.jsonl (and in the log, prefixed "QA|").
    static func record(_ test: String, _ fields: [String: Any]) {
        var row = fields
        row["test"] = test
        row["device"] = device
        guard JSONSerialization.isValidJSONObject(row) else {
            print("QA|\(test) (not JSON-safe): \(row)")
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        print("QA|" + line)
        guard let folder else { return }
        lock.lock(); defer { lock.unlock() }
        let file = folder.appendingPathComponent("qa-results.jsonl")
        if let h = try? FileHandle(forWritingTo: file) {
            h.seekToEndOfFile()
            h.write((line + "\n").data(using: .utf8)!)
            try? h.close()
        } else {
            try? (line + "\n").data(using: .utf8)!.write(to: file)
        }
    }

    /// Saves a frame as a PNG (evidence) and attaches it to the test.
    static func save(_ image: CGImage, name: String, in test: XCTestCase) {
        let ui = UIImage(cgImage: image)
        let a = XCTAttachment(image: ui)
        a.name = name
        a.lifetime = .keepAlways
        test.add(a)
        guard let folder, let png = ui.pngData() else { return }
        let dir = folder.appendingPathComponent("frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeDevice = device.replacingOccurrences(of: " ", with: "_")
        try? png.write(to: dir.appendingPathComponent("\(safeDevice)-\(name).png"))
    }
}

/// What an exported file really contains.
struct ExportFacts: CustomStringConvertible {
    var duration: Double
    var size: CGSize
    var fps: Double
    var codec: String
    var hasAudio: Bool
    var decodedFrames: Int
    var bytes: Int64
    var transfer: String

    var description: String {
        "\(Int(size.width))x\(Int(size.height)) \(codec) \(String(format: "%.2f", fps)) fps \(String(format: "%.3f", duration)) s " +
        "frames=\(decodedFrames) audio=\(hasAudio) bytes=\(bytes) transfer=\(transfer)"
    }
}

enum ExportInspector {
    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [UInt8((code >> 24) & 0xFF), UInt8((code >> 16) & 0xFF), UInt8((code >> 8) & 0xFF), UInt8(code & 0xFF)]
        return String(bytes: bytes, encoding: .ascii) ?? "\(code)"
    }

    /// Loads the tracks and decodes every video frame (proves the file is playable end to end).
    static func inspect(_ url: URL, decode: Bool = true) async throws -> ExportFacts {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let video = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "qa", code: 1, userInfo: [NSLocalizedDescriptionKey: "no video track in \(url.lastPathComponent)"])
        }
        let size = try await video.load(.naturalSize)
        let fps = Double(try await video.load(.nominalFrameRate))
        let formats = try await video.load(.formatDescriptions)
        let codec = formats.first.map { fourCC(CMFormatDescriptionGetMediaSubType($0)) } ?? "?"
        var transfer = "unknown"
        if let f = formats.first, let ext = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) {
            transfer = "\(ext)"
        }
        let audio = try await asset.loadTracks(withMediaType: .audio)
        var frames = 0
        if decode {
            let reader = try AVAssetReader(asset: asset)
            let out = AVAssetReaderTrackOutput(track: video, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ])
            out.alwaysCopiesSampleData = false
            reader.add(out)
            XCTAssertTrue(reader.startReading(), "reader: \(String(describing: reader.error))")
            while let sample = out.copyNextSampleBuffer() {
                if CMSampleBufferGetImageBuffer(sample) != nil { frames += 1 }
            }
            XCTAssertEqual(reader.status, .completed, "decode of \(url.lastPathComponent): \(String(describing: reader.error))")
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        return ExportFacts(duration: duration, size: size, fps: fps, codec: codec, hasAudio: !audio.isEmpty,
                           decodedFrames: frames, bytes: bytes, transfer: transfer)
    }

    static func generator(_ url: URL) -> AVAssetImageGenerator {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        gen.maximumSize = CGSize(width: 480, height: 480)
        return gen
    }

    static func frame(_ gen: AVAssetImageGenerator, at t: Double) async throws -> CGImage {
        try await gen.image(at: .mt(t)).image
    }

    /// Rec. 709 luma of the frame's average colour, 0...1.
    static func luma(_ image: CGImage) -> Double {
        let c = TestMedia.meanColor(image)
        return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
    }

    /// Peak RMS of 16-bit mono PCM in a window of the file's mixed audio.
    static func rms(_ url: URL, from start: Double, to end: Double) async throws -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return 0 }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: .mt(start), end: .mt(end))
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 44_100,
        ])
        reader.add(out)
        reader.startReading()
        var sum = 0.0, n = 0
        while let sample = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var pointer: UnsafeMutablePointer<Int8>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer)
            guard let pointer else { continue }
            let count = length / 2
            pointer.withMemoryRebound(to: Int16.self, capacity: count) { p in
                for i in 0..<count { let v = Double(p[i]) / 32_768; sum += v * v }
            }
            n += count
        }
        return n == 0 ? 0 : (sum / Double(n)).squareRoot()
    }
}

/// Resident memory of this process (the figure jetsam uses), sampled while heavy work runs.
final class QAMemory: @unchecked Sendable {
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private let lock = NSLock()
    private var peakValue = 0.0
    private var running = true
    let startMB = QAMemory.footprintMB()

    init() {
        Thread.detachNewThread { [weak self] in
            while let self, self.isRunning {
                let v = QAMemory.footprintMB()
                self.lock.lock(); self.peakValue = max(self.peakValue, v); self.lock.unlock()
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    /// Stops sampling and returns the peak in MB.
    func stop() -> Double {
        lock.lock(); running = false; let p = max(peakValue, QAMemory.footprintMB()); lock.unlock()
        return p
    }
}

/// An editor on a fresh library, with helpers to wait for its background work.
@MainActor
struct QAEditor {
    let library: ProjectLibrary
    let model: EditorModel

    static func make(aspect: AspectRatio = .portrait9x16) throws -> QAEditor {
        let library = ProjectLibrary(store: ProjectStore(root: TestMedia.tempDir()))
        let project = try library.create(name: "QA", aspect: aspect)
        return QAEditor(library: library, model: EditorModel(project: project, library: library))
    }

    /// Imports through the editor (the real Files path) and waits until the clips are on the timeline.
    func importFiles(_ names: [String], to target: EditorModel.ImportTarget, file: StaticString = #filePath, line: UInt = #line) async throws {
        let urls = try names.map { try QAFixtures.url($0) }
        model.importFiles(urls, to: target)
        try await waitIdle(timeout: 240, file: file, line: line)
    }

    func waitIdle(timeout: Double = 120, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await QAWait.until(timeout: timeout, "editor work (\(model.busy?.title ?? "-"))", file: file, line: line) {
            model.busy == nil && !model.lutImporting
        }
    }

    /// Waits for the preview to be built for the current project.
    func waitPreview(file: StaticString = #filePath, line: UInt = #line) async throws {
        try await QAWait.until(timeout: 120, "preview", file: file, line: line) {
            model.playback.player.currentItem != nil && abs(model.playback.duration - model.project.duration) < 0.05 && !model.playback.isPreparing
        }
        try await Task.sleep(nanoseconds: 300_000_000)
    }

    func seek(_ t: Double) async throws {
        try await waitPreview()
        model.playback.seek(to: t, precise: true)
        try await Task.sleep(nanoseconds: 300_000_000)
    }

    /// Trims every main clip to at most `seconds` (keeps exports short).
    func trimMain(to seconds: Double) {
        model.edit("QA trim") { p in
            for i in p.mainTrack.indices where !p.mainTrack[i].isPhoto {
                p.mainTrack[i].sourceDuration = TimeMath.quantize(min(seconds, p.mainTrack[i].sourceDuration))
            }
            for i in p.mainTrack.indices where p.mainTrack[i].isPhoto { p.mainTrack[i].sourceDuration = seconds }
            return true
        }
    }
}

enum QAWait {
    @MainActor
    static func until(timeout: Double, _ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end {
                XCTFail("Timed out after \(Int(timeout)) s waiting for \(what)", file: file, line: line)
                throw NSError(domain: "qa", code: 2, userInfo: [NSLocalizedDescriptionKey: "timeout: \(what)"])
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}

/// Exports a project with the real builder and exporter, then inspects the file.
enum QAExport {
    @discardableResult
    static func run(_ project: Project, store: ProjectStore, settings: ExportSettings, name: String) async throws -> (URL, ExportFacts, Double) {
        let s = ExportCapabilities.supported(settings)
        let memory = QAMemory()
        let started = Date()
        let built = try await CompositionBuilder.build(project, store: store, purpose: .export(s))
        let out = TestMedia.tempDir().appendingPathComponent("\(name).mp4")
        try await VideoExporter().export(built, settings: s, to: out)
        let seconds = Date().timeIntervalSince(started)
        let peak = memory.stop()
        let facts = try await ExportInspector.inspect(out)
        QAReport.record("export-\(name)", [
            "settings": "\(s.resolution.title) \(s.fps) \(s.codec.title)", "facts": facts.description,
            "seconds": seconds, "peakMB": peak, "startMB": memory.startMB, "projectDuration": project.duration,
        ])
        return (out, facts, peak)
    }

    /// Checks the facts against the settings and the project.
    static func check(_ facts: ExportFacts, project: Project, settings: ExportSettings, expectAudio: Bool,
                      file: StaticString = #filePath, line: UInt = #line) {
        let s = ExportCapabilities.supported(settings)
        let expected = project.canvas.aspect.renderSize(shortSide: s.resolution.shortSide)
        XCTAssertEqual(facts.size, expected, "size", file: file, line: line)
        XCTAssertEqual(facts.duration, project.duration, accuracy: 1.0 / Double(s.fps) + 0.05, "duration", file: file, line: line)
        XCTAssertEqual(facts.fps, Double(s.fps), accuracy: 1.5, "frame rate", file: file, line: line)
        XCTAssertEqual(facts.codec, s.codec == .hevc ? "hvc1" : "avc1", "codec", file: file, line: line)
        XCTAssertEqual(facts.hasAudio, expectAudio, "audio track", file: file, line: line)
        let frames = Double(facts.decodedFrames)
        XCTAssertEqual(frames, project.duration * Double(s.fps), accuracy: Double(s.fps) * 0.1 + 2, "decoded frames", file: file, line: line)
    }
}
