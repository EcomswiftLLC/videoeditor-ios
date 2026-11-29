import Foundation
import UIKit
import CoreGraphics

/// How much of a text item is visible (typewriter and word-by-word animations reveal it progressively).
enum TextReveal: Hashable {
    case full
    case characters(Int)
    case words(Int)
}

/// Holds a CGImage in an NSCache (thread safe).
final class ImageBox {
    let image: CGImage
    init(_ image: CGImage) { self.image = image }
    var cost: Int { image.bytesPerRow * image.height }
}

/// Draws text items into CGImages at render scale with UIKit string drawing (thread safe; never touches views).
/// Images are cached by content, style, canvas size and reveal state.
enum TextRenderer {
    private static let cache: NSCache<NSString, ImageBox> = {
        let c = NSCache<NSString, ImageBox>()
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    static func purge() { cache.removeAllObjects() }

    /// Font size in pixels for a style on a canvas.
    static func fontSize(_ style: TextStyle, canvas: CGSize) -> CGFloat {
        max(4, CGFloat(style.size) * canvas.height)
    }

    /// The text item as an image whose pixel size is its natural size on a canvas of `canvas` pixels
    /// (the compositor then applies the item's scale). Nil for empty text.
    static func render(_ content: TextContent, canvas: CGSize, reveal: TextReveal = .full) -> CGImage? {
        let raw = content.style.uppercase ? content.text.uppercased() : content.text
        let string = raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : raw
        guard !string.isEmpty, canvas.width > 0, canvas.height > 0 else { return nil }
        let key = "\(content)|\(Int(canvas.width))x\(Int(canvas.height))|\(reveal)" as NSString
        if let hit = cache.object(forKey: key) { return hit.image }
        guard let image = draw(string, style: content.style, canvas: canvas, reveal: reveal) else { return nil }
        let box = ImageBox(image)
        cache.setObject(box, forKey: key, cost: box.cost)
        return image
    }

    /// Number of characters / words, for animations.
    static func revealUnits(_ content: TextContent) -> (characters: Int, words: Int) {
        let s = content.style.uppercase ? content.text.uppercased() : content.text
        return (s.count, s.split(whereSeparator: { $0 == " " || $0 == "\n" }).count)
    }

    static func attributed(_ string: String, style: TextStyle, fontSize: CGFloat) -> NSMutableAttributedString {
        let font = FontCatalog.font(style.fontID, size: fontSize)
        let para = NSMutableParagraphStyle()
        switch style.alignment {
        case .leading: para.alignment = .left
        case .center: para.alignment = .center
        case .trailing: para.alignment = .right
        }
        para.lineHeightMultiple = CGFloat(style.lineSpacing.clamped(0.6, 3))
        para.lineBreakMode = .byWordWrapping
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(cgColor: style.color.cgColor),
            .paragraphStyle: para,
            .kern: CGFloat(style.tracking.clamped(-0.1, 1)) * fontSize,
        ]
        if style.strokeWidth > 0 {
            // NSAttributedString semantics: percent of the font size, negative = stroke and fill.
            attrs[.strokeWidth] = -CGFloat(style.strokeWidth.clamped(0, 30))
            attrs[.strokeColor] = UIColor(cgColor: style.strokeColor.cgColor)
        }
        if style.shadow {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor(white: 0, alpha: 0.55)
            shadow.shadowOffset = CGSize(width: 0, height: fontSize * 0.05)
            shadow.shadowBlurRadius = fontSize * 0.14
            attrs[.shadow] = shadow
        }
        return NSMutableAttributedString(string: string, attributes: attrs)
    }

    /// Hides everything after the revealed part, keeping the full layout so lines do not jump.
    static func hiddenRange(_ string: String, reveal: TextReveal) -> NSRange? {
        let ns = string as NSString
        switch reveal {
        case .full:
            return nil
        case .characters(let n):
            let count = max(0, min(n, string.count))
            let idx = string.index(string.startIndex, offsetBy: count)
            let loc = NSRange(string.startIndex..<idx, in: string).length
            return loc < ns.length ? NSRange(location: loc, length: ns.length - loc) : nil
        case .words(let n):
            var seen = 0
            var location = ns.length
            var inWord = false
            for (i, ch) in string.enumerated() {
                let isSpace = ch == " " || ch == "\n"
                if !isSpace && !inWord {
                    if seen == n {
                        let idx = string.index(string.startIndex, offsetBy: i)
                        location = NSRange(string.startIndex..<idx, in: string).length
                        break
                    }
                    seen += 1
                }
                inWord = !isSpace
            }
            return location < ns.length ? NSRange(location: location, length: ns.length - location) : nil
        }
    }

    private static func draw(_ string: String, style: TextStyle, canvas: CGSize, reveal: TextReveal) -> CGImage? {
        let fs = fontSize(style, canvas: canvas)
        let text = attributed(string, style: style, fontSize: fs)
        if let hidden = hiddenRange(string, reveal: reveal) {
            text.addAttribute(.foregroundColor, value: UIColor.clear, range: hidden)
            text.addAttribute(.strokeColor, value: UIColor.clear, range: hidden)
            text.removeAttribute(.shadow, range: hidden)
        }
        let maxWidth = max(fs * 2, canvas.width * 0.9)
        let bounds = text.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).integral
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let padX: CGFloat = style.background == .none || style.background == .underline ? 0 : fs * 0.38
        let padY: CGFloat = style.background == .none || style.background == .underline ? 0 : fs * 0.2
        let underlineSpace: CGFloat = style.background == .underline ? fs * 0.28 : 0
        let margin = fs * 0.3 + CGFloat(style.strokeWidth) * fs / 100
        let boxSize = CGSize(width: bounds.width + padX * 2, height: bounds.height + padY * 2 + underlineSpace)
        let size = CGSize(width: ceil(boxSize.width + margin * 2), height: ceil(boxSize.height + margin * 2))
        guard size.width < 16_384, size.height < 16_384 else { return nil }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let box = CGRect(x: margin, y: margin, width: boxSize.width, height: boxSize.height)
            let bg = style.backgroundColor.cgColor
            switch style.background {
            case .none:
                break
            case .box:
                cg.setFillColor(bg)
                cg.addPath(CGPath(roundedRect: box, cornerWidth: fs * 0.16, cornerHeight: fs * 0.16, transform: nil))
                cg.fillPath()
            case .pill:
                cg.setFillColor(bg)
                let r = min(box.height / 2, fs * 0.9)
                cg.addPath(CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil))
                cg.fillPath()
            case .underline:
                cg.setFillColor(bg)
                let h = max(2, fs * 0.12)
                let bar = CGRect(x: box.minX, y: box.maxY - h, width: box.width, height: h)
                cg.addPath(CGPath(roundedRect: bar, cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
                cg.fillPath()
            }
            let textRect = CGRect(x: margin + padX, y: margin + padY, width: bounds.width, height: bounds.height)
            text.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        return image.cgImage
    }
}
