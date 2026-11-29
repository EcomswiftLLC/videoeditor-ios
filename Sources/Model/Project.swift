import Foundation
import CoreGraphics

/// A Montara project: plain value types, saved as one JSON file next to the project's own copies of its media
/// (see `ProjectStore`). Nothing here touches AVFoundation, so every edit can be unit tested and undone by keeping
/// the previous value.
///
/// Layout on the timeline:
/// - `mainTrack` is the magnetic primary storyline. Clips play one after another; a clip's `transitionIn` overlaps it
///   with the clip before it by the transition's duration (see `Timeline.mainLayout`).
/// - `overlays` are free-placed items (picture in picture video or photo, text, captions, stickers) on numbered lanes.
///   Lane 0 is drawn first (lowest); higher lanes are drawn on top.
/// - `audio` are free-placed audio clips (music and sound files the person imported, voiceovers, extracted audio).
struct Project: Codable, Identifiable, Equatable {
    static let currentFormat = 1

    var format: Int = Project.currentFormat
    var id: UUID = UUID()
    var name: String
    var createdAt: Date = Date()
    var modifiedAt: Date = Date()
    var canvas: CanvasSettings = CanvasSettings()
    /// Every file the project uses, by id. Clips refer to these.
    var media: [MediaAsset] = []
    /// Colour lookup tables the person imported (.cube files), by id.
    var luts: [LUTAsset] = []
    var mainTrack: [Clip] = []
    var overlays: [OverlayItem] = []
    var audio: [AudioClip] = []
    /// Style used for new auto captions, and applied to all captions at once.
    var captionStyle: TextStyle = .captionDefault

    init(name: String, canvas: CanvasSettings = CanvasSettings()) {
        self.name = name
        self.canvas = canvas
    }

    func asset(_ id: UUID?) -> MediaAsset? {
        guard let id else { return nil }
        return media.first { $0.id == id }
    }

    func lut(_ id: UUID?) -> LUTAsset? {
        guard let id else { return nil }
        return luts.first { $0.id == id }
    }

    /// Total length: the end of whatever finishes last (main track, overlays or audio).
    var duration: Double { Timeline.duration(of: self) }

    var isEmpty: Bool { mainTrack.isEmpty && overlays.isEmpty && audio.isEmpty }
}

// MARK: - Canvas

struct CanvasSettings: Codable, Equatable {
    var aspect: AspectRatio = .portrait9x16
    /// What fills the canvas around footage that does not cover it.
    var background: CanvasBackground = .blur
    /// Frame rate for preview and the default for export.
    var frameRate: Int = 30
}

enum AspectRatio: String, Codable, CaseIterable, Identifiable {
    case portrait9x16 = "9:16"
    case square1x1 = "1:1"
    case portrait4x5 = "4:5"
    case landscape16x9 = "16:9"
    case cinema21x9 = "21:9"

    var id: String { rawValue }

    /// Width divided by height.
    var ratio: Double {
        switch self {
        case .portrait9x16: return 9.0 / 16.0
        case .square1x1: return 1
        case .portrait4x5: return 4.0 / 5.0
        case .landscape16x9: return 16.0 / 9.0
        case .cinema21x9: return 21.0 / 9.0
        }
    }

    var title: String {
        switch self {
        case .portrait9x16: return "9:16"
        case .square1x1: return "1:1"
        case .portrait4x5: return "4:5"
        case .landscape16x9: return "16:9"
        case .cinema21x9: return "21:9"
        }
    }

    /// Where the ratio is usually posted. Plain descriptions, no platform logos.
    var useHint: String {
        switch self {
        case .portrait9x16: return "Stories, Reels and Shorts"
        case .square1x1: return "Square feed posts"
        case .portrait4x5: return "Portrait feed posts"
        case .landscape16x9: return "Widescreen and TV"
        case .cinema21x9: return "Cinematic widescreen"
        }
    }

