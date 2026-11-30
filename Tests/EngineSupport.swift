import XCTest
import AVFoundation
import CoreImage
import UniformTypeIdentifiers
@testable import Montara

/// Media generated inside the tests (no bundled fixtures).
enum TestMedia {
    static func tempDir(_ name: String = UUID().uuidString) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MontaraTests/\(name)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A colour ramp over time: frame 0 is red, the last frame is blue.
    static func ramp(_ frame: Int, _ count: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let t = count > 1 ? Double(frame) / Double(count - 1) : 0
        return (UInt8((1 - t) * 255), 40, UInt8(t * 255))
    }

    /// Writes an H.264 .mov with solid-colour frames.
    /// `frameTimes` (seconds, ascending) makes a variable-frame-rate clip ending at `seconds`.
    static func makeVideo(at url: URL, width: Int = 320, height: Int = 240, fps: Int = 30, seconds: Double = 2,
                          frameTimes: [Double]? = nil,
                          color: (Int, Int) -> (r: UInt8, g: UInt8, b: UInt8) = TestMedia.ramp) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let count = frameTimes?.count ?? Int((seconds * Double(fps)).rounded())
        for i in 0..<count {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey as String: [String: String]()] as CFDictionary, &pb)
            guard let buffer = pb else { throw NSError(domain: "test", code: 1) }
            let c = color(i, count)
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
                let p = base.assumingMemoryBound(to: UInt8.self)
                for y in 0..<height {
                    for x in 0..<width {
                        let o = y * rowBytes + x * 4
                        p[o] = c.b; p[o + 1] = c.g; p[o + 2] = c.r; p[o + 3] = 255
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let pts = frameTimes.map { CMTime(seconds: $0[i], preferredTimescale: 600) } ?? CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: pts))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: frameTimes != nil ? CMTime(seconds: seconds, preferredTimescale: 600)
                                                          : CMTime(value: CMTimeValue(count), timescale: CMTimeScale(fps)))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "test video: \(String(describing: writer.error))")
    }

    /// 16-bit mono PCM WAV. `sample(i)` returns -1...1.
    static func makeWAV(at url: URL, seconds: Double, sampleRate: Int = 44_100, sample: (Int) -> Double) throws {
        let n = Int(seconds * Double(sampleRate))
        var data = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + n * 2))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(UInt32(n * 2))
        var pcm = [Int16](repeating: 0, count: n)
        for i in 0..<n { pcm[i] = Int16((sample(i).clamped(-1, 1) * 32_000).rounded()) }
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
    }

    /// A click every `interval` seconds starting at `first` (short decaying bursts).
    static func clickTrack(at url: URL, seconds: Double, first: Double, interval: Double) throws -> [Double] {
        let rate = 44_100
        var clicks: [Double] = []
        var t = first
        while t < seconds - 0.05 { clicks.append(t); t += interval }
        let starts = clicks.map { Int($0 * Double(rate)) }
        try makeWAV(at: url, seconds: seconds, sampleRate: rate) { i in
            for s in starts where i >= s && i < s + 2_000 {
                let k = Double(i - s)
                return sin(k * 0.35) * exp(-k / 400)
            }
            return 0
        }
        return clicks
    }

    static func pngData(width: Int, height: Int) -> Data? {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func meanColor(_ image: CGImage) -> (r: Double, g: Double, b: Double) {
        FrameRenderer.shared.averageColor(CIImage(cgImage: image))
    }

    /// Sum of alpha over all pixels, 0...1 average.
    static func meanAlpha(_ image: CGImage) -> Double {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return 0 }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let p = data.assumingMemoryBound(to: UInt8.self)
        var sum = 0
        for i in 0..<(w * h) { sum += Int(p[i * 4 + 3]) }
        return Double(sum) / Double(w * h * 255)
    }
}

/// A project folder in a temp store with one generated clip already imported.
struct TestProjectFixture {
    let store: ProjectStore
    var project: Project
    let video: MediaAsset

    static func make(seconds: Double = 2) async throws -> TestProjectFixture {
        let store = ProjectStore(root: TestMedia.tempDir())
        var project = Project(name: "Test")
        let src = TestMedia.tempDir().appendingPathComponent("source.mov")
        try await TestMedia.makeVideo(at: src, seconds: seconds)
        let video = try await MediaImporter.importLocalFile(src, kind: .video, displayName: "Source", into: project.id, store: store)
        project.media.append(video)
        try store.write(project)
        return TestProjectFixture(store: store, project: project, video: video)
    }
}
