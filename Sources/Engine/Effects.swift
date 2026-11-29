import Foundation
import CoreImage

// MARK: - Motion presets

/// The animated state of an overlay at one moment (entrance and exit combined).
struct MotionState: Equatable {
    enum Reveal: Equatable {
        case full
        case characters(Double)
        case words(Double)
    }

    var opacity: Double = 1
    /// Offset in canvas fractions (x right, y down).
    var dx: Double = 0
    var dy: Double = 0
    var scale: Double = 1
    /// Degrees, clockwise.
    var rotation: Double = 0
    /// 0...1 blur strength.
    var blur: Double = 0
    /// 0...1 glow strength.
    var glow: Double = 0
    var reveal: Reveal = .full

    static let rest = MotionState()
}

enum Motion {
    /// State for an item `local` seconds after its start. Entrance and exit each last `animation` seconds, at most
    /// half of the item.
    static func state(in entrance: MotionPreset, out exit: MotionPreset, local: Double, duration: Double, animation: Double) -> MotionState {
        let d = min(max(0.05, animation), max(0.05, duration / 2))
        var s = MotionState.rest
        if entrance != .none {
            s = combine(s, preset(entrance, progress: (local / d).clamped(0, 1), entering: true))
        }
        if exit != .none {
            s = combine(s, preset(exit, progress: ((duration - local) / d).clamped(0, 1), entering: false))
        }
        return s
    }

    static func combine(_ a: MotionState, _ b: MotionState) -> MotionState {
        var r = a
        r.opacity *= b.opacity
        r.dx += b.dx
        r.dy += b.dy
        r.scale *= b.scale
        r.rotation += b.rotation
        r.blur = max(a.blur, b.blur)
        r.glow = max(a.glow, b.glow)
        switch (a.reveal, b.reveal) {
        case (.full, let other): r.reveal = other
        case (let other, .full): r.reveal = other
        case (.characters(let x), .characters(let y)): r.reveal = .characters(min(x, y))
        case (.words(let x), .words(let y)): r.reveal = .words(min(x, y))
        default: r.reveal = b.reveal
        }
        r.scale = max(0.01, r.scale)
        return r
    }

    /// `progress` 0 = fully hidden, 1 = at rest. Exits run the same curve backwards.
    static func preset(_ preset: MotionPreset, progress p: Double, entering: Bool) -> MotionState {
        var s = MotionState.rest
        guard p < 1 else { return s }
        let e = Easing.easeOut.apply(p)
        let dir: Double = entering ? 1 : -1
        switch preset {
        case .none:
            break
        case .fade:
            s.opacity = e
        case .rise:
            s.opacity = e
            s.dy = (1 - e) * 0.08
        case .drop:
            s.opacity = e
            s.dy = -(1 - e) * 0.08
        case .slideLeft:
            s.opacity = min(1, p * 2.5)
            s.dx = (1 - e) * 0.3 * dir
        case .slideRight:
            s.opacity = min(1, p * 2.5)
            s.dx = -(1 - e) * 0.3 * dir
        case .pop:
            s.opacity = min(1, p * 3)
            s.scale = 0.35 + 0.65 * backOut(p)
        case .zoom:
            s.opacity = e
            s.scale = 1.7 - 0.7 * e
        case .blur:
            s.opacity = min(1, p * 1.6)
            s.blur = 1 - e
        case .typewriter:
            s.reveal = .characters(p)
        case .wordByWord:
            s.reveal = .words(p)
        case .spin:
            s.opacity = e
            s.rotation = -(1 - e) * 200 * dir
            s.scale = 0.4 + 0.6 * e
        case .bounce:
            s.opacity = min(1, p * 4)
            s.dy = -(1 - bounceOut(p)) * 0.18
        case .glow:
            s.opacity = e
            s.glow = (1 - p) * 0.9 + sin(Double.pi * p) * 0.6
        }
        return s
    }

    static func backOut(_ t: Double) -> Double {
        let c1 = 1.70158, c3 = c1 + 1
        let x = t - 1
        return 1 + c3 * x * x * x + c1 * x * x
    }

