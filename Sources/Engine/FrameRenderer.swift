import Foundation
import CoreImage
import CoreVideo
import CoreMedia
import Metal
import UIKit

/// Renders one frame of a `RenderPlan` with Core Image: background, main clips (transform, colour, LUT, chroma key,
/// keyframes, transitions) and overlays (media, text, stickers with blend modes and motion presets).
/// Thread safe: everything it reads is immutable or behind thread-safe caches.
final class FrameRenderer: @unchecked Sendable {
    static let shared = FrameRenderer()

    /// One shared Core Image context (Metal when the device has a GPU).
    let context: CIContext
    let sRGB: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private let photoCache = NSCache<NSString, CIImageBox>()
    private let cubeCache = NSCache<NSString, DataBox>()
    private var memoryObserver: NSObjectProtocol?

    private init() {
        if let device = MTLCreateSystemDefaultDevice() {
            context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        } else {
            context = CIContext(options: [.cacheIntermediates: false])
        }
        photoCache.totalCostLimit = 160 * 1024 * 1024
        cubeCache.countLimit = 24
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                                object: nil, queue: nil) { _ in
            EngineMemory.purgeAll()
        }
    }

    func purge() {
        photoCache.removeAllObjects()
        cubeCache.removeAllObjects()
        context.clearCaches()
    }

    // MARK: Frame

    /// The finished, opaque frame at `time` (timeline seconds). `frames` holds the decoded source frames by track id.
    func render(_ plan: RenderPlan, time: Double, frames: [CMPersistentTrackID: CIImage]) -> CIImage {
        let size = plan.renderSize
        let canvas = CGRect(origin: .zero, size: size)
        let black = CIImage(color: .black).cropped(to: canvas)
        let mains = plan.activeMains(at: time)
        var frame: CIImage
        if mains.count >= 2, let incoming = mains.last, let transition = incoming.transition, incoming.overlapIn > TimeMath.epsilon {
            let outgoing = mains[mains.count - 2]
            let a = mainFrame(outgoing, plan: plan, time: time, frames: frames)
            let b = mainFrame(incoming, plan: plan, time: time, frames: frames)
            let p = ((time - incoming.start) / incoming.overlapIn).clamped(0, 1)
            frame = Transitions.apply(transition.kind, from: a, to: b, progress: p, canvas: canvas)
        } else if let m = mains.last {
            frame = mainFrame(m, plan: plan, time: time, frames: frames)
        } else {
            frame = emptyBackground(plan, canvas: canvas)
        }
        for o in plan.activeOverlays(at: time) {
            frame = composite(o, over: frame, plan: plan, time: time, frames: frames)
        }
        return frame.cropped(to: canvas).composited(over: black)
    }

    private func emptyBackground(_ plan: RenderPlan, canvas: CGRect) -> CIImage {
        if case .color(let c) = plan.background { return CIImage(color: CIColor(cgColor: c.cgColor)).cropped(to: canvas) }
        return CIImage(color: .black).cropped(to: canvas)
    }

    /// A main clip on its own background, cropped to the canvas.
    func mainFrame(_ m: RenderMain, plan: RenderPlan, time: Double, frames: [CMPersistentTrackID: CIImage]) -> CIImage {
        let canvas = CGRect(origin: .zero, size: plan.renderSize)
        guard let source = sourceImage(m.source, frames: frames, maxPixel: plan.renderSize) else {
            return emptyBackground(plan, canvas: canvas)
        }
        let local = time - m.start
        let geometry = applyGeometry(source, visual: m.visual)
        let colored = applyColor(geometry, visual: m.visual, lutURL: m.lutURL, time: time, preview: plan.isPreview)
        let keyed = m.visual.chromaKey.map { applyChromaKey(colored, key: $0) } ?? colored
        let bg: CIImage
        switch plan.background {
        case .color(let c): bg = CIImage(color: CIColor(cgColor: c.cgColor)).cropped(to: canvas)
        case .blur:
            // A keyed clip would blur its own green screen into the background: use black behind it instead.
            bg = m.visual.chromaKey == nil ? blurredFill(colored, canvas: canvas) : CIImage(color: .black).cropped(to: canvas)
        }
        let transform = m.placement.transform(at: local)
        let placed = place(keyed, transform: transform, canvas: canvas, fitScale: fitScale(keyed.extent.size, canvas: canvas.size, mode: m.visual.fit))
        return blend(placed, over: bg, mode: .normal).cropped(to: canvas)
    }

    // MARK: Sources

    func sourceImage(_ source: RenderSource, frames: [CMPersistentTrackID: CIImage], maxPixel: CGSize) -> CIImage? {
        switch source {
        case .none:
            return nil
        case .track(let id, let transform, _):
            guard let raw = frames[id] else { return nil }
            return Self.oriented(raw, preferredTransform: transform)
        case .photo(let url):
            return photo(url, maxPixel: Int(max(maxPixel.width, maxPixel.height) * 1.5))
        }
    }

    /// A decoded photo at most `maxPixel` on the long side, cached.
    func photo(_ url: URL, maxPixel: Int) -> CIImage? {
        let key = "\(url.path)|\(maxPixel)" as NSString
        if let hit = photoCache.object(forKey: key) { return hit.image }
        guard let cg = ImageFiles.downsampled(url, maxPixel: maxPixel) else { return nil }
        let image = CIImage(cgImage: cg)
        photoCache.setObject(CIImageBox(image), forKey: key, cost: cg.bytesPerRow * cg.height)
        return image
    }

    /// Applies a track's preferredTransform (the rotation recorded by the camera) and moves the result to the origin.
    static func oriented(_ image: CIImage, preferredTransform t: CGAffineTransform) -> CIImage {
        let orientation: CGImagePropertyOrientation
        switch (t.a.rounded(), t.b.rounded(), t.c.rounded(), t.d.rounded()) {
        case (0, 1, -1, 0): orientation = .right
        case (0, -1, 1, 0): orientation = .left
        case (-1, 0, 0, -1): orientation = .down
        case (-1, 0, 0, 1): orientation = .upMirrored
        case (1, 0, 0, -1): orientation = .downMirrored
        case (0, 1, 1, 0): orientation = .leftMirrored
        case (0, -1, -1, 0): orientation = .rightMirrored
        default: orientation = .up
        }
        let o = orientation == .up ? image : image.oriented(orientation)
        return o.transformed(by: CGAffineTransform(translationX: -o.extent.minX, y: -o.extent.minY))
    }

    // MARK: Geometry

    /// Crop (normalized, top-left origin), quarter turns clockwise and flips.
    func applyGeometry(_ image: CIImage, visual: VisualSettings) -> CIImage {
        var img = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let crop = visual.crop.normalized()
        if !crop.isFull {
            let e = img.extent
            let rect = CGRect(x: e.width * crop.x, y: e.height * (1 - crop.y - crop.height),
                              width: e.width * crop.width, height: e.height * crop.height).integral
            img = img.cropped(to: rect)
        }
        switch ((visual.quarterTurns % 4) + 4) % 4 {
        case 1: img = img.oriented(.right)
        case 2: img = img.oriented(.down)
        case 3: img = img.oriented(.left)
        default: break
        }
        if visual.flipHorizontal { img = img.oriented(.upMirrored) }
        if visual.flipVertical { img = img.oriented(.downMirrored) }
        return img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
    }

    func fitScale(_ size: CGSize, canvas: CGSize, mode: FitMode) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        let sx = canvas.width / size.width, sy = canvas.height / size.height
        return mode == .fit ? min(sx, sy) : max(sx, sy)
    }

    /// Positions an image: centre at (x, y) of the canvas (top-left normalized), scaled, rotated clockwise, faded.
    func place(_ image: CIImage, transform tr: Transform2D, canvas: CGRect, fitScale: CGFloat,
               extraScale: Double = 1, offset: CGPoint = .zero, extraRotation: Double = 0, extraOpacity: Double = 1) -> CIImage {
        let e = image.extent
        let s = fitScale * CGFloat(tr.scale.clamped(Transform2D.minScale, Transform2D.maxScale) * extraScale)
        let angle = -CGFloat((tr.rotation + extraRotation) * .pi / 180)
        let cx = CGFloat(tr.x + Double(offset.x)) * canvas.width
        let cy = (1 - CGFloat(tr.y + Double(offset.y))) * canvas.height
        let t = CGAffineTransform(translationX: -e.midX, y: -e.midY)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(translationX: cx, y: cy))
        let moved = image.transformed(by: t)
        return Self.faded(moved, opacity: tr.opacity.clamped(0, 1) * extraOpacity)
    }

    static func faded(_ image: CIImage, opacity: Double) -> CIImage {
        guard opacity < 0.999 else { return image }
        let o = CGFloat(max(0, opacity))
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: o, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: o, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: o, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: o),
        ])
    }

    /// The footage enlarged to fill the canvas and blurred (canvas background "Blur").
    func blurredFill(_ image: CIImage, canvas: CGRect) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return CIImage(color: .black).cropped(to: canvas) }
        // Blur a copy at 1/8 of the canvas size, then scale it up: the same look for a fraction of the work.
        let down: CGFloat = 8
        let small = CGRect(x: 0, y: 0, width: max(2, canvas.width / down), height: max(2, canvas.height / down))
        let s = max(small.width / e.width, small.height / e.height) * 1.08
        let t = CGAffineTransform(translationX: -e.midX, y: -e.midY)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: small.midX, y: small.midY))
        let sigma = Double(max(small.width, small.height)) * 0.035
        let blurred = image.transformed(by: t).clampedToExtent()
            .applyingGaussianBlur(sigma: sigma)
            .cropped(to: small)
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.45])
        let up = CGAffineTransform(scaleX: canvas.width / small.width, y: canvas.height / small.height)
        return blurred.clampedToExtent().transformed(by: up).cropped(to: canvas)
    }

    // MARK: Colour

    func applyColor(_ image: CIImage, visual: VisualSettings, lutURL: URL?, time: Double, preview: Bool) -> CIImage {
        var img = image
        let look = Look.find(visual.lookID)
        let li = visual.lookIntensity.clamped(0, 1)
        var adj = visual.adjustments
        if let look { adj = Self.combine(adj, look.adjustments, weight: li) }
        img = applyAdjustments(img, adj, time: time)
        if let look {
            if look.shadowTint != nil || look.highlightTint != nil {
                img = splitTone(img, shadow: look.shadowTint, highlight: look.highlightTint, amount: 0.55 * li)
            }
            if look.monochrome {
                img = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 - li])
            }
        }
        if let lutURL, visual.lutIntensity > 0.001, let cube = lutCube(lutURL) {
            var input = img
            if cube.domainMin != [0, 0, 0] || cube.domainMax != [1, 1, 1] {
                let span = zip(cube.domainMax, cube.domainMin).map { max(1e-6, $0 - $1) }
                input = img.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: CGFloat(1 / span[0]), y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: CGFloat(1 / span[1]), z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(1 / span[2]), w: 0),
                    "inputBiasVector": CIVector(x: CGFloat(-cube.domainMin[0] / span[0]), y: CGFloat(-cube.domainMin[1] / span[1]),
                                                z: CGFloat(-cube.domainMin[2] / span[2]), w: 0),
                ])
            }
            let graded = input.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": cube.dimension,
                "inputCubeData": cube.data,
                "inputColorSpace": sRGB,
            ])
            img = mix(img, graded, amount: visual.lutIntensity)
        }
        return img.cropped(to: image.extent)
    }

    static func combine(_ a: Adjustments, _ b: Adjustments, weight w: Double) -> Adjustments {
        var r = a
        r.exposure += b.exposure * w
        r.contrast += b.contrast * w
        r.saturation += b.saturation * w
        r.temperature += b.temperature * w
        r.tint += b.tint * w
        r.highlights += b.highlights * w
        r.shadows += b.shadows * w
        r.vignette += b.vignette * w
        r.sharpness += b.sharpness * w
        r.fade += b.fade * w
        r.grain += b.grain * w
        return r
    }

    func applyAdjustments(_ image: CIImage, _ a: Adjustments, time: Double) -> CIImage {
        guard !a.isNeutral else { return image }
        let extent = image.extent
        var img = image
        if abs(a.exposure) > 0.001 {
            img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: a.exposure.clamped(-3, 3)])
        }
        if abs(a.contrast) > 0.001 || abs(a.saturation) > 0.001 {
            img = img.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + a.contrast.clamped(-1, 1) * 0.5,
                kCIInputSaturationKey: max(0, 1 + a.saturation.clamped(-1, 1)),
                kCIInputBrightnessKey: 0,
            ])
        }
        if abs(a.temperature) > 0.001 || abs(a.tint) > 0.001 {
            let t = CGFloat(a.temperature.clamped(-1, 1)), g = CGFloat(a.tint.clamped(-1, 1))
            img = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 + 0.14 * t + 0.04 * g, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1 - 0.1 * g + 0.02 * t, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 - 0.14 * t + 0.04 * g, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        }
        if a.shadows != 0 || a.highlights < 0 {
            img = img.applyingFilter("CIHighlightShadowAdjust", parameters: [
                "inputShadowAmount": a.shadows.clamped(-1, 1),
                "inputHighlightAmount": 1 - max(0, -a.highlights.clamped(-1, 1)) * 0.75,
            ])
        }
        if a.highlights > 0.001 {
            let h = CGFloat(a.highlights.clamped(0, 1))
            img = img.applyingFilter("CIToneCurve", parameters: [
                "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 0.25, y: 0.25),
                "inputPoint2": CIVector(x: 0.5, y: 0.5 + 0.03 * h), "inputPoint3": CIVector(x: 0.75, y: 0.75 + 0.12 * h),
                "inputPoint4": CIVector(x: 1, y: 1),
            ])
        }
        if a.fade > 0.001 {
            let f = CGFloat(a.fade.clamped(0, 1)) * 0.16
            img = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 1 - f, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1 - f, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 1 - f, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: f, y: f, z: f, w: 0),
            ])
        }
        if a.sharpness > 0.001 {
            img = img.applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: a.sharpness.clamped(0, 1) * 0.9,
                                                                        kCIInputRadiusKey: 1.6])
        }
        if a.vignette > 0.001 {
            img = img.applyingFilter("CIVignetteEffect", parameters: [
                kCIInputCenterKey: CIVector(x: extent.midX, y: extent.midY),
                kCIInputRadiusKey: max(extent.width, extent.height) * 0.62,
                kCIInputIntensityKey: a.vignette.clamped(0, 1),
                "inputFalloff": 0.55,
            ])
        }
        if a.grain > 0.001 {
            // Fresh noise every frame (offset by time), soft-light blended.
            let shift = CGFloat((time * 977).truncatingRemainder(dividingBy: 4096))
            let noise = CIFilter(name: "CIRandomGenerator")?.outputImage?
                .transformed(by: CGAffineTransform(translationX: shift, y: shift * 0.61))
                .applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                    "inputBVector": CIVector(x: 1, y: 0, z: 0, w: 0),
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                ])
                .cropped(to: extent)
            if let noise {
                let grained = noise.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img])
                img = mix(img, grained, amount: a.grain.clamped(0, 1) * 0.55)
            }
        }
        return img.cropped(to: extent)
    }

    func splitTone(_ image: CIImage, shadow: RGBA?, highlight: RGBA?, amount: Double) -> CIImage {
        let e = image.extent
        func tinted(_ c: RGBA?) -> CIImage {
            guard let c else { return image }
            let color = CIImage(color: CIColor(cgColor: c.cgColor)).cropped(to: e)
            return color.applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: image])
        }
        let luminance = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
        let toned = tinted(highlight).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: tinted(shadow),
            kCIInputMaskImageKey: luminance,
        ])
        return mix(image, toned.cropped(to: e), amount: amount)
    }

    /// `a` crossfaded towards `b` by `amount` (0...1).
    func mix(_ a: CIImage, _ b: CIImage, amount: Double) -> CIImage {
        if amount >= 0.999 { return b }
        if amount <= 0.001 { return a }
        return a.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: b, kCIInputTimeKey: amount])
    }

    func lutCube(_ url: URL) -> LUTCube? {
        let key = url.path as NSString
        if let hit = cubeCache.object(forKey: key), let cube = hit.value as? LUTCube { return cube }
        guard let cube = try? LUTLoader.load(url) else { return nil }
        cubeCache.setObject(DataBox(cube), forKey: key)
        return cube
    }

    // MARK: Chroma key

    func applyChromaKey(_ image: CIImage, key: ChromaKey) -> CIImage {
        let cacheKey = "chroma|\(key.color.hexString)|\(key.threshold)|\(key.smoothness)|\(key.spill)" as NSString
        let data: Data
        if let hit = cubeCache.object(forKey: cacheKey), let d = hit.value as? Data {
            data = d
        } else {
            data = ChromaKeyCube.make(key, dimension: ChromaKeyCube.dimension)
            cubeCache.setObject(DataBox(data), forKey: cacheKey)
        }
        return image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": ChromaKeyCube.dimension,
            "inputCubeData": data,
            "inputColorSpace": sRGB,
        ]).cropped(to: image.extent)
    }

    // MARK: Overlays

    func composite(_ o: RenderOverlay, over base: CIImage, plan: RenderPlan, time: Double, frames: [CMPersistentTrackID: CIImage]) -> CIImage {
        let canvas = CGRect(origin: .zero, size: plan.renderSize)
        let local = time - o.start
        let duration = o.end - o.start
        let motion = Motion.state(in: o.animationIn, out: o.animationOut, local: local, duration: duration, animation: o.animationDuration)
        let tr = o.placement.transform(at: local)
        let offset = CGPoint(x: motion.dx, y: motion.dy)
        var placed: CIImage
        switch o.content {
        case .media(let source, let visual, let lutURL):
            guard let src = sourceImage(source, frames: frames, maxPixel: plan.renderSize) else { return base }
            var img = applyGeometry(src, visual: visual)
            img = applyColor(img, visual: visual, lutURL: lutURL, time: time, preview: plan.isPreview)
            if let key = visual.chromaKey { img = applyChromaKey(img, key: key) }
            placed = place(img, transform: tr, canvas: canvas, fitScale: fitScale(img.extent.size, canvas: canvas.size, mode: .fit),
                           extraScale: motion.scale, offset: offset, extraRotation: motion.rotation, extraOpacity: motion.opacity)
        case .text(let text):
            let units = TextRenderer.revealUnits(text)
            let reveal: TextReveal
            switch motion.reveal {
            case .full: reveal = .full
            case .characters(let f): reveal = .characters(Int((Double(units.characters) * f).rounded(.down)))
            case .words(let f): reveal = .words(Int((Double(units.words) * f).rounded(.up)))
            }
            guard let cg = TextRenderer.render(text, canvas: plan.renderSize, reveal: reveal) else { return base }
            placed = place(CIImage(cgImage: cg), transform: tr, canvas: canvas, fitScale: 1,
                           extraScale: motion.scale, offset: offset, extraRotation: motion.rotation, extraOpacity: motion.opacity)
        case .sticker(let sticker):
            let natural = StickerRenderer.naturalSize(sticker.shape, canvas: plan.renderSize)
            // Draw at the final size so edges stay crisp at any scale.
            let k = CGFloat(tr.scale.clamped(Transform2D.minScale, Transform2D.maxScale) * motion.scale)
            let target = CGSize(width: min(4096, max(2, natural.width * k)), height: min(4096, max(2, natural.height * k)))
            let quantized = CGSize(width: (target.width / 4).rounded(.up) * 4, height: (target.height / 4).rounded(.up) * 4)
            guard let cg = StickerRenderer.render(sticker, size: quantized) else { return base }
            let drawn = CIImage(cgImage: cg)
            let fit = natural.width * k / max(1, drawn.extent.width) / CGFloat(tr.scale.clamped(Transform2D.minScale, Transform2D.maxScale) * motion.scale)
            placed = place(drawn, transform: tr, canvas: canvas, fitScale: fit,
                           extraScale: motion.scale, offset: offset, extraRotation: motion.rotation, extraOpacity: motion.opacity)
        }
        if motion.blur > 0.001 {
            let sigma = Double(motion.blur) * Double(canvas.height) * 0.012
            placed = placed.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: placed.extent.insetBy(dx: -CGFloat(sigma) * 3, dy: -CGFloat(sigma) * 3))
        }
        if motion.glow > 0.001 {
            let sigma = Double(canvas.height) * 0.012
            let halo = Self.faded(placed.applyingGaussianBlur(sigma: sigma), opacity: min(1, motion.glow))
            placed = placed.composited(over: halo)
        }
        return blend(placed, over: base, mode: o.placement.blend)
    }

    func blend(_ top: CIImage, over base: CIImage, mode: BlendMode) -> CIImage {
        let name: String
        switch mode {
        case .normal: return top.composited(over: base)
        case .multiply: name = "CIMultiplyBlendMode"
        case .screen: name = "CIScreenBlendMode"
        case .overlay: name = "CIOverlayBlendMode"
        case .softLight: name = "CISoftLightBlendMode"
        case .hardLight: name = "CIHardLightBlendMode"
        case .darken: name = "CIDarkenBlendMode"
        case .lighten: name = "CILightenBlendMode"
        case .difference: name = "CIDifferenceBlendMode"
        case .colorDodge: name = "CIColorDodgeBlendMode"
        case .colorBurn: name = "CIColorBurnBlendMode"
        case .add: name = "CIAdditionCompositing"
        }
        return top.applyingFilter(name, parameters: [kCIInputBackgroundImageKey: base])
    }

    // MARK: Output

#if DEBUG
    /// Mean colour of an image (tests and checks).
    func averageColor(_ image: CIImage) -> (r: Double, g: Double, b: Double) {
        let e = image.extent
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: e)])
        var px = [UInt8](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: sRGB)
        return (Double(px[0]) / 255, Double(px[1]) / 255, Double(px[2]) / 255)
    }
#endif
}

final class CIImageBox {
    let image: CIImage
    init(_ image: CIImage) { self.image = image }
}

final class DataBox {
    let value: Any
    init(_ value: Any) { self.value = value }
}

/// Releases every engine cache (memory warnings, leaving the editor).
enum EngineMemory {
    static func purgeAll() {
        FrameRenderer.shared.purge()
        TextRenderer.purge()
        StickerRenderer.purge()
        ThumbnailCache.shared.removeAll()
    }
}
