# Montara engine API (for the UI)

Everything below lives in `Sources/Engine`. The model (`Sources/Model`) is unchanged except where noted at the end.
All errors are `MTEngineError` (a `LocalizedError`): show `error.localizedDescription` (or `MTEngineError.describe(error)`)
as is; the messages are plain and say what to do. Times are timeline seconds unless a name says "source".

## Storage — `ProjectLibrary.swift`

| Signature | What it does |
|---|---|
| `struct ProjectStore { let root: URL; static let default }` | Paths of a projects folder (`Application Support/Montara/Projects`); tests pass a temp root. |
| `store.folder(_:) / projectFile(_:) / mediaFolder(_:) / lutFolder(_:) / thumbnailURL(_:)` | Paths inside `<root>/<uuid>/`. |
| `store.mediaURL(for: MediaAsset, in: UUID) -> URL` | File of a media asset. |
| `store.lutURL(for: LUTAsset, in: UUID) -> URL` | File of an imported LUT. |
| `store.read(_ id:) throws -> Project` / `store.write(_:) throws` | Raw read (decodes + `normalize()`) / atomic write. Prefer the library. |
| `struct ProjectSummary { id, name, modifiedAt, duration, aspect, thumbnailURL, isDamaged, clipCount }` | One Home row. |
| `@MainActor final class ProjectLibrary: ObservableObject` | The projects on the device. |
| `init(store: ProjectStore = .default)` | Lists projects on init. |
| `@Published private(set) var projects: [ProjectSummary]` | Newest first. Damaged projects have `isDamaged == true` (offer Delete only). |
| `let store: ProjectStore` | Pass this to every engine call. |
| `func reload()` | Re-reads the folder. |
| `func create(name: String, aspect: AspectRatio) throws -> Project` | New empty project, saved. Empty name → "Project 29 Nov, 14:05". |
| `func load(_ id: UUID) throws -> Project` | Decodes and repairs; throws `projectDamaged` / `projectNotFound`. |
| `func save(_ project: Project)` | Saves now (off the main thread, atomic). Never overwrites a damaged project. |
| `@Published private(set) var lastSaveError: String?` | Plain message when the last save failed (for example "There is not enough free storage…"); nil after a successful save. The unsaved copy is kept and retried by the next save / autosave / `flushPendingSaves()`. Show it as a banner. |
| `func scheduleSave(_ project: Project)` | Coalesced autosave, 0.8 s after the last call. Call after every edit. |
| `func flushPendingSaves()` | Writes pending autosaves now (scene going to background, editor closing). |
| `func delete(_ id: UUID)` | Deletes the folder. |
| `func duplicate(_ id: UUID) throws -> Project` | Copies the folder with media; name gets " copy". |
| `func rename(_ id: UUID, to: String) throws` | Renames and saves. |
| `func purgeUnusedMedia(_ project: Project) -> Project` | Call ONLY when the editor closes (after clearing history): drops unused media, deletes every file in media/ and luts/ that no asset refers to (undone imports, reversed copies, freeze frames, voiceovers, `.reverse-*` work folders), returns the cleaned project. The same orphan sweep runs at launch for every readable project (files younger than 10 minutes are left alone; damaged projects are never touched). |
| `store.removeOrphanFiles(of: Project, minimumAge: TimeInterval = 0) -> Int` | The sweep itself (thread safe). The close-time sweep also keeps files younger than 10 minutes; imports, LUT copies and reversed copies are stamped with the current date. |
| `func editorOpened(_ id: UUID)`, `func editorClosed(_ id: UUID)` | The editor reports which project is open; the launch sweep (on its own background queue) skips it. |
| `func hasPendingSave(_ id: UUID) -> Bool` | An unsaved copy is waiting. Failed saves are numbered per project: only the newest failed save is kept for retry, never over a newer edit, and a deleted project is never saved again. |
| `func isDamaged(_ id: UUID) -> Bool` | |
| `static func defaultName(date:) -> String`, `static func folderSize(_ url:) -> Int64` | Helpers. |
| `enum ImageFiles { downsampled(_:maxPixel:), orientedSize(_:), jpegData(_:quality:) }` | ImageIO helpers (thread safe). |

