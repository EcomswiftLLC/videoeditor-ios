import Foundation
import AVFoundation
import UIKit
import ImageIO
import UniformTypeIdentifiers

/// Where projects live on disk. A plain value (safe to pass to any thread):
/// `<root>/<uuid>/{project.json, media/, luts/, thumb.jpg}`. The default root is
/// `Application Support/Montara/Projects`; tests pass a temporary folder.
struct ProjectStore: Equatable {
    let root: URL

    static var defaultRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Montara/Projects", isDirectory: true)
    }

    static let `default` = ProjectStore(root: ProjectStore.defaultRoot)

    init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func projectFile(_ id: UUID) -> URL { folder(id).appendingPathComponent("project.json") }
    func mediaFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("media", isDirectory: true) }
    func lutFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("luts", isDirectory: true) }
    func thumbnailURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("thumb.jpg") }

    func mediaURL(for asset: MediaAsset, in projectID: UUID) -> URL {
        mediaFolder(projectID).appendingPathComponent(asset.fileName)
    }

    func lutURL(for lut: LUTAsset, in projectID: UUID) -> URL {
        lutFolder(projectID).appendingPathComponent(lut.fileName)
    }

    /// Creates the folders of a project (idempotent).
    func prepare(_ id: UUID) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: mediaFolder(id), withIntermediateDirectories: true)
        try fm.createDirectory(at: lutFolder(id), withIntermediateDirectories: true)
    }

    /// A file name inside media/ that is not taken yet, keeping the extension.
    func uniqueMediaFileName(_ id: UUID, ext: String) -> String {
        let clean = ext.isEmpty ? "dat" : ext.lowercased()
        return "\(UUID().uuidString).\(clean)"
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }

    /// Reads and repairs a project. Throws `projectDamaged` when the JSON cannot be decoded.
    func read(_ id: UUID) throws -> Project {
        let url = projectFile(id)
        guard FileManager.default.fileExists(atPath: url.path) else { throw MTEngineError.projectNotFound }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw MTEngineError.projectDamaged("Project") }
        do {
            var p = try JSONDecoder().decode(Project.self, from: data)
            p.id = id
            p.normalize()
            return p
        } catch {
            throw MTEngineError.projectDamaged(Self.guessName(from: data) ?? "Project")
        }
    }

    /// Writes atomically (a crash mid-write leaves the previous file intact).
    func write(_ project: Project) throws {
        try prepare(project.id)
        let data = try Self.encoder().encode(project)
        do {
            try data.write(to: projectFile(project.id), options: [.atomic])
        } catch {
            if MTEngineError.describe(error) == MTEngineError.notEnoughSpace.errorDescription { throw MTEngineError.notEnoughSpace }
            throw MTEngineError.saveFailed
        }
    }

    /// Marks a file copied or moved into media/ or luts/ as new (copies keep the source's old date, which would make
    /// the age-limited orphan sweep treat a fresh import as old).
    static func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    /// Deletes files in media/ and luts/ that no asset of `project` refers to (undone imports, reversed copies,
    /// freeze frames, voiceovers) and leftover `.reverse-*` work folders. Only files older than `minimumAge` seconds
    /// are touched, so a file being imported right now is never removed. Returns how many items were deleted.
    @discardableResult
    func removeOrphanFiles(of project: Project, minimumAge: TimeInterval = 0, now: Date = Date()) -> Int {
        let fm = FileManager.default
        var removed = 0
        func sweep(_ folder: URL, keep: Set<String>) {
            let keys: [URLResourceKey] = [.contentModificationDateKey]
            guard let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: []) else { return }
            for item in items where !keep.contains(item.lastPathComponent) {
                if minimumAge > 0 {
                    let date = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    if now.timeIntervalSince(date) < minimumAge { continue }
                }
                if (try? fm.removeItem(at: item)) != nil { removed += 1 }
            }
        }
        sweep(mediaFolder(project.id), keep: Set(project.media.map(\.fileName)))
        sweep(lutFolder(project.id), keep: Set(project.luts.map(\.fileName)))
        return removed
    }

    /// Best effort: pulls "name" out of a damaged file so the list can still show it.
    static func guessName(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["name"] as? String
    }
}

/// One row on the Home screen.
struct ProjectSummary: Identifiable, Equatable {
    let id: UUID
    var name: String
    var modifiedAt: Date
    /// Seconds.
    var duration: Double
    var aspect: AspectRatio
    /// thumb.jpg in the project folder, when one exists.
    var thumbnailURL: URL?
    /// The project file could not be decoded. It is never overwritten; it can only be deleted.
    var isDamaged: Bool = false
    var clipCount: Int = 0
}