    /// Render size whose shorter side is `shortSide` pixels (720, 1080, 2160). Both sides are even numbers,
    /// which H.264 and HEVC encoders need. 21:9 at 2160 is capped at 4096 wide (the HEVC/H.264 level limit), so its
    /// short side shrinks instead.
    func renderSize(shortSide: Int) -> CGSize {
        func even(_ v: Double) -> Int { max(2, Int((v / 2).rounded()) * 2) }
        let maxLong = 4096.0
        if ratio >= 1 {
            var h = Double(shortSide), w = h * ratio
            if w > maxLong { w = maxLong; h = w / ratio }
            return CGSize(width: even(w), height: even(h))
        } else {
            var w = Double(shortSide), h = w / ratio
            if h > maxLong { h = maxLong; w = h * ratio }
            return CGSize(width: even(w), height: even(h))
        }
    }
}

enum CanvasBackground: Codable, Equatable {
    case color(RGBA)
    /// A blurred, enlarged copy of the footage itself.
    case blur

    var isBlur: Bool { if case .blur = self { return true } else { return false } }
}

// MARK: - Media

enum MediaKind: String, Codable {
    case video, photo, audio
}

/// One file copied into the project folder. Sizes are display sizes (after the file's rotation is applied).
struct MediaAsset: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var kind: MediaKind
    /// File name inside the project's media folder.
    var fileName: String
    /// The name the person sees (the original file name, or "Voiceover 2").
    var displayName: String
    /// Seconds. Photos report 0 (they can be shown for any length).
    var duration: Double
    var pixelWidth: Double = 0
    var pixelHeight: Double = 0
    var hasAudio: Bool = false
    var frameRate: Double = 30
    /// Set for a reversed copy: the media it was made from.
    var reversedFrom: UUID? = nil

    var size: CGSize { CGSize(width: pixelWidth, height: pixelHeight) }
    var isVisual: Bool { kind == .video || kind == .photo }
}

struct LUTAsset: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var fileName: String
    var displayName: String
    /// Cube edge length (2...65).
    var dimension: Int
}

// MARK: - Clips

/// A piece of a video or photo, on the main track or inside an overlay.
struct Clip: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var mediaID: UUID
    /// Where in the source file this clip starts (seconds). Always 0 for photos.
    var sourceStart: Double = 0
    /// How much of the source the clip uses (seconds, before speed). For photos: how long the photo shows.
    var sourceDuration: Double
    var speed: SpeedSetting = SpeedSetting()
    /// Plays the source backwards, using a reversed copy of the media (`reversedMediaID`) made by the engine.
    var reversed: Bool = false
    var reversedMediaID: UUID? = nil
    var isPhoto: Bool = false
    var audio: ClipAudio = ClipAudio()
    var visual: VisualSettings = VisualSettings()
    /// Transform and opacity over time (main track clips; overlays keep theirs on the `OverlayItem`).
    var placement: Placement = Placement()
    /// Transition from the clip before this one on the main track. Ignored on the first clip and on overlays.
    var transitionIn: Transition? = nil

    init(mediaID: UUID, sourceStart: Double = 0, sourceDuration: Double, isPhoto: Bool = false) {
        self.mediaID = mediaID
        self.sourceStart = sourceStart
        self.sourceDuration = sourceDuration
        self.isPhoto = isPhoto
    }

    /// Length on the timeline after speed.
    var timelineDuration: Double {
        isPhoto ? sourceDuration : speed.timelineDuration(forSource: sourceDuration)
    }

    /// Media the engine should read: the reversed copy when reversed (and it exists).
    var playbackMediaID: UUID { reversed ? (reversedMediaID ?? mediaID) : mediaID }
}

/// Constant speed, or a speed curve made of equal-length source segments.
struct SpeedSetting: Codable, Equatable {
    /// 0.25...4. Used when `curve` is nil.
    var rate: Double = 1
    var curve: SpeedCurve? = nil
    /// Keep the voice pitch when the speed changes.
    var preservesPitch: Bool = true