## Sample project — `SampleProject.swift`

| Signature | What it does |
|---|---|
| `SampleProject.isAvailable: Bool` | True when the build bundles sample footage. |
| `@MainActor SampleProject.make(in: ProjectLibrary) async throws -> Project` | Copies bundled clips into a new saved project with transitions, looks, keyframes, a title, a sticker, a PiP and music with beat markers. Throws `samplesMissing`. |
| `SampleProject.populate(_ project:, manifest:, store:) async throws -> Project` | Same, into an existing empty project (store captures). |
| `SampleProject.manifest() -> SampleManifest` | What is bundled (`samples.json` in Resources/Samples, or a scan). |

## Import — `MediaImporter.swift`

| Signature | What it does |
|---|---|
| `struct MediaImportResult { assets: [MediaAsset]; failures: [String] }` | Add `assets` to `project.media`; show `failures` (plain messages) if not empty. |
| `MediaImporter.importPickerItems(_ items: [PhotosPickerItem], into: UUID, store:) async -> MediaImportResult` | Videos (as files, no memory load) and photos from PhotosPicker. |
| `MediaImporter.importFiles(_ urls: [URL], into:, store:, audioOnly: Bool = false) async -> MediaImportResult` | Files app URLs (security scoped). `audioOnly: true` for music / sound pickers (m4a, mp3, wav, aac, aiff, caf). |
| `MediaImporter.importLocalFile(_:kind:displayName:into:store:move:) async throws -> MediaAsset` | Lower level, one file. |
| `MediaImporter.importPhotoData(_:ext:displayName:into:store:) throws -> MediaAsset` | One photo from data (scaled to ≤ 4096 px). |
| `MediaImporter.probe(_:kind:displayName:) async throws -> MediaAsset` | Duration, display size (rotation applied), fps, hasAudio. Rejects DRM (`protectedMedia`). |

Then make clips with `project.makeClip(for:)` / `project.addAudio(_:role:at:)` as before.

## Preview — `PlaybackController.swift`

