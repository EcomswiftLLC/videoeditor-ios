# Montara architecture

Montara ("Montara: Video Editor & Tools") is a free, universal (iPhone + iPad, portrait + landscape) multi-track
video editor with a video compressor and a file converter, for iOS 16+, by Ecom Swift LLC. SwiftUI + AVFoundation +
Core Image; Compress and Convert also use an LGPL FFmpeg framework. No servers, no accounts.
Ads: one AdMob banner on the projects screen only. Exporting, saving and sharing never show an ad. No in-app purchases,
no paywall, no watermark.

Prefixes: types `MT…`, launch arguments `-mtScreen <name>`, `-mtNoAds YES`, UserDefaults keys `mt.…`.

## Folders

| Folder | Owner | What |
|---|---|---|
| `Sources/Model` | engine | Pure value types and edits (`Project`, `Clip`, `OverlayItem`, `AudioClip`, `Timeline`, `EditHistory`). No AVFoundation except `CMTime` helpers. Fully unit tested. |
| `Sources/Engine` | engine | Everything that touches media: project storage, import, composition, compositor, preview player, thumbnails, waveforms, export, reverse, freeze frame, LUTs, looks, text and sticker rendering, captions, voiceover, beats. |
| `Sources/Features` | UI | Screens: Home (projects), New project, Editor (preview, timeline, toolbars, inspectors), Export, Settings, Onboarding, Licences. |
| `Sources/Tools` | tools | What Compress and Convert share: temporary files, importing, saving and sharing, small views. |
| `Sources/Compress` | tools | Compress: probe, presets, size estimate, native and FFmpeg engines, screens. |
| `Sources/Convert` | tools | Convert: formats, plans, command builder, native and FFmpeg engines, queue, screens. |
| `Sources/FFmpeg` | tools | The two C wrappers around FFmpeg (`shk_…` for Compress, `fx_…` for Convert) and the bridging header. The framework is downloaded by `tools/fetch_ffmpeg.sh` into `Vendor/`. |
| `Sources/App` | UI | App entry, root view, debug screens (`-mtScreen`), store captures (`-mtScreen shot-…`). |
| `Sources/Ads`, `Sources/Theme` | shared | Consent → ATT → SDK start, and the Home banner. Theme tokens in `Theme.swift`. |
| `Tests`, `UITests` | engine / UI | Unit tests (model + engine), UI tests (landscape screens on iPhone and iPad, first run flow). |

## Model (the contract between engine and UI)

See the doc comments in `Sources/Model/*.swift`. Key rules:

- All times are seconds (`Double`), quantized to a 1/600 s grid (`TimeMath.quantize`); `CMTime.mt(_:)` converts.
- Main track is magnetic. `Timeline.mainLayout` gives each clip's start; a clip's `transitionIn` overlaps the previous
  clip by `Timeline.effectiveTransition` (at most half of either clip).
- Overlays (`OverlayItem`) are on lanes; lane 0 draws first. Content is `.media(Clip)` (picture in picture), `.text`, or
  `.sticker`. Their transform is `OverlayItem.placement`; a media overlay's inner `clip.placement` is ignored.
- Main track clips use `clip.placement` (scale 1 = fit/fill the canvas per `visual.fit`).
- Keyframes: `Placement.transform(at:)` (time relative to the item start). Volume: `VolumeEnvelope.level(...)`.
- Reverse: `Clip.reversed` + `reversedMediaID` (a reversed copy of the whole media file, made by `ReverseRenderer`).
  `Clip.playbackSourceRange(mediaDuration:)` gives the range to read from the reversed copy.
- Speed: `SpeedSetting.segments(forSource:)` → insert each segment and `scaleTimeRange` it.
- Edits are `mutating` funcs on `Project` (Edits.swift) returning false/nil when nothing changed.
- Undo/redo: `EditHistory` keeps full project copies (200 steps), with coalescing for slider drags.
- Unused media files are only deleted when the editor closes (history is cleared then), never on save, so undo
  can always bring back a deleted clip.

## Engine API (what the UI calls)

Exact, current signatures (kept up to date by the engine): **docs/ENGINE-API.md**. Summary:

