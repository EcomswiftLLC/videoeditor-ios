import Foundation
import AVFoundation
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ImageIO

/// What an import produced: the new media (add them to `project.media`) and plain messages for anything skipped.
struct MediaImportResult {
    var assets: [MediaAsset] = []
    var failures: [String] = []
}

/// A movie handed over by PhotosPicker as a file (no loading into memory).
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MontaraImport", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = dir.appendingPathComponent("\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}

/// Copies videos, photos and audio into a project's media folder and reads what the editor needs to know about them.
enum MediaImporter {
    /// Photos larger than this on the long side are scaled down on import.
    static let maxPhotoPixels = 4096
    static let audioExtensions: Set<String> = ["m4a", "mp3", "wav", "aac", "aif", "aiff", "caf"]

    enum Kind { case video, photo, audio }

    // MARK: PhotosPicker

    /// Imports PhotosPicker selections (videos and photos) in order.
    static func importPickerItems(_ items: [PhotosPickerItem], into projectID: UUID, store: ProjectStore) async -> MediaImportResult {
        var result = MediaImportResult()
        for (n, item) in items.enumerated() {
            let label = "Item \(n + 1)"
            let isMovie = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
            do {
                if isMovie {
                    guard let movie = try await item.loadTransferable(type: PickedMovie.self) else {
                        throw MTEngineError.unreadableMedia(label)
                    }
                    defer { try? FileManager.default.removeItem(at: movie.url) }
                    let name = "Video \(n + 1)"
                    let asset = try await importLocalFile(movie.url, kind: .video, displayName: name, into: projectID, store: store, move: true)
                    result.assets.append(asset)
                } else {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw MTEngineError.unreadableMedia(label) }
                    let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
                    let asset = try importPhotoData(data, ext: ext, displayName: "Photo \(n + 1)", into: projectID, store: store)
                    result.assets.append(asset)
                }
            } catch {
                result.failures.append(MTEngineError.describe(error))
            }
        }
        return result
    }

    // MARK: Files

    /// Imports files picked in Files (security-scoped URLs). `audioOnly` treats every file as music or sound.
    static func importFiles(_ urls: [URL], into projectID: UUID, store: ProjectStore, audioOnly: Bool = false) async -> MediaImportResult {
        var result = MediaImportResult()
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let kind: Kind = try audioOnly ? .audio : kindOf(url)
                let name = url.deletingPathExtension().lastPathComponent
                // Read through a coordinator so files still downloading from iCloud arrive complete.
                let local = try coordinatedCopy(url)
                defer { try? FileManager.default.removeItem(at: local) }
                let asset: MediaAsset
                if kind == .photo {
                    let data = try Data(contentsOf: local)
                    asset = try importPhotoData(data, ext: url.pathExtension, displayName: name, into: projectID, store: store)
                } else {
                    asset = try await importLocalFile(local, kind: kind, displayName: name, into: projectID, store: store, move: true)
                }
                result.assets.append(asset)
            } catch {
                result.failures.append(MTEngineError.describe(error))
            }
        }
        return result
    }

    static func kindOf(_ url: URL) throws -> Kind {
        let ext = url.pathExtension.lowercased()
        if audioExtensions.contains(ext) { return .audio }
        guard let type = UTType(filenameExtension: ext) else { throw MTEngineError.unsupportedFile(url.lastPathComponent) }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .image) { return .photo }
        if type.conforms(to: .audio) { return .audio }
        throw MTEngineError.unsupportedFile(url.lastPathComponent)
    }

    private static func coordinatedCopy(_ url: URL) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("MontaraImport", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(UUID().uuidString).\(url.pathExtension.isEmpty ? "dat" : url.pathExtension)")
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [.withoutChanges], error: &coordError) { readURL in
            do { try FileManager.default.copyItem(at: readURL, to: dest) } catch { copyError = error }
        }
        if coordError != nil || copyError != nil {
            if hasLowSpace(needed: fileSize(url)) { throw MTEngineError.notEnoughSpace }
            throw MTEngineError.copyFailed(url.lastPathComponent)
        }
        return dest
    }

    // MARK: Core

    /// Copies (or moves) a local video or audio file into media/ and probes it.
    static func importLocalFile(_ url: URL, kind: Kind, displayName: String, into projectID: UUID, store: ProjectStore, move: Bool = false) async throws -> MediaAsset {
        try store.prepare(projectID)
        if hasLowSpace(needed: fileSize(url)) { throw MTEngineError.notEnoughSpace }
        let ext = url.pathExtension.isEmpty ? (kind == .audio ? "m4a" : "mov") : url.pathExtension
        let fileName = store.uniqueMediaFileName(projectID, ext: ext)
        let dest = store.mediaFolder(projectID).appendingPathComponent(fileName)
        do {
            if move { try FileManager.default.moveItem(at: url, to: dest) } else { try FileManager.default.copyItem(at: url, to: dest) }
            ProjectStore.touch(dest)
        } catch {
            throw MTEngineError.copyFailed(displayName)
        }
        do {
            var asset = try await probe(dest, kind: kind, displayName: displayName)
            asset.fileName = fileName
            return asset
        } catch {
            try? FileManager.default.removeItem(at: dest)
            throw error
        }
    }

    /// Stores photo data as JPEG/HEIC/PNG in media/, scaling down anything above `maxPhotoPixels`.
    static func importPhotoData(_ data: Data, ext: String, displayName: String, into projectID: UUID, store: ProjectStore) throws -> MediaAsset {
        try store.prepare(projectID)
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double, let h = props[kCGImagePropertyPixelHeight] as? Double else {
            throw MTEngineError.unsupportedFile(displayName)
        }
        let orientation = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        var size = orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        let lower = ext.lowercased()
        let keepOriginal = max(w, h) <= Double(maxPhotoPixels) && ["jpg", "jpeg", "heic", "heif", "png"].contains(lower)
        let fileName: String
        let out: Data
        if keepOriginal {
            fileName = store.uniqueMediaFileName(projectID, ext: lower == "jpeg" ? "jpg" : lower)
            out = data
        } else {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPhotoPixels,
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary),
                  let jpeg = ImageFiles.jpegData(image, quality: 0.92) else { throw MTEngineError.unsupportedFile(displayName) }
            size = CGSize(width: image.width, height: image.height)
            fileName = store.uniqueMediaFileName(projectID, ext: "jpg")
            out = jpeg
        }
        if hasLowSpace(needed: Int64(out.count)) { throw MTEngineError.notEnoughSpace }
        do {
            try out.write(to: store.mediaFolder(projectID).appendingPathComponent(fileName), options: .atomic)
        } catch {
            throw MTEngineError.notEnoughSpace
        }
        return MediaAsset(kind: .photo, fileName: fileName, displayName: displayName, duration: 0,
                          pixelWidth: Double(size.width), pixelHeight: Double(size.height), hasAudio: false, frameRate: 30)
    }

    /// Reads duration, display size (rotation applied), frame rate and whether there is sound.
    static func probe(_ url: URL, kind: Kind, displayName: String) async throws -> MediaAsset {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let protected: Bool
        let duration: CMTime
        do {
            protected = try await asset.load(.hasProtectedContent)
            duration = try await asset.load(.duration)
        } catch {
            throw MTEngineError.unreadableMedia(displayName)
        }
        if protected { throw MTEngineError.protectedMedia(displayName) }
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let seconds = duration.isNumeric ? duration.seconds : 0
        switch kind {
        case .audio:
            guard !audioTracks.isEmpty else { throw MTEngineError.noAudioTrack(displayName) }
            guard seconds > 0.05 else { throw MTEngineError.unreadableMedia(displayName) }
            return MediaAsset(kind: .audio, fileName: url.lastPathComponent, displayName: displayName,
                              duration: TimeMath.quantize(seconds), hasAudio: true)
        case .video, .photo:
            guard let track = try? await asset.loadTracks(withMediaType: .video).first else { throw MTEngineError.noVideoTrack(displayName) }
            let (natural, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
            let display = CGRect(origin: .zero, size: natural).applying(transform).size
            guard seconds > 0.05 else { throw MTEngineError.unreadableMedia(displayName) }
            let playable = (try? await asset.load(.isPlayable)) ?? true
            guard playable else { throw MTEngineError.unreadableMedia(displayName) }
            return MediaAsset(kind: .video, fileName: url.lastPathComponent, displayName: displayName,
                              duration: TimeMath.quantize(seconds), pixelWidth: abs(Double(display.width)), pixelHeight: abs(Double(display.height)),
                              hasAudio: !audioTracks.isEmpty, frameRate: fps > 1 ? Double(fps) : 30)
        }
    }

    // MARK: Space

    static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// True when copying `needed` bytes would leave less than 100 MB free.
    static func hasLowSpace(needed: Int64) -> Bool {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let free = values.volumeAvailableCapacityForImportantUsage else { return false }
        return free < needed + 100_000_000
    }
}