    static let minRate = 0.25
    static let maxRate = 4.0

    func timelineDuration(forSource source: Double) -> Double {
        if let curve, !curve.rates.isEmpty {
            let piece = source / Double(curve.rates.count)
            return curve.rates.reduce(0) { $0 + piece / $1.clamped(Self.minRate, Self.maxRate) }
        }
        return source / rate.clamped(Self.minRate, Self.maxRate)
    }

    /// Source segments with their rates: (source offset, source length, rate). One segment for constant speed.
    func segments(forSource source: Double) -> [(offset: Double, length: Double, rate: Double)] {
        if let curve, !curve.rates.isEmpty {
            let piece = source / Double(curve.rates.count)
            return curve.rates.enumerated().map { (Double($0.offset) * piece, piece, $0.element.clamped(Self.minRate, Self.maxRate)) }
        }
        return [(0, source, rate.clamped(Self.minRate, Self.maxRate))]
    }

    var isNormal: Bool { curve == nil && abs(rate - 1) < 0.001 }
}

/// An original set of speed curves. Each is a list of rates over equal parts of the clip.
struct SpeedCurve: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var rates: [Double]

    static let presets: [SpeedCurve] = [
        SpeedCurve(id: "montage", title: "Montage", rates: [1.6, 2.4, 0.5, 0.5, 2.4, 1.6]),
        SpeedCurve(id: "hero", title: "Hero moment", rates: [1.4, 1.4, 0.35, 0.35, 0.35, 1.4]),
        SpeedCurve(id: "bullet", title: "Bullet", rates: [2.5, 2.5, 0.3, 0.3, 2.5, 2.5]),
        SpeedCurve(id: "flash-in", title: "Flash in", rates: [3.5, 2.6, 1.6, 1, 1, 1]),
        SpeedCurve(id: "flash-out", title: "Flash out", rates: [1, 1, 1, 1.6, 2.6, 3.5]),
        SpeedCurve(id: "glide", title: "Glide", rates: [1, 0.7, 0.45, 0.45, 0.7, 1]),
    ]
}

struct ClipAudio: Codable, Equatable {
    /// 0...2 (200 %).
    var volume: Double = 1
    var muted: Bool = false
    var fadeIn: Double = 0
    var fadeOut: Double = 0
    /// Volume over time, as multipliers of `volume`. Times are relative to the clip's start on the timeline.
    var keyframes: [VolumeKeyframe] = []

    static let maxVolume = 2.0
}

struct VolumeKeyframe: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var time: Double
    var level: Double
    var easing: Easing = .linear
}

// MARK: - Look of a clip

struct VisualSettings: Codable, Equatable {
    /// Crop in the source picture, normalized 0...1 (origin top-left), applied before rotation and flips.
    var crop: CropRect = .full
    /// Quarter turns clockwise (0...3).
    var quarterTurns: Int = 0
    var flipHorizontal: Bool = false
    var flipVertical: Bool = false
    /// Main track only: fit inside the canvas (with background around it) or fill it (cropping the edges).
    var fit: FitMode = .fit
    var adjustments: Adjustments = Adjustments()
    /// An original look from `Look.all` (nil for none).
    var lookID: String? = nil
    var lookIntensity: Double = 1
    /// An imported LUT from `Project.luts`.
    var lutID: UUID? = nil
    var lutIntensity: Double = 1
    var chromaKey: ChromaKey? = nil

    var hasColorWork: Bool {
        adjustments != Adjustments() || lookID != nil || lutID != nil || chromaKey != nil
    }
}

enum FitMode: String, Codable, CaseIterable {
    case fit, fill
    var title: String { self == .fit ? "Fit" : "Fill" }
}

struct CropRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    static let full = CropRect(x: 0, y: 0, width: 1, height: 1)
    var isFull: Bool { self == .full }

    /// Keeps the rectangle inside 0...1 and at least 5 % wide and tall.
    func normalized() -> CropRect {
        let w = width.clamped(0.05, 1), h = height.clamped(0.05, 1)
        return CropRect(x: x.clamped(0, 1 - w), y: y.clamped(0, 1 - h), width: w, height: h)
    }
}

