import Foundation

/// The bundled sample footage (Sources/Resources/Samples). `samples.json` (optional):
/// `{"title": "...", "aspect": "9:16", "videos": [{"file": "a.mp4", "title": "Harbour"}], "photos": [{"file": "b.jpg"}],
///   "music": [{"file": "c.m4a", "title": "..."}]}` — entries may also be plain file names.
/// Without the manifest, every bundled .mp4/.mov/.jpg/.m4a in Samples is used.
struct SampleManifest: Equatable {
    struct Item: Equatable {
        var file: String
        var title: String
    }

    var title: String = "Weekend reel"
    var aspect: AspectRatio = .portrait9x16
    var videos: [Item] = []
    var photos: [Item] = []
    var music: [Item] = []

    var isEmpty: Bool { videos.isEmpty && photos.isEmpty }

    static func parse(_ data: Data) -> SampleManifest? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var m = SampleManifest()
        if let t = obj["title"] as? String, !t.isEmpty { m.title = t }
        if let a = obj["aspect"] as? String, let aspect = AspectRatio(rawValue: a) { m.aspect = aspect }
        func items(_ key: String) -> [Item] {
            guard let list = obj[key] as? [Any] else { return [] }
            return list.compactMap { entry in
                if let s = entry as? String { return Item(file: s, title: (s as NSString).deletingPathExtension) }
                if let d = entry as? [String: Any], let f = d["file"] as? String {
                    return Item(file: f, title: (d["title"] as? String) ?? (f as NSString).deletingPathExtension)
                }
                return nil
            }
        }
        m.videos = items("videos")
        m.photos = items("photos")
        m.music = items("music")
        return m
    }
}

/// Builds the sample project (also used for the store captures): several clips with transitions, a look, a title,
/// a sticker, a picture in picture and music with beat markers.
enum SampleProject {
    static func url(for file: String, bundle: Bundle = .main) -> URL? {
        let name = (file as NSString).deletingPathExtension, ext = (file as NSString).pathExtension
        return bundle.url(forResource: name, withExtension: ext, subdirectory: "Samples") ?? bundle.url(forResource: name, withExtension: ext)
    }