/// The projects on this device. The editor holds a `Project` value, edits it, and hands it back with `scheduleSave`.
@MainActor
final class ProjectLibrary: ObservableObject {
    @Published private(set) var projects: [ProjectSummary] = []

    let store: ProjectStore
    private let ioQueue = DispatchQueue(label: "montara.project-io", qos: .utility)
    private var pending: [UUID: Project] = [:]
    private var pendingWork: [UUID: DispatchWorkItem] = [:]
    private var damaged: Set<UUID> = []
    private var thumbSignatures: [UUID: String] = [:]
    /// Per-project save counter: only the newest save's result may restore an unsaved copy.
    private var saveSequence: [UUID: Int] = [:]
    /// Pending copies put back after a failed save, with the save number they came from.
    private var restoredFromSave: [UUID: Int] = [:]
    /// The copy being written right now, with its save number: until the write is done it is newer than the file,
    /// so `load` returns it (reopening a project during a slow write must never show the older file).
    private var inFlight: [UUID: (sequence: Int, project: Project)] = [:]
    private var deletedIDs: Set<UUID> = []
    /// Projects open in the editor (the launch sweep never touches them). Read from the sweep queue.
    private let openIDs = LockedIDs()
    private let sweepQueue = DispatchQueue(label: "montara.orphan-sweep", qos: .background)
    /// A plain message when the last save failed (for example, not enough storage). Nil after a save succeeds.
    /// The unsaved copy is kept and written again by the next save, autosave or `flushPendingSaves()`.
    @Published private(set) var lastSaveError: String?
    /// Seconds between the last edit and the autosave.
    static let autosaveDelay: TimeInterval = 0.8
    /// Orphan files younger than this are left alone at launch (an import may be writing them).
    nonisolated static let launchSweepMinimumAge: TimeInterval = 10 * 60

    init(store: ProjectStore = .default) {
        self.store = store
        reload()
        sweepOrphansAtLaunch()
    }

    /// Removes files no project refers to any more (never in a damaged project or one open in the editor).
    /// Runs on its own background queue, so saves (and `flushPendingSaves`) never wait for it.
    private func sweepOrphansAtLaunch() {
        let store = self.store
        let ids = projects.filter { !$0.isDamaged }.map(\.id)
        let age = Self.launchSweepMinimumAge
        let open = openIDs
        sweepQueue.async {
            for id in ids where !open.contains(id) {
                guard let p = try? store.read(id) else { continue }
                store.removeOrphanFiles(of: p, minimumAge: age)
            }
        }
    }

    /// The editor calls these when it opens and closes a project.
    func editorOpened(_ id: UUID) { openIDs.insert(id) }
    func editorClosed(_ id: UUID) { openIDs.remove(id) }

    // MARK: Listing