/// Colour adjustments. Every value is 0 at neutral and runs -1...1 unless noted.
struct Adjustments: Codable, Equatable {
    /// Exposure in stops, -2...2.
    var exposure: Double = 0
    var contrast: Double = 0
    var saturation: Double = 0
    /// Warmer (+) or cooler (-).
    var temperature: Double = 0
    /// Magenta (+) or green (-).
    var tint: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    /// 0...1.
    var vignette: Double = 0
    /// 0...1.
    var sharpness: Double = 0
    /// 0...1, lifts the blacks for a matte look.
    var fade: Double = 0
    /// 0...1, film grain.
    var grain: Double = 0

    var isNeutral: Bool { self == Adjustments() }
}

struct ChromaKey: Codable, Equatable {
    var color: RGBA = .chromaGreen
    /// How far from the key colour still counts as background, 0...1.
    var threshold: Double = 0.32
    /// Width of the soft edge, 0...1.
    var smoothness: Double = 0.12
    /// Removes the key colour's tint from the remaining edges, 0...1.
    var spill: Double = 0.5
}

/// The original looks that ship with Montara: each is a set of adjustments plus an optional tone curve id the
/// engine knows. None copies another product's filter.
struct Look: Identifiable, Equatable {
    var id: String
    var title: String
    var adjustments: Adjustments
    /// Split-tone colours (shadows, highlights) applied by the engine, or nil.
    var shadowTint: RGBA? = nil
    var highlightTint: RGBA? = nil
    var monochrome: Bool = false

    static let all: [Look] = [
        Look(id: "velvet", title: "Velvet", adjustments: Adjustments(exposure: 0.05, contrast: 0.12, saturation: -0.08, temperature: 0.08, fade: 0.1),
             shadowTint: RGBA(hex: 0x2B2350), highlightTint: RGBA(hex: 0xFFE3C2)),
        Look(id: "iris", title: "Iris", adjustments: Adjustments(contrast: 0.08, saturation: 0.05, temperature: -0.1, tint: 0.08),
             shadowTint: RGBA(hex: 0x241E5C), highlightTint: RGBA(hex: 0xE9E2FF)),
        Look(id: "champagne", title: "Champagne", adjustments: Adjustments(exposure: 0.1, contrast: -0.05, saturation: -0.05, temperature: 0.22, fade: 0.08),
             highlightTint: RGBA(hex: 0xFFE6B8)),
        Look(id: "nocturne", title: "Nocturne", adjustments: Adjustments(exposure: -0.15, contrast: 0.2, saturation: -0.2, temperature: -0.25, vignette: 0.35),
             shadowTint: RGBA(hex: 0x0E2240)),
        Look(id: "coast", title: "Coast", adjustments: Adjustments(exposure: 0.08, contrast: 0.05, saturation: 0.12, temperature: -0.05, highlights: -0.15),
             shadowTint: RGBA(hex: 0x13364A), highlightTint: RGBA(hex: 0xFFF1DA)),
        Look(id: "ember", title: "Ember", adjustments: Adjustments(contrast: 0.18, saturation: 0.1, temperature: 0.3, tint: 0.05, shadows: -0.1, vignette: 0.2),
             shadowTint: RGBA(hex: 0x3A1A14), highlightTint: RGBA(hex: 0xFFD7A0)),
        Look(id: "meadow", title: "Meadow", adjustments: Adjustments(exposure: 0.05, saturation: 0.15, temperature: 0.06, tint: -0.06, shadows: 0.15)),
        Look(id: "silver", title: "Silver", adjustments: Adjustments(contrast: 0.22, sharpness: 0.2, grain: 0.15), monochrome: true),
        Look(id: "ink", title: "Ink", adjustments: Adjustments(contrast: 0.4, shadows: -0.2, vignette: 0.3), monochrome: true),
        Look(id: "matte", title: "Matte", adjustments: Adjustments(contrast: -0.12, saturation: -0.15, fade: 0.3)),
        Look(id: "vivid", title: "Vivid", adjustments: Adjustments(contrast: 0.15, saturation: 0.3, highlights: -0.1, shadows: 0.1)),
        Look(id: "dusk", title: "Dusk", adjustments: Adjustments(exposure: -0.05, contrast: 0.1, saturation: -0.05, temperature: 0.12, tint: 0.12),
             shadowTint: RGBA(hex: 0x32204A), highlightTint: RGBA(hex: 0xFFC9A8)),
    ]