    static func bounceOut(_ t: Double) -> Double {
        let n1 = 7.5625, d1 = 2.75
        var x = t
        if x < 1 / d1 { return n1 * x * x }
        if x < 2 / d1 { x -= 1.5 / d1; return n1 * x * x + 0.75 }
        if x < 2.5 / d1 { x -= 2.25 / d1; return n1 * x * x + 0.9375 }
        x -= 2.625 / d1
        return n1 * x * x + 0.984375
    }
}

// MARK: - Transitions

/// Montara's transitions, drawn with Core Image. Both inputs are full canvas frames.
enum Transitions {
    static func apply(_ kind: TransitionKind, from a: CIImage, to b: CIImage, progress raw: Double, canvas: CGRect) -> CIImage {
        let p = Easing.easeInOut.apply(raw.clamped(0, 1))
        let W = canvas.width, H = canvas.height
        let black = CIImage(color: .black).cropped(to: canvas)
        let white = CIImage(color: .white).cropped(to: canvas)
        func dissolve(_ x: CIImage, _ y: CIImage, _ t: Double) -> CIImage {
            x.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: y, kCIInputTimeKey: t.clamped(0, 1)])
        }
        func moved(_ img: CIImage, _ dx: CGFloat, _ dy: CGFloat) -> CIImage {
            img.transformed(by: CGAffineTransform(translationX: dx, y: dy))
        }
        func scaled(_ img: CIImage, _ s: CGFloat, rotation: CGFloat = 0) -> CIImage {
            let t = CGAffineTransform(translationX: -canvas.midX, y: -canvas.midY)
                .concatenating(CGAffineTransform(scaleX: s, y: s))
                .concatenating(CGAffineTransform(rotationAngle: rotation))
                .concatenating(CGAffineTransform(translationX: canvas.midX, y: canvas.midY))
            return img.transformed(by: t)
        }
        let cp = CGFloat(p)
        let result: CIImage
        switch kind {
        case .crossDissolve:
            result = dissolve(a, b, p)
        case .fadeBlack:
            result = p < 0.5 ? dissolve(a, black, p * 2) : dissolve(black, b, (p - 0.5) * 2)
        case .fadeWhite:
            result = p < 0.5 ? dissolve(a, white, p * 2) : dissolve(white, b, (p - 0.5) * 2)
        case .slideLeft:
            result = moved(b, W * (1 - cp), 0).composited(over: a)
        case .slideRight:
            result = moved(b, -W * (1 - cp), 0).composited(over: a)
        case .slideUp:
            result = moved(b, 0, -H * (1 - cp)).composited(over: a)
        case .slideDown:
            result = moved(b, 0, H * (1 - cp)).composited(over: a)
        case .pushLeft:
            result = moved(b, W * (1 - cp), 0).composited(over: moved(a, -W * cp, 0))
        case .pushRight:
            result = moved(b, -W * (1 - cp), 0).composited(over: moved(a, W * cp, 0))
        case .zoomIn:
            result = dissolve(scaled(a, 1 + 0.6 * cp).cropped(to: canvas), scaled(b, 0.85 + 0.15 * cp).composited(over: black), p)
        case .zoomOut:
            result = dissolve(scaled(a, 1 - 0.25 * cp).composited(over: black), scaled(b, 1.4 - 0.4 * cp).cropped(to: canvas), p)
        case .wipeLeft:
            result = b.cropped(to: CGRect(x: W * (1 - cp), y: 0, width: W * cp, height: H)).composited(over: a)
        case .wipeRight:
            result = b.cropped(to: CGRect(x: 0, y: 0, width: W * cp, height: H)).composited(over: a)
        case .wipeUp:
            result = b.cropped(to: CGRect(x: 0, y: 0, width: W, height: H * cp)).composited(over: a)
        case .wipeDown:
            result = b.cropped(to: CGRect(x: 0, y: H * (1 - cp), width: W, height: H * cp)).composited(over: a)
        case .circleOpen:
            let radius = hypot(W, H) / 2
            let feather = max(W, H) * 0.04
            let r0 = (radius + feather) * cp
            let mask = CIImage.radialMask(center: CGPoint(x: canvas.midX, y: canvas.midY), inner: max(0, r0 - feather), outer: max(1, r0))
                .cropped(to: canvas)
            result = b.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: a, kCIInputMaskImageKey: mask])
        case .blur:
            let sigma = sin(Double.pi * p) * Double(max(W, H)) * 0.025
            let mixed = dissolve(a, b, p)
            result = sigma < 0.3 ? mixed : mixed.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: canvas)
        case .spin:
            let outA = scaled(a, 1 - 0.6 * cp, rotation: -.pi * cp).composited(over: black)
            let inB = scaled(b, 0.4 + 0.6 * cp, rotation: .pi * (1 - cp)).composited(over: black)
            result = dissolve(outA, inB, p)
        }
        return result.cropped(to: canvas)
    }
}