    /// Re-reads every project folder (cheap: one small JSON per project).
    func reload() {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: store.root, includingPropertiesForKeys: nil)) ?? []
        var list: [ProjectSummary] = []
        var damagedNow: Set<UUID> = []
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            guard fm.fileExists(atPath: store.projectFile(id).path) else { continue }
            do {
                let p = try store.read(id)
                list.append(summary(for: p))
            } catch let MTEngineError.projectDamaged(name) {
                damagedNow.insert(id)
                let attrs = try? fm.attributesOfItem(atPath: store.projectFile(id).path)
                let date = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
                list.append(ProjectSummary(id: id, name: name, modifiedAt: date, duration: 0, aspect: .portrait9x16,
                                           thumbnailURL: nil, isDamaged: true))
            } catch {
                continue
            }
        }
        damaged = damagedNow
        projects = list.sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private func summary(for p: Project) -> ProjectSummary {
        let thumb = store.thumbnailURL(p.id)
        return ProjectSummary(id: p.id, name: p.name, modifiedAt: p.modifiedAt, duration: p.duration, aspect: p.canvas.aspect,
                              thumbnailURL: FileManager.default.fileExists(atPath: thumb.path) ? thumb : nil,
                              isDamaged: false, clipCount: p.mainTrack.count + p.overlays.count)
    }

    private func upsert(_ s: ProjectSummary) {
        if let i = projects.firstIndex(where: { $0.id == s.id }) { projects[i] = s } else { projects.append(s) }
        projects.sort { $0.modifiedAt > $1.modifiedAt }
    }

    func isDamaged(_ id: UUID) -> Bool { damaged.contains(id) }

    // MARK: Create / load / save

    /// A new empty project, saved immediately.
    func create(name: String, aspect: AspectRatio) throws -> Project {
        var p = Project(name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Self.defaultName() : name)
        p.canvas.aspect = aspect
        try store.write(p)
        upsert(summary(for: p))
        return p
    }

    static func defaultName(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "d MMM, HH:mm"
        return "Project \(f.string(from: date))"
    }

    /// Loads and repairs (`normalize()`) a project. A pending unsaved copy wins over the file.
    func load(_ id: UUID) throws -> Project {
        if let p = pending[id] { return p }
        if let f = inFlight[id] { return f.project }
        do {
            return try store.read(id)
        } catch {
            if case MTEngineError.projectDamaged = error { damaged.insert(id); reload() }
            throw error
        }
    }

    /// Saves now (the write runs off the main thread, atomically). Damaged projects are never overwritten.
    func save(_ project: Project) {
        guard !damaged.contains(project.id), !deletedIDs.contains(project.id) else { return }
        pendingWork[project.id]?.cancel()
        pendingWork[project.id] = nil
        pending[project.id] = nil
        restoredFromSave[project.id] = nil
        let seq = (saveSequence[project.id] ?? 0) + 1
        saveSequence[project.id] = seq
        var p = project
        p.modifiedAt = Date()
        upsert(summary(for: p))
        inFlight[p.id] = (seq, p)
        let store = self.store
        let thumbKey = Self.thumbnailSignature(p)
        let needsThumb = thumbSignatures[p.id] != thumbKey || !FileManager.default.fileExists(atPath: store.thumbnailURL(p.id).path)
        thumbSignatures[p.id] = thumbKey
        ioQueue.async { [weak self] in
            do {
                try store.write(p)
                Task { @MainActor in self?.saveFinished(p, sequence: seq, error: nil) }
            } catch {
                Task { @MainActor in self?.saveFinished(p, sequence: seq, error: error) }
            }
        }
        if needsThumb {
            Task.detached(priority: .utility) { [weak self] in
                let ok = await ProjectThumbnailer.write(project: p, store: store)
                if ok { await self?.thumbnailUpdated(p.id) }
            }
        }
    }

    private func saveFinished(_ p: Project, sequence: Int, error: Error?) {
        // A project deleted meanwhile stays deleted.
        guard !deletedIDs.contains(p.id) else { return }
        let newest = sequence == saveSequence[p.id]
        if inFlight[p.id]?.sequence == sequence { inFlight[p.id] = nil }
        if let error {
            lastSaveError = MTEngineError.describe(error)
            // Keep the copy for the next attempt, but only when it is the newest save and no newer edit is waiting:
            // an older failed save must never come back over newer edits.
            if newest && pending[p.id] == nil {
                pending[p.id] = p
                restoredFromSave[p.id] = sequence
            }
        } else {
            if newest { lastSaveError = nil }
            // A copy restored from an older failed save is now superseded by what was written.
            if let restored = restoredFromSave[p.id], restored <= sequence {
                pending[p.id] = nil
                restoredFromSave[p.id] = nil
            }
        }
    }

    /// True while an unsaved copy is waiting.
    func hasPendingSave(_ id: UUID) -> Bool { pending[id] != nil }

    private func thumbnailUpdated(_ id: UUID) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].thumbnailURL = store.thumbnailURL(id)
        // Re-publish so views reload the image.
        objectWillChange.send()
    }

    /// Coalesced autosave: writes `autosaveDelay` seconds after the last call for this project.
    func scheduleSave(_ project: Project) {
        guard !damaged.contains(project.id), !deletedIDs.contains(project.id) else { return }
        pending[project.id] = project
        restoredFromSave[project.id] = nil
        pendingWork[project.id]?.cancel()
        let id = project.id
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, let p = self.pending[id] else { return }
                self.save(p)
            }
        }
        pendingWork[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.autosaveDelay, execute: work)
    }

    /// Writes every pending autosave now (going to the background, closing the editor).
    func flushPendingSaves() {
        for p in pending.values { save(p) }
        // Wait for the writes so a suspension right after cannot lose them.
        ioQueue.sync {}
    }

    // MARK: Manage

    func delete(_ id: UUID) {
        pendingWork[id]?.cancel()
        pendingWork[id] = nil
        pending[id] = nil
        restoredFromSave[id] = nil
        inFlight[id] = nil
        deletedIDs.insert(id)
        damaged.remove(id)
        projects.removeAll { $0.id == id }
        let folder = store.folder(id)
        ioQueue.async { try? FileManager.default.removeItem(at: folder) }
    }

    /// Copies the project folder (media included) under a new id. Returns the copy.
    @discardableResult
    func duplicate(_ id: UUID) throws -> Project {
        flushPendingSaves()
        var p = try store.read(id)
        let newID = UUID()
        let fm = FileManager.default
        do {
            try fm.copyItem(at: store.folder(id), to: store.folder(newID))
        } catch {
            try? fm.removeItem(at: store.folder(newID))
            throw MTEngineError.notEnoughSpace
        }
        p.id = newID
        p.name = Self.copyName(p.name)
        p.createdAt = Date()
        p.modifiedAt = Date()
        try store.write(p)
        upsert(summary(for: p))
        return p
    }

    static func copyName(_ name: String) -> String {
        name.hasSuffix(" copy") ? name : name + " copy"
    }

    func rename(_ id: UUID, to name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var p = try load(id)
        p.name = trimmed
        save(p)
    }

    func mediaURL(for asset: MediaAsset, in projectID: UUID) -> URL { store.mediaURL(for: asset, in: projectID) }

    /// Deletes media files no clip uses any more and drops them from the project. Call only when the editor closes
    /// (after clearing undo history), never on save, so undo can always bring a deleted clip back.
    @discardableResult
    func purgeUnusedMedia(_ project: Project) -> Project {
        guard !damaged.contains(project.id) else { return project }
        var p = project
        let unused = p.unusedMediaIDs
        let store = self.store
        if !unused.isEmpty {
            p.media.removeAll { unused.contains($0.id) }
            save(p)
        }
        // Runs after the save above (same serial queue): also removes files no asset refers to at all. Files younger
        // than 10 minutes are kept, so work that finished while the editor was closing never loses its file.
        let snapshot = p
        let age = Self.launchSweepMinimumAge
        ioQueue.async { store.removeOrphanFiles(of: snapshot, minimumAge: age) }
        return p
    }

    /// Bytes used by a project folder (for a settings or info line).
    nonisolated static func folderSize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e {
            total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    nonisolated static func thumbnailSignature(_ p: Project) -> String {
        guard let c = p.mainTrack.first else { return "empty-\(p.overlays.count)" }
        return "\(c.mediaID)-\(c.sourceStart)-\(c.visual.lookID ?? "")-\(c.visual.quarterTurns)-\(p.canvas.aspect.rawValue)"
    }
}