    static func find(_ id: String?) -> Look? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }
}

// MARK: - Placement and keyframes

/// Where an item sits on the canvas. Position is the item's centre, normalized to the canvas (0...1, top-left origin).
/// Scale 1 means: main track clips fit or fill the canvas (per `VisualSettings.fit`); overlays are drawn at their
/// natural fit size times `scale` (media overlays start at 50 % of the canvas width).
struct Transform2D: Codable, Equatable {
    var x: Double = 0.5
    var y: Double = 0.5
    var scale: Double = 1
    /// Degrees, clockwise.
    var rotation: Double = 0
    var opacity: Double = 1

    static let identity = Transform2D()

    static let minScale = 0.05
    static let maxScale = 8.0

    func interpolated(to other: Transform2D, _ t: Double) -> Transform2D {
        Transform2D(x: lerp(x, other.x, t), y: lerp(y, other.y, t), scale: lerp(scale, other.scale, t),
                    rotation: lerp(rotation, other.rotation, t), opacity: lerp(opacity, other.opacity, t))
    }
}

struct TransformKeyframe: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    /// Seconds from the item's start on the timeline.
    var time: Double
    var value: Transform2D
    /// Easing used from this keyframe to the next one.
    var easing: Easing = .easeInOut
}

enum BlendMode: String, Codable, CaseIterable, Identifiable {
    case normal, multiply, screen, overlay, softLight, hardLight, darken, lighten, difference, colorDodge, colorBurn, add

    var id: String { rawValue }

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiply"
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .softLight: return "Soft light"
        case .hardLight: return "Hard light"
        case .darken: return "Darken"
        case .lighten: return "Lighten"
        case .difference: return "Difference"
        case .colorDodge: return "Colour dodge"
        case .colorBurn: return "Colour burn"
        case .add: return "Add"
        }
    }
}

/// Base transform, its keyframes and the blend mode. `transform(at:)` lives in Keyframes.swift.
struct Placement: Codable, Equatable {
    var base: Transform2D = .identity
    /// Sorted by time. When not empty, keyframes decide the transform and `base` is ignored.
    var keyframes: [TransformKeyframe] = []
    var blend: BlendMode = .normal
}

// MARK: - Transitions

struct Transition: Codable, Equatable {
    var kind: TransitionKind
    var duration: Double = 0.5

    static let minDuration = 0.1
    static let maxDuration = 2.0
}

enum TransitionKind: String, Codable, CaseIterable, Identifiable {
    case crossDissolve, fadeBlack, fadeWhite
    case slideLeft, slideRight, slideUp, slideDown
    case pushLeft, pushRight
    case zoomIn, zoomOut
    case wipeLeft, wipeRight, wipeUp, wipeDown
    case circleOpen, blur, spin

    var id: String { rawValue }

    var title: String {
        switch self {
        case .crossDissolve: return "Dissolve"
        case .fadeBlack: return "Fade to black"
        case .fadeWhite: return "Fade to white"
        case .slideLeft: return "Slide left"
        case .slideRight: return "Slide right"
        case .slideUp: return "Slide up"
        case .slideDown: return "Slide down"
        case .pushLeft: return "Push left"
        case .pushRight: return "Push right"
        case .zoomIn: return "Zoom in"
        case .zoomOut: return "Zoom out"
        case .wipeLeft: return "Wipe left"
        case .wipeRight: return "Wipe right"
        case .wipeUp: return "Wipe up"
        case .wipeDown: return "Wipe down"
        case .circleOpen: return "Iris open"
        case .blur: return "Blur"
        case .spin: return "Spin"
        }
    }