    static func manifest(bundle: Bundle = .main) -> SampleManifest {
        if let manifestURL = Self.url(for: "samples.json", bundle: bundle), let data = try? Data(contentsOf: manifestURL), let m = SampleManifest.parse(data) {
            var checked = m
            checked.videos = m.videos.filter { Self.url(for: $0.file, bundle: bundle) != nil }
            checked.photos = m.photos.filter { Self.url(for: $0.file, bundle: bundle) != nil }
            checked.music = m.music.filter { Self.url(for: $0.file, bundle: bundle) != nil }
            return checked
        }
        var m = SampleManifest()
        func scan(_ exts: [String]) -> [SampleManifest.Item] {
            exts.flatMap { ext -> [URL] in
                (bundle.urls(forResourcesWithExtension: ext, subdirectory: "Samples") ?? [])
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { SampleManifest.Item(file: $0.lastPathComponent, title: $0.deletingPathExtension().lastPathComponent) }
        }
        m.videos = scan(["mp4", "mov", "m4v"])
        m.photos = scan(["jpg", "jpeg", "heic", "png"])
        m.music = scan(["m4a", "mp3", "wav", "aac"])
        return m
    }

    static var isAvailable: Bool { !manifest().isEmpty }

    /// Creates and saves the sample project. Throws `samplesMissing` when the build has no sample footage.
    @MainActor
    static func make(in library: ProjectLibrary, bundle: Bundle = .main) async throws -> Project {
        let m = manifest(bundle: bundle)
        guard !m.isEmpty else { throw MTEngineError.samplesMissing }
        var project = try library.create(name: m.title, aspect: m.aspect)
        let store = library.store
        do {
            project = try await populate(project, manifest: m, store: store, bundle: bundle)
        } catch {
            library.delete(project.id)
            throw error
        }
        library.save(project)
        return project
    }

    /// Fills an existing empty project (the store captures and tests call this directly).
    static func populate(_ base: Project, manifest m: SampleManifest, store: ProjectStore, bundle: Bundle = .main) async throws -> Project {
        var p = base
        var videos: [MediaAsset] = []
        for item in m.videos.prefix(5) {
            guard let src = url(for: item.file, bundle: bundle) else { continue }
            if let a = try? await MediaImporter.importLocalFile(src, kind: .video, displayName: item.title, into: p.id, store: store) { videos.append(a) }
        }
        var photos: [MediaAsset] = []
        for item in m.photos.prefix(1) {
            guard let src = url(for: item.file, bundle: bundle), let data = try? Data(contentsOf: src) else { continue }
            if let a = try? MediaImporter.importPhotoData(data, ext: src.pathExtension, displayName: item.title, into: p.id, store: store) { photos.append(a) }
        }
        var music: MediaAsset?
        if let item = m.music.first, let src = url(for: item.file, bundle: bundle) {
            music = try? await MediaImporter.importLocalFile(src, kind: .audio, displayName: item.title, into: p.id, store: store)
        }
        guard !videos.isEmpty || !photos.isEmpty else { throw MTEngineError.samplesMissing }
        p.media = videos + photos + (music.map { [$0] } ?? [])

        // Main track: up to four video clips (about 3 s each) with a photo in the middle.
        let transitions: [TransitionKind] = [.crossDissolve, .slideLeft, .zoomIn, .circleOpen, .pushLeft]
        var main: [Clip] = []
        for (i, v) in videos.prefix(4).enumerated() {
            var c = p.makeClip(for: v)
            let length = min(3.2, max(TimeMath.minimumDuration, v.duration - 0.2))
            c.sourceStart = TimeMath.quantize(min(0.5, max(0, v.duration - length)))
            c.sourceDuration = TimeMath.quantize(length)
            c.audio.volume = 0.35
            c.visual.fit = .fill
            if i == 0 { c.visual.lookID = "velvet"; c.visual.lookIntensity = 0.8 }
            if i == 2 { c.visual.lookID = "coast" }
            if i > 0 { c.transitionIn = Transition(kind: transitions[(i - 1) % transitions.count], duration: 0.5) }
            if i == 1 {
                // A gentle push-in with keyframes.
                c.placement.setKeyframe(at: 0, value: Transform2D(scale: 1), easing: .easeInOut)
                c.placement.setKeyframe(at: c.timelineDuration, value: Transform2D(scale: 1.15), easing: .easeInOut)
            }
            main.append(c)
        }
        if let photo = photos.first {
            var c = p.makeClip(for: photo)
            c.sourceDuration = 2.5
            c.visual.fit = .fill
            c.visual.lookID = "champagne"
            c.placement.setKeyframe(at: 0, value: Transform2D(scale: 1.0), easing: .linear)
            c.placement.setKeyframe(at: 2.5, value: Transform2D(scale: 1.12), easing: .linear)
            c.transitionIn = main.isEmpty ? nil : Transition(kind: .fadeBlack, duration: 0.5)
            main.insert(c, at: min(2, main.count))
        }
        if !main.isEmpty { main[0].transitionIn = nil }
        p.mainTrack = main

        // Title, sticker and picture in picture.
        let titleFont = FontCatalog.bundled.first?.id ?? "system-bold"
        var titleStyle = TextStyle(fontID: titleFont, size: 0.065, color: .white, alignment: .center, background: .none, shadow: true)
        titleStyle.tracking = 0.02
        let titleID = p.addOverlay(.text(TextContent(text: m.title, style: titleStyle)), at: 0.3, duration: 2.6)
        _ = p.updateOverlay(titleID) { o in
            o.placement.base = Transform2D(x: 0.5, y: 0.3)
            o.animationIn = .rise
            o.animationOut = .fade
        }
        let stickerID = p.addOverlay(.sticker(StickerContent(shape: .sparkle, color: RGBA(hex: 0xF4D9A8), secondaryColor: .white)), at: 0.8, duration: 2.2)
        _ = p.updateOverlay(stickerID) { o in o.placement.base = Transform2D(x: 0.78, y: 0.2, scale: 0.18) }
        if videos.count >= 2, let pipSource = videos.last {
            var c = p.makeClip(for: pipSource)
            c.sourceDuration = TimeMath.quantize(min(2.6, pipSource.duration))
            c.audio.muted = true
            let start = min(3.4, max(0, p.duration - 3))
            let pipID = p.addOverlay(.media(c), at: start, duration: c.timelineDuration)
            _ = p.updateOverlay(pipID) { o in
                o.placement.base = Transform2D(x: 0.7, y: 0.66, scale: 0.42)
                o.animationIn = .pop
                o.animationOut = .fade
            }
        }

        // Music under the whole edit with fades and beat markers.
        if let music {
            let length = max(TimeMath.minimumDuration, min(music.duration, Timeline.mainDuration(p.mainTrack)))
            let id = p.addAudio(music, role: .music, at: 0, maxDuration: length)
            let beats = (try? await BeatDetector.detectBeats(in: store.mediaURL(for: music, in: p.id))) ?? []
            _ = p.updateAudio(id) { a in
                a.fadeIn = 0.4
                a.fadeOut = min(1.2, a.duration / 3)
                a.volume = 0.8
                a.beats = beats
            }
        }
        p.normalize()
        return p
    }
}
