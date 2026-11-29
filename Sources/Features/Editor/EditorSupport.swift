import SwiftUI
import UIKit

/// Original starting styles for the Text tool. Each is a plain `TextStyle`, so everything stays editable.
struct TextPreset: Identifiable {
    let id: String
    let name: String
    let sample: String
    let style: TextStyle
    var placement: Transform2D = Transform2D(x: 0.5, y: 0.5)
    var animationIn: MotionPreset = .rise
    var animationOut: MotionPreset = .fade

    private static var displayFont: String { MT.Font.displayEntry?.id ?? "system-bold" }

    static let all: [TextPreset] = {
        var headline = TextStyle(fontID: displayFont, size: 0.075, color: .white, alignment: .center, background: .none, shadow: true)
        headline.tracking = -0.01

        let soft = TextStyle(fontID: "system-regular", size: 0.042, color: .white, alignment: .center, background: .pill,
                             backgroundColor: RGBA(hex: 0x0E0F1C, alpha: 0.7), shadow: false)

        var lower = TextStyle(fontID: "system-bold", size: 0.038, color: RGBA(hex: 0x15102E), alignment: .leading, background: .box,
                              backgroundColor: RGBA(hex: 0xB4A6FF), shadow: false)
        lower.tracking = 0.01

        var serif = TextStyle(fontID: "system-serif", size: 0.064, color: RGBA(hex: 0xF4D9A8), alignment: .center, background: .none, shadow: true)
        serif.tracking = 0.02

        var outline = TextStyle(fontID: "system-bold", size: 0.08, color: .white, alignment: .center, background: .none, shadow: false)
        outline.strokeWidth = 6
        outline.strokeColor = RGBA(hex: 0x0E0F1C)
        outline.uppercase = true

        let mono = TextStyle(fontID: "system-mono", size: 0.04, color: .white, alignment: .leading, background: .box,
                             backgroundColor: RGBA(hex: 0x0E0F1C, alpha: 0.78), shadow: false)

        let underline = TextStyle(fontID: "system-rounded", size: 0.055, color: .white, alignment: .center, background: .underline,
                                  backgroundColor: RGBA(hex: 0xF4D9A8), shadow: true)

        let glow = TextStyle(fontID: "system-rounded", size: 0.07, color: RGBA(hex: 0xB4A6FF), alignment: .center, background: .none, shadow: true)

        return [
            TextPreset(id: "headline", name: "Headline", sample: "Headline", style: headline, placement: Transform2D(x: 0.5, y: 0.3)),
            TextPreset(id: "soft", name: "Soft caption", sample: "Soft caption", style: soft, placement: Transform2D(x: 0.5, y: 0.82), animationIn: .fade),
            TextPreset(id: "lower", name: "Lower third", sample: "Name and role", style: lower, placement: Transform2D(x: 0.34, y: 0.84), animationIn: .slideRight),
            TextPreset(id: "serif", name: "Champagne serif", sample: "Chapter one", style: serif, animationIn: .blur),
            TextPreset(id: "outline", name: "Bold outline", sample: "Big news", style: outline, placement: Transform2D(x: 0.5, y: 0.4), animationIn: .pop),
            TextPreset(id: "mono", name: "Typewriter", sample: "Day one, 6:40 am", style: mono, placement: Transform2D(x: 0.38, y: 0.2), animationIn: .typewriter),
            TextPreset(id: "underline", name: "Underline", sample: "Worth the trip", style: underline, placement: Transform2D(x: 0.5, y: 0.7), animationIn: .wordByWord),
            TextPreset(id: "glow", name: "Iris glow", sample: "Tonight", style: glow, animationIn: .glow),
        ]
    }()
}

/// Where items sit on the preview canvas (in points of the preview), mirroring the compositor's maths.
enum CanvasGeometry {
    struct Box {
        var center: CGPoint
        var size: CGSize
        /// Degrees clockwise.
        var rotation: Double
    }

    static func fit(aspect: Double, in size: CGSize, inset: CGFloat = 12) -> CGRect {
        let w = max(1, size.width - inset * 2), h = max(1, size.height - inset * 2)
        let a = CGFloat(aspect)
        var fw = w, fh = w / a
        if fh > h { fh = h; fw = h * a }
        return CGRect(x: (size.width - fw) / 2, y: (size.height - fh) / 2, width: fw, height: fh)
    }