/// Writes thumb.jpg from the first frame of the first visual clip.
enum ProjectThumbnailer {
    static func write(project p: Project, store: ProjectStore) async -> Bool {
        let visual: (MediaAsset, Double)? = {
            if let c = p.mainTrack.first, let a = p.asset(c.mediaID) { return (a, c.isPhoto ? 0 : c.sourceStart) }
            for o in p.overlays { if let c = o.clip, let a = p.asset(c.mediaID) { return (a, c.isPhoto ? 0 : c.sourceStart) } }
            return nil
        }()
        guard let found = visual else { return false }
        let asset = found.0, time = found.1
        let url = store.mediaURL(for: asset, in: p.id)
        let image: CGImage?
        if asset.kind == .photo {
            image = ImageFiles.downsampled(url, maxPixel: 480)
        } else {
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 480)
            image = try? await gen.image(at: CMTime(seconds: time + 0.05, preferredTimescale: 600)).image
        }
        guard let image, let data = ImageFiles.jpegData(image, quality: 0.8) else { return false }
        return (try? data.write(to: store.thumbnailURL(p.id), options: .atomic)) != nil
    }
}

/// Small ImageIO helpers (thread safe).
enum ImageFiles {
    /// Decodes at most `maxPixel` on the long side, with the EXIF orientation applied.
    static func downsampled(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(16, maxPixel),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    /// Pixel size after the EXIF orientation.
    static func orientedSize(_ url: URL) -> CGSize? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Double, let h = props[kCGImagePropertyPixelHeight] as? Double else { return nil }
        let orientation = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        return orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    static func jpegData(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}

/// A thread-safe set of project ids.
final class LockedIDs: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: Set<UUID> = []
    func insert(_ id: UUID) { lock.lock(); ids.insert(id); lock.unlock() }
    func remove(_ id: UUID) { lock.lock(); ids.remove(id); lock.unlock() }
    func contains(_ id: UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return ids.contains(id) }
}