    var symbol: String {
        switch self {
        case .crossDissolve: return "circle.lefthalf.filled"
        case .fadeBlack: return "moon.fill"
        case .fadeWhite: return "sun.max.fill"
        case .slideLeft, .pushLeft, .wipeLeft: return "arrow.left"
        case .slideRight, .pushRight, .wipeRight: return "arrow.right"
        case .slideUp, .wipeUp: return "arrow.up"
        case .slideDown, .wipeDown: return "arrow.down"
        case .zoomIn: return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        case .circleOpen: return "circle.dashed"
        case .blur: return "aqi.medium"
        case .spin: return "arrow.triangle.2.circlepath"
        }
    }
}

// MARK: - Overlays (picture in picture, text, stickers)

struct OverlayItem: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    /// Row in the timeline; higher lanes draw on top.
    var lane: Int = 0
    /// Start on the timeline (seconds).
    var start: Double
    /// Length on the timeline. For media overlays it follows the clip (`syncDuration()`).
    var duration: Double
    var content: OverlayContent
    var placement: Placement = Placement()
    /// Entrance and exit animations (text, stickers and media overlays).
    var animationIn: MotionPreset = .none
    var animationOut: MotionPreset = .none
    /// Seconds each animation takes.
    var animationDuration: Double = 0.5
    /// True for items made by Auto captions (styled together, removable together).
    var isCaption: Bool = false

    var end: Double { start + duration }

    var clip: Clip? {
        if case .media(let clip) = content { return clip }
        return nil
    }

    var text: TextContent? {
        if case .text(let text) = content { return text }
        return nil
    }

    var sticker: StickerContent? {
        if case .sticker(let sticker) = content { return sticker }
        return nil
    }

    mutating func syncDuration() {
        if case .media(let clip) = content { duration = clip.timelineDuration }
    }
}

enum OverlayContent: Codable, Equatable {
    case media(Clip)
    case text(TextContent)
    case sticker(StickerContent)
}

struct TextContent: Codable, Equatable {
    var text: String
    var style: TextStyle = TextStyle()
}

struct TextStyle: Codable, Equatable {
    /// Id from `FontCatalog` (bundled fonts under open licences, or the system font).
    var fontID: String = "system-bold"
    /// Text height relative to the canvas height (0.06 = 6 % of the canvas).
    var size: Double = 0.06
    var color: RGBA = .white
    var alignment: TextAlignmentOption = .center
    var background: TextBackground = .none
    var backgroundColor: RGBA = RGBA(r: 0, g: 0, b: 0, a: 0.6)
    var strokeWidth: Double = 0
    var strokeColor: RGBA = .black
    var shadow: Bool = true
    /// Extra spacing between letters, in ems (-0.05...0.4).
    var tracking: Double = 0
    var lineSpacing: Double = 1.1
    var uppercase: Bool = false

    static let captionDefault = TextStyle(fontID: "system-bold", size: 0.045, color: .white, alignment: .center, background: .box,
                                          backgroundColor: RGBA(r: 0.05, g: 0.05, b: 0.1, a: 0.72), shadow: false)
}

enum TextAlignmentOption: String, Codable, CaseIterable {
    case leading, center, trailing
}

enum TextBackground: String, Codable, CaseIterable {
    case none, box, pill, underline

    var title: String {
        switch self {
        case .none: return "None"
        case .box: return "Box"
        case .pill: return "Pill"
        case .underline: return "Underline"
        }
    }
}