| Signature | What it does |
|---|---|
| `@MainActor final class PlaybackController: ObservableObject` | AVPlayer on the project composition. |
| `init(store: ProjectStore)` | |
| `@Published currentTime, duration: Double; isPlaying, isPreparing: Bool; errorMessage: String?; missingMedia: [String]` | Read-only state. |
| `let player: AVPlayer` | For `PlayerSurface`. |
| `func update(project: Project)` | Call with every new project value (after each edit, undo, redo). Structural changes rebuild after 0.15 s keeping the time; visual-only changes (colour, transforms, text, stickers, volume, fades, transition kind) redraw at once. |
| `func refreshFrame()` | Force-redraw the current frame (rarely needed; `update` already does it). |
| `func play() / pause() / toggle()` | Loop is off; play at the end restarts from 0. |
| `func seek(to: Double, precise: Bool = true)` | Coalesced: one seek in flight, the latest target wins. Scrub with `precise: false`, then `true` on release. |
| `func step(by frames: Int)` | ±1 frame. |
| `struct PlayerSurface: UIViewRepresentable { init(player: AVPlayer) }` | The preview picture (resizeAspect). Give it the canvas aspect ratio frame. |
| `AudioSessionManager.activatePlayback()` | Audio session `.playback` / `.moviePlayback` (plays with the silent switch on). PlaybackController calls it on every `play()` (not on init, so opening the editor never stops the person's music); VoiceoverRecorder calls it after stop/cancel. It does nothing while a voiceover records (`AudioSessionManager.isRecording`), so preview playback during a recording keeps the microphone (`.playAndRecord`, speaker and Bluetooth). |

## Composition — `CompositionBuilder.swift`, `MTCompositor.swift`, `FrameRenderer.swift`

| Signature | What it does |
|---|---|
| `enum CompositionPurpose { case preview, export(ExportSettings) }` | |
| `CompositionBuilder.build(_ project:, store:, purpose:) async throws -> BuiltComposition` | Tracks, custom-compositor video composition, audio mix. Throws `emptyProject`. |
| `CompositionBuilder.refreshed(_ built:, project:, store:, purpose:) -> BuiltComposition?` | New video composition + mix when the structure did not change (nil otherwise). |
| `CompositionBuilder.renderSize(for:purpose:) -> CGSize`, `.frameRate(for:purpose:) -> Int`, `.structureKey(_:) -> String` | |
| `struct BuiltComposition { composition, videoComposition, audioMix, duration, renderSize, frameRate, plan, missingMedia; func makePlayerItem() -> AVPlayerItem }` | |
| `FrameRenderer.shared.render(_ plan: RenderPlan, time:, frames:) -> CIImage` | One frame (the compositor uses it; store captures may too). |
| `EngineMemory.purgeAll()` | Clears every engine cache (also runs on memory warnings automatically). |

## Thumbnails and waveforms — `MediaCaches.swift`

| Signature | What it does |
|---|---|
| `ThumbnailCache.shared.thumbnail(for url: URL, isPhoto: Bool, time: Double, height: CGFloat) async -> CGImage?` | One filmstrip frame at a source time; `height` in pixels. Cached. |
| `ThumbnailCache.shared.thumbnails(for:isPhoto:times:height:) async -> [CGImage?]` | Several. |
| `struct Waveform { peaks: [Float]; peaksPerSecond: Double; duration; func slice(start:duration:count:) -> [Float] }` | 0...1 peaks, 100 per second. |
| `WaveformCache.shared.waveform(for url: URL) async throws -> Waveform` | Streams the file once, caches on disk. Throws `noAudioTrack`. |

## Export — `ExportController.swift`

| Signature | What it does |
|---|---|
| `struct ExportSettings { resolution: .p720/.p1080/.p2160; fps: 24/30/60; codec: .h264/.hevc }` | `Resolution.title` "720p"/"1080p"/"4K", `Codec.title`, `Codec.detail`, `ExportSettings.frameRates`. |
| `settings.estimatedBytes(duration:) -> Int64`, `settings.estimatedSizeText(duration:) -> String` | "About 24 MB" (an estimate; label it as such). |
| `ExportCapabilities.canUseHEVC / canExport4K / resolutions / codecs / supported(_:)` | Only offer what the device can do. |
| `@MainActor final class ExportController: ObservableObject` | |
| `@Published var settings: ExportSettings` | Remembered between launches. |
| `@Published private(set) var phase: Phase` | `.idle, .preparing, .exporting, .finished(URL), .failed(String), .cancelled`. |
| `@Published private(set) var progress: Double` | 0...1. |
| `var isRunning: Bool; availableResolutions; availableCodecs; canUseHEVC` | |
| `func start(project: Project, store: ProjectStore)` | Runs the export. Call inside `RewardedGate.shared.requestExport { ... }`. The controller itself calls `RewardedGate.shared.exportEnded()` on every finish (finished, failed, cancelled); a second call from the view is harmless. |
| `func cancel()`, `func reset()` | |
| `func estimatedSizeText(for project: Project) -> String` | |
| `static func saveToPhotos(_ url: URL) async throws` | Add-only Photos permission, then saves. Throws `photosAccessDenied` / `photosSaveFailed`. Share with `ShareLink(item: url)`. |
| `final class VideoExporter { func export(_ built:, settings:, to url:) async throws; var progress; func cancel() }` | Lower level (tests). |

iOS does not allow GPU rendering in the background, so the export stops cleanly as soon as the app leaves the screen
(or when the background task expires): `phase` becomes `.failed(message)` with "The export stopped because Montara left
the screen…"; no partial file is kept. Progress is polled on a `.common` run-loop timer, so it moves during touches.

## Tools

| Signature | What it does |
|---|---|
| `ReverseRenderer.makeReversedCopy(of: MediaAsset, projectID:, store:, progress: @Sendable (Double) -> Void) async throws -> MediaAsset` | Reversed copy (picture and sound). Add to `project.media`, then set `clip.reversed = true; clip.reversedMediaID = asset.id`. Cancel the Task to stop (`reverseCancelled`). |
| `FrameGrabber.grabFreezeFrame(project:, at time:, store:) async throws -> MediaAsset` | Photo of the exact frame at the playhead. Add to `project.media`, then `project.insertFreezeFrame(asset, at: time)`. |
| `LUTLoader.importLUTAsync(from url:, into projectID:, store:) async throws -> LUTAsset` | Preferred: validates a .cube off the main thread and copies it into luts/. Append to `project.luts`; set `visual.lutID`. Errors are `lutInvalid("…")`. (`importLUT` is the synchronous version.) |
| `LUTLoader.parse(_ text:) throws -> LUTCube`, `LUTLoader.load(_ url:) throws -> LUTCube`, `LUTLoader.loadAsync(_:) async throws -> LUTCube` | Parser. DOMAIN_MIN/MAX describe the input range and are applied once, at render time. |
| `CaptionGenerator.currentAvailability(locale:) -> CaptionAvailability` | `.available, .needsPermission, .denied, .notSupported(language:), .temporarilyUnavailable`; `.message` is the text to show. Hide/disable Auto captions unless available or needsPermission. |
| `CaptionGenerator.requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus` | |
| `CaptionGenerator.generate(project:, store:, locale:) async throws -> [CaptionLine]` | On-device only. Apply with `project.replaceCaptions(lines.map { ($0.text, $0.start, $0.end) })`. |
| `@MainActor final class VoiceoverRecorder: ObservableObject` | `@Published isRecording, level (0...1), elapsed`. |
| `VoiceoverRecorder.requestPermission() async -> Bool`, `.permissionDenied` | Microphone permission (iOS 17 API). |
| `recorder.start(projectID:, store:) async throws`, `recorder.stop(displayName:) async throws -> MediaAsset`, `recorder.cancel()` | Records AAC into media/. Add the asset, then `project.addAudio(asset, role: .voiceover, at: playhead)`. |
| `BeatDetector.detectBeats(in url: URL) async throws -> [Double]` | "Detect beats": loudness peaks in source seconds; assign to `audioClip.beats`. |
| `BeatDetector.detect(peaks:peaksPerSecond:minSpacing:sensitivity:) -> [Double]` | Pure version. |

## Text, stickers, fonts

| Signature | What it does |
|---|---|
| `FontCatalog.all: [FontEntry]` | System fonts (`system-regular`, `system-bold`, `system-serif`, `system-rounded`, `system-mono`) then bundled fonts from `Sources/Resources/Fonts/fonts.json`. |
| `FontEntry { id, family, postScriptName, displayName, file, licence, isSystem }` | `FontCatalog.bundled` for the licences screen. |
| `FontCatalog.font(_ id: String, size: CGFloat) -> UIFont` | For UI previews of a font. |
| `TextRenderer.render(_ content: TextContent, canvas: CGSize, reveal: TextReveal = .full) -> CGImage?` | Text item image at its natural pixel size on a canvas. |
| `StickerRenderer.render(_ sticker: StickerContent, size: CGSize) -> CGImage?`, `.naturalSize(_:canvas:)` | Sticker image (also usable for picker thumbnails). |

Text style meanings the engine uses: `size` = font size as a fraction of the canvas height; `strokeWidth` = percent of
the font size like `NSAttributedString.Key.strokeWidth` (useful range 0…12); `tracking` in ems; `lineSpacing` is a
line height multiple; `backgroundColor` fills box/pill/underline.

## Known limits (tell people the truth)

- Volume above 100 % depends on AVAudioMix; it is passed through but the system may cap it at 100 %.
- Export stops when the app leaves the screen (iOS does not allow GPU rendering in the background); it says so plainly.
- Audio trims are clamped to the free gap on their lane, so clips on one lane never overlap.
- Captions need on-device recognition for the language; there is no server fallback.

## Model changes

None so far.