    /// Display size of a media file after crop and quarter turns.
    static func mediaSize(_ asset: MediaAsset?, visual: VisualSettings, canvas: CGSize) -> CGSize {
        guard let asset, asset.pixelWidth > 0, asset.pixelHeight > 0 else { return canvas }
        let crop = visual.crop.normalized()
        var w = asset.pixelWidth * crop.width, h = asset.pixelHeight * crop.height
        if visual.quarterTurns % 2 != 0 { swap(&w, &h) }
        return CGSize(width: w, height: h)
    }

    static func fitScale(_ size: CGSize, canvas: CGSize, mode: FitMode) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        let sx = canvas.width / size.width, sy = canvas.height / size.height
        return mode == .fit ? min(sx, sy) : max(sx, sy)
    }

    static func box(for sel: Selection, project: Project, time: Double, canvas: CGSize) -> Box? {
        switch sel {
        case .main(let id):
            guard let i = project.mainIndex(of: id), let slot = Timeline.slot(for: id, in: project.mainTrack) else { return nil }
            let local = time - slot.start
            guard local >= -TimeMath.epsilon, local <= slot.duration + TimeMath.epsilon else { return nil }
            let c = project.mainTrack[i]
            let size = mediaSize(project.asset(c.mediaID), visual: c.visual, canvas: canvas)
            let tr = c.placement.transform(at: local)
            let s = fitScale(size, canvas: canvas, mode: c.visual.fit) * CGFloat(tr.scale)
            return Box(center: CGPoint(x: CGFloat(tr.x) * canvas.width, y: CGFloat(tr.y) * canvas.height),
                       size: CGSize(width: size.width * s, height: size.height * s), rotation: tr.rotation)
        case .overlay(let id):
            guard let i = project.overlayIndex(of: id) else { return nil }
            return box(for: project.overlays[i], project: project, time: time, canvas: canvas)
        case .audio:
            return nil
        }
    }

    static func box(for item: OverlayItem, project: Project, time: Double, canvas: CGSize) -> Box? {
        let local = time - item.start
        guard local >= -TimeMath.epsilon, local <= item.duration + TimeMath.epsilon else { return nil }
        let tr = item.placement.transform(at: local)
        var natural: CGSize
        switch item.content {
        case .media(let c):
            let size = mediaSize(project.asset(c.mediaID), visual: c.visual, canvas: canvas)
            let s = fitScale(size, canvas: canvas, mode: .fit)
            natural = CGSize(width: size.width * s, height: size.height * s)
        case .text(let t):
            if let image = TextRenderer.render(t, canvas: canvas) {
                natural = CGSize(width: image.width, height: image.height)
            } else {
                natural = CGSize(width: canvas.width * 0.3, height: canvas.height * 0.06)
            }
        case .sticker(let s):
            natural = StickerRenderer.naturalSize(s.shape, canvas: canvas)
        }
        let k = CGFloat(tr.scale)
        return Box(center: CGPoint(x: CGFloat(tr.x) * canvas.width, y: CGFloat(tr.y) * canvas.height),
                   size: CGSize(width: natural.width * k, height: natural.height * k), rotation: tr.rotation)
    }

    static func contains(_ box: Box, point: CGPoint) -> Bool {
        let angle = -box.rotation * .pi / 180
        let dx = point.x - box.center.x, dy = point.y - box.center.y
        let rx = dx * CGFloat(cos(angle)) - dy * CGFloat(sin(angle))
        let ry = dx * CGFloat(sin(angle)) + dy * CGFloat(cos(angle))
        let hw = max(22, box.size.width / 2), hh = max(22, box.size.height / 2)
        return abs(rx) <= hw && abs(ry) <= hh
    }

    /// The top-most overlay under a point at a time.
    static func overlay(at point: CGPoint, project: Project, time: Double, canvas: CGSize) -> UUID? {
        let candidates = project.overlays.filter { time >= $0.start && time <= $0.end }.sorted { $0.lane > $1.lane }
        for item in candidates {
            if let b = box(for: item, project: project, time: time, canvas: canvas), contains(b, point: point) { return item.id }
        }
        return nil
    }
}