/// Entrance and exit animations. Original presets, drawn by the engine.
enum MotionPreset: String, Codable, CaseIterable, Identifiable {
    case none, fade, rise, drop, slideLeft, slideRight, pop, zoom, blur, typewriter, wordByWord, spin, bounce, glow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "None"
        case .fade: return "Fade"
        case .rise: return "Rise"
        case .drop: return "Drop"
        case .slideLeft: return "Slide left"
        case .slideRight: return "Slide right"
        case .pop: return "Pop"
        case .zoom: return "Zoom"
        case .blur: return "Focus"
        case .typewriter: return "Typewriter"
        case .wordByWord: return "Word by word"
        case .spin: return "Spin"
        case .bounce: return "Bounce"
        case .glow: return "Glow"
        }
    }

    /// Typewriter and word by word only make sense for text.
    var textOnly: Bool { self == .typewriter || self == .wordByWord }
}

struct StickerContent: Codable, Equatable {
    var shape: StickerShape
    var color: RGBA = RGBA(hex: 0xF4D9A8)
    var secondaryColor: RGBA = .white
}

/// Stickers and shapes drawn in code by Montara (no third-party artwork).
enum StickerShape: String, Codable, CaseIterable, Identifiable {
    case heart, star, sparkle, burst, arrow, curvedArrow, circle, ring, rectangle, roundedRect, triangle, check, cross
    case speech, thought, pin, flame, bolt, music, crown, smile, sun, moon, cloud, tag, underlineSwoosh, frame

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heart: return "Heart"
        case .star: return "Star"
        case .sparkle: return "Sparkle"
        case .burst: return "Burst"
        case .arrow: return "Arrow"
        case .curvedArrow: return "Curved arrow"
        case .circle: return "Circle"
        case .ring: return "Ring"
        case .rectangle: return "Rectangle"
        case .roundedRect: return "Rounded rectangle"
        case .triangle: return "Triangle"
        case .check: return "Check mark"
        case .cross: return "Cross"
        case .speech: return "Speech bubble"
        case .thought: return "Thought bubble"
        case .pin: return "Location pin"
        case .flame: return "Flame"
        case .bolt: return "Lightning bolt"
        case .music: return "Music note"
        case .crown: return "Crown"
        case .smile: return "Smile"
        case .sun: return "Sun"
        case .moon: return "Moon"
        case .cloud: return "Cloud"
        case .tag: return "Price tag"
        case .underlineSwoosh: return "Underline swoosh"
        case .frame: return "Frame"
        }
    }

    /// Width divided by height of the drawn shape.
    var aspect: Double {
        switch self {
        case .arrow, .underlineSwoosh: return 2.4
        case .rectangle, .tag: return 1.6
        case .speech, .thought, .cloud: return 1.3
        case .pin: return 0.75
        case .flame: return 0.78
        default: return 1
        }
    }
}

// MARK: - Audio

enum AudioRole: String, Codable {
    case music, sound, voiceover, extracted

    var title: String {
        switch self {
        case .music: return "Music"
        case .sound: return "Sound"
        case .voiceover: return "Voiceover"
        case .extracted: return "Clip audio"
        }
    }
}

struct AudioClip: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var mediaID: UUID
    var role: AudioRole = .music
    var lane: Int = 0
    /// Start on the timeline.
    var start: Double
    var sourceStart: Double = 0
    var sourceDuration: Double
    var volume: Double = 1
    var muted: Bool = false
    var fadeIn: Double = 0
    var fadeOut: Double = 0
    var keyframes: [VolumeKeyframe] = []
    /// Beat markers in source time (seconds), placed by tapping or by Detect beats.
    var beats: [Double] = []

    var duration: Double { sourceDuration }
    var end: Double { start + sourceDuration }

    /// Beat markers in timeline time that fall inside the clip.
    var timelineBeats: [Double] {
        beats.filter { $0 >= sourceStart - TimeMath.epsilon && $0 <= sourceStart + sourceDuration + TimeMath.epsilon }
            .map { start + ($0 - sourceStart) }
    }
}