```swift
@MainActor final class ProjectLibrary: ObservableObject          // Home screen list
    @Published var projects: [ProjectSummary]                   // id, name, modifiedAt, duration, aspect, thumbnail URL
    func create(name:, aspect:) throws -> Project
    func load(_ id: UUID) throws -> Project
    func save(_ project: Project)                               // atomic JSON write, off the main thread, coalesced
    func delete(_ id: UUID), duplicate(_ id:), rename(_ id:, to:)
    func mediaURL(for asset: MediaAsset, in projectID: UUID) -> URL
enum MediaImporter                                              // copies PhotosPicker / Files items into the project
    static func importItems(_ providers / URLs, into projectID: UUID) async throws -> [MediaAsset]
struct CompositionBuilder                                       // Project -> AVPlayerItem / export inputs
    static func build(_ project: Project, projectID:, purpose: .preview | .export(ExportSettings)) async throws -> BuiltComposition
@MainActor final class PlaybackController: ObservableObject     // preview: AVPlayer, time, play/pause/seek, rebuild on change
final class ThumbnailCache, WaveformCache                       // filmstrips and waveforms for the timeline
@MainActor final class ExportController: ObservableObject       // ExportSettings (720p/1080p/4K, 24/30/60, H.264/HEVC), progress, cancel, background task
enum FrameGrabber        // freeze frame: image at a time -> new photo MediaAsset
enum ReverseRenderer     // reversed copy of a video media file, with progress
enum LUTLoader           // parse .cube -> CIColorCube data; import into project
enum CaptionGenerator    // on-device SFSpeechRecognizer only (requiresOnDeviceRecognition); returns timed lines
final class VoiceoverRecorder  // AVAudioRecorder into the project's media folder
enum BeatDetector        // loudness onsets from the waveform -> beat times
enum TextRenderer, StickerRenderer   // CGImage for a text/sticker item at a render size (thread safe, cached)
enum FontCatalog         // bundled OFL fonts + system fonts, by id
```

## Composition design

- Main track clips alternate between two video tracks (A/B) so transitions can overlap; every overlay media item gets
  its own video track. Photos (and gaps) are covered by a generated 1-second black clip scaled to length, so the
  composition always has video frames.
- A custom `AVVideoCompositing` compositor (`MTCompositor`) renders each frame with one shared Metal-backed `CIContext`:
  canvas background (colour or blurred fill) → main clip(s) with crop/rotation/flip, colour (adjustments, look, LUT),
  chroma key, keyframed transform, transition → overlays in lane order with blend modes and entrance/exit animations →
  text, captions and stickers (cached CGImages). The instruction carries an immutable render snapshot, so the
  compositor never touches the live model.
- Audio: every clip with sound gets an audio track; `AVMutableAudioMix` volume ramps follow the fades
  (`VolumeEnvelope.sampleTimes`). Speed changes keep pitch with `.spectral` time pitch.
- Preview renders at a reduced size (canvas short side 720) for speed; export renders at the chosen size.
- Export: `AVAssetExportSession` with the custom compositor (`HEVCHighestQuality` or `HighestQuality` preset), frame
  duration from the chosen fps, `renderSize` from the aspect and resolution, `shouldOptimizeForNetworkUse`, written to
  a temp file then moved. A background task keeps it alive briefly when the app goes to the background; if iOS stops
  it, the person is told and can export again (no partial file is kept).

## Persistence

`Application Support/Montara/Projects/<uuid>/project.json` (+ `media/`, `luts/`, `thumb.jpg`). Writes use
`Data.write(options: .atomic)`. Autosave 0.8 s after the last edit and on going to background. A project that fails to
decode is never overwritten; it is listed as damaged and can be deleted.

## Ads

Order: UMP consent → ATT (only when consent allows ads) → SDK start. Banner: Home only (`MTInlineBanner`), never in the
editor or export screens. Export video calls `ExportController.start` directly; nothing comes before it.

## Privacy

Everything is processed on the device. Speech captions are offered only when on-device recognition is available for
the language (`supportsOnDeviceRecognition`), with `requiresOnDeviceRecognition = true`. Voiceovers stay in the
project folder. The only data that leaves the device is what the Google Mobile Ads SDK collects (declared in the
privacy manifest and App Privacy labels, same as our other apps).