extension CIImage {
    /// White inside `inner`, fading to black at `outer`.
    static func radialMask(center: CGPoint, inner: CGFloat, outer: CGFloat) -> CIImage {
        let f = CIFilter(name: "CIRadialGradient", parameters: [
            kCIInputCenterKey: CIVector(cgPoint: center),
            "inputRadius0": inner,
            "inputRadius1": max(inner + 0.5, outer),
            "inputColor0": CIColor.white,
            "inputColor1": CIColor.black,
        ])
        return f?.outputImage ?? CIImage(color: .black)
    }
}

// MARK: - Chroma key

/// A colour cube that makes pixels near the key colour transparent, with a soft edge and spill suppression.
enum ChromaKeyCube {
    static let dimension = 32

    /// Premultiplied RGBA float cube data for CIColorCubeWithColorSpace (sRGB).
    static func make(_ key: ChromaKey, dimension n: Int) -> Data {
        let k = ycc(key.color.r, key.color.g, key.color.b)
        let threshold = key.threshold.clamped(0, 1)
        let soft = max(0.005, key.smoothness.clamped(0, 1))
        let spill = key.spill.clamped(0, 1)
        // Dominant channel of the key (green screens: g).
        let kc = [key.color.r, key.color.g, key.color.b]
        let dominant = kc.firstIndex(of: kc.max() ?? 0) ?? 1
        var cube = [Float](repeating: 0, count: n * n * n * 4)
        var i = 0
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    var rgb = [Double(ri) / Double(n - 1), Double(gi) / Double(n - 1), Double(bi) / Double(n - 1)]
                    let c = ycc(rgb[0], rgb[1], rgb[2])
                    // Distance in the colour (CbCr) plane, normalized so a neutral grey sits near 1.
                    let d = hypot(c.cb - k.cb, c.cr - k.cr) / 0.6
                    let alpha = smoothstep(threshold, threshold + soft, d)
                    if spill > 0 && alpha > 0 {
                        let others = rgb.enumerated().filter { $0.offset != dominant }.map(\.element)
                        let cap = others.max() ?? rgb[dominant]
                        if rgb[dominant] > cap {
                            let nearKey = 1 - smoothstep(threshold, threshold + soft + 0.35, d)
                            rgb[dominant] -= (rgb[dominant] - cap) * spill * max(0.35, nearKey)
                        }
                    }
                    cube[i] = Float(rgb[0] * alpha)
                    cube[i + 1] = Float(rgb[1] * alpha)
                    cube[i + 2] = Float(rgb[2] * alpha)
                    cube[i + 3] = Float(alpha)
                    i += 4
                }
            }
        }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func ycc(_ r: Double, _ g: Double, _ b: Double) -> (y: Double, cb: Double, cr: Double) {
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return (y, (b - y) / 1.8556, (r - y) / 1.5748)
    }

    static func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = ((x - e0) / max(1e-6, e1 - e0)).clamped(0, 1)
        return t * t * (3 - 2 * t)
    }
}
