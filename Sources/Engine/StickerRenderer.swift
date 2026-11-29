import Foundation
import CoreGraphics
import UIKit

/// Draws Montara's own vector stickers and shapes with Core Graphics (thread safe, cached).
enum StickerRenderer {
    private static let cache: NSCache<NSString, ImageBox> = {
        let c = NSCache<NSString, ImageBox>()
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    static func purge() { cache.removeAllObjects() }

    /// Natural pixel size of a sticker on a canvas: its aspect box fitted inside the canvas (scale 1 = canvas fit).
    static func naturalSize(_ shape: StickerShape, canvas: CGSize) -> CGSize {
        let a = CGFloat(shape.aspect)
        if canvas.width / max(1, canvas.height) > a {
            return CGSize(width: canvas.height * a, height: canvas.height)
        }
        return CGSize(width: canvas.width, height: canvas.width / a)
    }

    /// The sticker drawn at `size` pixels (clamped to 2...4096 per side).
    static func render(_ sticker: StickerContent, size: CGSize) -> CGImage? {
        let w = Int(size.width.rounded()).clamped(2, 4096), h = Int(size.height.rounded()).clamped(2, 4096)
        let key = "\(sticker.shape.rawValue)|\(sticker.color.hexString)\(sticker.color.a)|\(sticker.secondaryColor.hexString)\(sticker.secondaryColor.a)|\(w)x\(h)" as NSString
        if let hit = cache.object(forKey: key) { return hit.image }
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Top-left origin, like the drawing code below expects.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        draw(sticker, in: ctx, rect: CGRect(x: 0, y: 0, width: w, height: h))
        guard let image = ctx.makeImage() else { return nil }
        let box = ImageBox(image)
        cache.setObject(box, forKey: key, cost: box.cost)
        return image
    }

    // MARK: Drawing

    static func draw(_ sticker: StickerContent, in ctx: CGContext, rect: CGRect) {
        let main = sticker.color.cgColor
        let second = sticker.secondaryColor.cgColor
        // Inset so strokes and round caps stay inside the image.
        let r = rect.insetBy(dx: rect.width * 0.04, dy: rect.height * 0.04)
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        let unit = min(r.width, r.height)

        func fill(_ path: CGPath, _ color: CGColor, evenOdd: Bool = false) {
            ctx.addPath(path)
            ctx.setFillColor(color)
            ctx.fillPath(using: evenOdd ? .evenOdd : .winding)
        }
        func stroke(_ path: CGPath, _ color: CGColor, width: CGFloat) {
            ctx.addPath(path)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(width)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }
        func polygon(_ pts: [CGPoint]) -> CGPath {
            let p = CGMutablePath()
            p.addLines(between: pts)
            p.closeSubpath()
            return p
        }
        func star(points: Int, outer: CGFloat, inner: CGFloat, center: CGPoint, rotation: CGFloat = -.pi / 2) -> CGPath {
            var pts: [CGPoint] = []
            for i in 0..<(points * 2) {
                let rad = i % 2 == 0 ? outer : inner
                let a = rotation + CGFloat(i) * .pi / CGFloat(points)
                pts.append(CGPoint(x: center.x + cos(a) * rad, y: center.y + sin(a) * rad))
            }
            return polygon(pts)
        }
        let center = CGPoint(x: r.midX, y: r.midY)

        switch sticker.shape {
        case .heart:
            let p = CGMutablePath()
            p.move(to: P(0.5, 0.95))
            p.addCurve(to: P(0.0, 0.32), control1: P(0.28, 0.78), control2: P(0.0, 0.6))
            p.addCurve(to: P(0.5, 0.18), control1: P(0.0, 0.02), control2: P(0.4, 0.0))
            p.addCurve(to: P(1.0, 0.32), control1: P(0.6, 0.0), control2: P(1.0, 0.02))
            p.addCurve(to: P(0.5, 0.95), control1: P(1.0, 0.6), control2: P(0.72, 0.78))
            p.closeSubpath()
            fill(p, main)
            let shine = CGMutablePath()
            shine.addEllipse(in: CGRect(origin: P(0.16, 0.2), size: CGSize(width: r.width * 0.14, height: r.height * 0.1)))
            fill(shine, second.copy(alpha: 0.55) ?? second)
        case .star:
            fill(star(points: 5, outer: unit * 0.5, inner: unit * 0.21, center: CGPoint(x: center.x, y: center.y + unit * 0.04)), main)
        case .sparkle:
            func spark(_ c: CGPoint, _ s: CGFloat) -> CGPath {
                let p = CGMutablePath()
                p.move(to: CGPoint(x: c.x, y: c.y - s))
                p.addQuadCurve(to: CGPoint(x: c.x + s, y: c.y), control: c)
                p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + s), control: c)
                p.addQuadCurve(to: CGPoint(x: c.x - s, y: c.y), control: c)
                p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - s), control: c)
                p.closeSubpath()
                return p
            }
            fill(spark(P(0.42, 0.55), unit * 0.42), main)
            fill(spark(P(0.82, 0.2), unit * 0.16), second)
        case .burst:
            fill(star(points: 14, outer: unit * 0.5, inner: unit * 0.36, center: center), main)
            let dot = CGMutablePath()
            dot.addEllipse(in: CGRect(x: center.x - unit * 0.22, y: center.y - unit * 0.22, width: unit * 0.44, height: unit * 0.44))
            fill(dot, second.copy(alpha: 0.35) ?? second)
        case .arrow:
            fill(polygon([P(0, 0.38), P(0.66, 0.38), P(0.66, 0.1), P(1, 0.5), P(0.66, 0.9), P(0.66, 0.62), P(0, 0.62)]), main)
        case .curvedArrow:
            let p = CGMutablePath()
            p.move(to: P(0.12, 0.85))
            p.addCurve(to: P(0.72, 0.3), control1: P(0.15, 0.4), control2: P(0.45, 0.22))
            stroke(p, main, width: unit * 0.12)
            fill(polygon([P(0.6, 0.1), P(0.96, 0.32), P(0.66, 0.56)]), main)
        case .circle:
            let p = CGMutablePath(); p.addEllipse(in: r); fill(p, main)
        case .ring:
            let lw = unit * 0.12
            let p = CGMutablePath(); p.addEllipse(in: r.insetBy(dx: lw / 2, dy: lw / 2)); stroke(p, main, width: lw)
        case .rectangle:
            fill(CGPath(rect: r, transform: nil), main)
        case .roundedRect:
            let c = unit * 0.22
            fill(CGPath(roundedRect: r, cornerWidth: c, cornerHeight: c, transform: nil), main)
        case .triangle:
            fill(polygon([P(0.5, 0.04), P(1, 0.94), P(0, 0.94)]), main)
        case .check:
            let p = CGMutablePath()
            p.move(to: P(0.1, 0.55)); p.addLine(to: P(0.38, 0.84)); p.addLine(to: P(0.92, 0.18))
            stroke(p, main, width: unit * 0.16)
        case .cross:
            let p = CGMutablePath()
            p.move(to: P(0.14, 0.14)); p.addLine(to: P(0.86, 0.86))
            p.move(to: P(0.86, 0.14)); p.addLine(to: P(0.14, 0.86))
            stroke(p, main, width: unit * 0.17)
        case .speech:
            let body = CGRect(origin: P(0, 0), size: CGSize(width: r.width, height: r.height * 0.76))
            let p = CGMutablePath()
            p.addRoundedRect(in: body, cornerWidth: body.height * 0.3, cornerHeight: body.height * 0.3)
            p.move(to: P(0.22, 0.7)); p.addLine(to: P(0.16, 1)); p.addLine(to: P(0.42, 0.72)); p.closeSubpath()
            fill(p, main)
            for i in 0..<3 {
                let d = CGMutablePath()
                let c = P(0.32 + CGFloat(i) * 0.18, 0.38)
                d.addEllipse(in: CGRect(x: c.x - unit * 0.06, y: c.y - unit * 0.06, width: unit * 0.12, height: unit * 0.12))
                fill(d, second)
            }
        case .thought:
            let p = CGMutablePath()
            p.addEllipse(in: CGRect(origin: P(0.04, 0.12), size: CGSize(width: r.width * 0.5, height: r.height * 0.5)))
            p.addEllipse(in: CGRect(origin: P(0.3, 0.0), size: CGSize(width: r.width * 0.5, height: r.height * 0.55)))
            p.addEllipse(in: CGRect(origin: P(0.48, 0.16), size: CGSize(width: r.width * 0.5, height: r.height * 0.5)))
            p.addEllipse(in: CGRect(origin: P(0.18, 0.3), size: CGSize(width: r.width * 0.62, height: r.height * 0.42)))
            p.addEllipse(in: CGRect(origin: P(0.14, 0.78), size: CGSize(width: r.width * 0.12, height: r.height * 0.12)))
            p.addEllipse(in: CGRect(origin: P(0.04, 0.92), size: CGSize(width: r.width * 0.07, height: r.height * 0.07)))
            fill(p, main)
        case .pin:
            let p = CGMutablePath()
            p.move(to: P(0.5, 1))
            p.addCurve(to: P(0, 0.36), control1: P(0.3, 0.72), control2: P(0, 0.6))
            p.addArc(center: P(0.5, 0.36), radius: r.width * 0.5, startAngle: .pi, endAngle: 0, clockwise: false)
            p.addCurve(to: P(0.5, 1), control1: P(1, 0.6), control2: P(0.7, 0.72))
            p.closeSubpath()
            fill(p, main)
            let hole = CGMutablePath()
            let c = P(0.5, 0.36)
            hole.addEllipse(in: CGRect(x: c.x - r.width * 0.19, y: c.y - r.width * 0.19, width: r.width * 0.38, height: r.width * 0.38))
            fill(hole, second)
        case .flame:
            func flame(_ s: CGFloat, _ base: CGFloat) -> CGPath {
                let p = CGMutablePath()
                p.move(to: P(0.5, base))
                p.addCurve(to: P(0.5 - 0.5 * s, 0.62 + 0.38 * (1 - s) - (1 - base) ), control1: P(0.5 - 0.42 * s, base), control2: P(0.5 - 0.52 * s, 0.82))
                p.addCurve(to: P(0.52, 1 - s), control1: P(0.5 - 0.48 * s, 0.4), control2: P(0.42, 0.25 + (1 - s) * 0.5))
                p.addCurve(to: P(0.5 + 0.5 * s, 0.62 + 0.38 * (1 - s) - (1 - base)), control1: P(0.62, 0.3 + (1 - s) * 0.5), control2: P(0.5 + 0.5 * s, 0.45))
                p.addCurve(to: P(0.5, base), control1: P(0.5 + 0.52 * s, 0.82), control2: P(0.5 + 0.42 * s, base))
                p.closeSubpath()
                return p
            }
            fill(flame(1, 1), main)
            fill(flame(0.5, 0.98), second.copy(alpha: 0.85) ?? second)
        case .bolt:
            fill(polygon([P(0.6, 0), P(0.12, 0.58), P(0.46, 0.58), P(0.36, 1), P(0.88, 0.38), P(0.54, 0.38), P(0.7, 0)]), main)
        case .music:
            let heads = CGMutablePath()
            heads.addEllipse(in: CGRect(origin: P(0.04, 0.72), size: CGSize(width: r.width * 0.3, height: r.height * 0.22)))
            heads.addEllipse(in: CGRect(origin: P(0.6, 0.62), size: CGSize(width: r.width * 0.3, height: r.height * 0.22)))
            fill(heads, main)
            fill(polygon([P(0.28, 0.82), P(0.34, 0.82), P(0.34, 0.2), P(0.28, 0.22)]), main)
            fill(polygon([P(0.84, 0.72), P(0.9, 0.72), P(0.9, 0.08), P(0.84, 0.1)]), main)
            fill(polygon([P(0.28, 0.12), P(0.9, 0.0), P(0.9, 0.14), P(0.28, 0.26)]), main)
        case .crown:
            fill(polygon([P(0.04, 0.82), P(0.0, 0.22), P(0.28, 0.5), P(0.5, 0.1), P(0.72, 0.5), P(1, 0.22), P(0.96, 0.82)]), main)
            fill(CGPath(rect: CGRect(origin: P(0.04, 0.86), size: CGSize(width: r.width * 0.92, height: r.height * 0.12)), transform: nil), main)
            for x in [0.28, 0.5, 0.72] as [CGFloat] {
                let j = CGMutablePath()
                let c = P(x, 0.68)
                j.addEllipse(in: CGRect(x: c.x - unit * 0.055, y: c.y - unit * 0.055, width: unit * 0.11, height: unit * 0.11))
                fill(j, second)
            }
        case .smile:
            let face = CGMutablePath(); face.addEllipse(in: r); fill(face, main)
            let eyes = CGMutablePath()
            eyes.addEllipse(in: CGRect(origin: P(0.3, 0.3), size: CGSize(width: r.width * 0.1, height: r.height * 0.16)))
            eyes.addEllipse(in: CGRect(origin: P(0.6, 0.3), size: CGSize(width: r.width * 0.1, height: r.height * 0.16)))
            fill(eyes, second)
            let mouth = CGMutablePath()
            mouth.move(to: P(0.27, 0.6)); mouth.addQuadCurve(to: P(0.73, 0.6), control: P(0.5, 0.86))
            stroke(mouth, second, width: unit * 0.07)
        case .sun:
            let disc = CGMutablePath()
            disc.addEllipse(in: CGRect(x: center.x - unit * 0.26, y: center.y - unit * 0.26, width: unit * 0.52, height: unit * 0.52))
            fill(disc, main)
            let rays = CGMutablePath()
            for i in 0..<12 {
                let a = CGFloat(i) * .pi / 6
                rays.move(to: CGPoint(x: center.x + cos(a) * unit * 0.34, y: center.y + sin(a) * unit * 0.34))
                rays.addLine(to: CGPoint(x: center.x + cos(a) * unit * 0.47, y: center.y + sin(a) * unit * 0.47))
            }
            stroke(rays, main, width: unit * 0.06)
        case .moon:
            let p = CGMutablePath()
            p.addEllipse(in: r)
            p.addEllipse(in: CGRect(origin: P(0.3, -0.08), size: CGSize(width: r.width * 0.86, height: r.height * 0.86)))
            fill(p, main, evenOdd: true)
        case .cloud:
            let p = CGMutablePath()
            p.addEllipse(in: CGRect(origin: P(0.0, 0.4), size: CGSize(width: r.width * 0.4, height: r.height * 0.5)))
            p.addEllipse(in: CGRect(origin: P(0.2, 0.1), size: CGSize(width: r.width * 0.45, height: r.height * 0.62)))
            p.addEllipse(in: CGRect(origin: P(0.5, 0.25), size: CGSize(width: r.width * 0.4, height: r.height * 0.55)))
            p.addEllipse(in: CGRect(origin: P(0.64, 0.46), size: CGSize(width: r.width * 0.36, height: r.height * 0.44)))
            p.addRoundedRect(in: CGRect(origin: P(0.16, 0.6), size: CGSize(width: r.width * 0.68, height: r.height * 0.3)),
                             cornerWidth: r.height * 0.1, cornerHeight: r.height * 0.1)
            fill(p, main)
        case .tag:
            fill(polygon([P(0.3, 0), P(1, 0), P(1, 1), P(0.3, 1), P(0, 0.5)]), main)
            let hole = CGMutablePath()
            let c = P(0.24, 0.5)
            hole.addEllipse(in: CGRect(x: c.x - unit * 0.08, y: c.y - unit * 0.08, width: unit * 0.16, height: unit * 0.16))
            fill(hole, second)
        case .underlineSwoosh:
            let p = CGMutablePath()
            p.move(to: P(0.0, 0.62))
            p.addCurve(to: P(1.0, 0.3), control1: P(0.3, 0.2), control2: P(0.7, 0.12))
            p.addCurve(to: P(0.02, 0.8), control1: P(0.7, 0.42), control2: P(0.3, 0.5))
            p.closeSubpath()
            fill(p, main)
        case .frame:
            let lw = unit * 0.1
            stroke(CGPath(roundedRect: r.insetBy(dx: lw / 2, dy: lw / 2), cornerWidth: unit * 0.06, cornerHeight: unit * 0.06, transform: nil), main, width: lw)
            stroke(CGPath(rect: r.insetBy(dx: lw * 1.6, dy: lw * 1.6), transform: nil), second, width: max(1, lw * 0.2))
        }
    }
}
