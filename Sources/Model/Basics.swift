import Foundation
import CoreGraphics
import CoreMedia

/// Every time value in the model is in seconds (Double). The engine converts at the edge with `CMTime.mt(_:)`
/// using one shared timescale, so rounding is identical in the composition, the preview and the tests.
enum TimeMath {
    /// 600 divides 24, 25, 30 and 60 fps exactly.
    static let timescale: CMTimeScale = 600
    /// Shortest clip or item the editor allows (one frame at 30 fps, rounded up).
    static let minimumDuration: Double = 0.1
    /// Two times closer than this are treated as equal (half a frame at 60 fps).
    static let epsilon: Double = 1.0 / 120.0

    /// Rounds to the shared timescale, so model times and composition times agree exactly.
    static func quantize(_ seconds: Double) -> Double {
        (seconds * Double(timescale)).rounded() / Double(timescale)
    }

    /// "0:07.4", "1:02.0", "1:00:05.0".
    static func format(_ seconds: Double, tenths: Bool = true) -> String {
        let s = max(0, seconds.isFinite ? seconds : 0)
        let whole = Int(s)
        let h = whole / 3600, m = (whole % 3600) / 60, sec = whole % 60
        let t = Int(((s - Double(whole)) * 10).rounded(.down))
        let base = h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
        return tenths ? base + ".\(min(t, 9))" : base
    }

    /// Spoken form for VoiceOver: "7.4 seconds", "1 minute 2 seconds".
    static func spoken(_ seconds: Double) -> String {
        let s = max(0, seconds)
        if s < 60 { return String(format: "%.1f seconds", s) }
        let m = Int(s) / 60, rest = Int(s) % 60
        return "\(m) minute\(m == 1 ? "" : "s") \(rest) second\(rest == 1 ? "" : "s")"
    }
}

extension CMTime {
    /// Model seconds to composition time on the shared timescale.
    static func mt(_ seconds: Double) -> CMTime {
        CMTime(value: CMTimeValue((seconds * Double(TimeMath.timescale)).rounded()), timescale: TimeMath.timescale)
    }
}

extension CMTimeRange {
    static func mt(start: Double, duration: Double) -> CMTimeRange {
        CMTimeRange(start: .mt(start), duration: .mt(duration))
    }
}

/// A colour stored in the project (sRGB, 0...1).
struct RGBA: Codable, Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(hex: UInt32, alpha: Double = 1) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
        a = alpha
    }

    var cgColor: CGColor {
        CGColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }

    var hexString: String {
        String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    static let white = RGBA(r: 1, g: 1, b: 1)
    static let black = RGBA(r: 0, g: 0, b: 0)
    static let chromaGreen = RGBA(r: 0, g: 0.69, b: 0.25)
    static let chromaBlue = RGBA(r: 0, g: 0.28, b: 0.73)

    /// The swatches offered for text, stickers, shapes and backgrounds.
    static let swatches: [RGBA] = [
        .white, .black,
        RGBA(hex: 0xF4D9A8), RGBA(hex: 0xB4A6FF), RGBA(hex: 0xFF8E8A), RGBA(hex: 0xFFD166),
        RGBA(hex: 0x74D8A8), RGBA(hex: 0x6EC6FF), RGBA(hex: 0xFF6FB5), RGBA(hex: 0xFF9F43),
        RGBA(hex: 0x1F2A44), RGBA(hex: 0x7A7F9A),
    ]
}

/// How a value moves between two keyframes (or how a text animation eases).
enum Easing: String, Codable, CaseIterable, Identifiable {
    case linear, easeIn, easeOut, easeInOut, hold

    var id: String { rawValue }

    var title: String {
        switch self {
        case .linear: return "Linear"
        case .easeIn: return "Ease in"
        case .easeOut: return "Ease out"
        case .easeInOut: return "Smooth"
        case .hold: return "Hold"
        }
    }

    /// Maps progress 0...1 to eased progress 0...1.
    func apply(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        switch self {
        case .linear: return x
        case .easeIn: return x * x * x
        case .easeOut: let i = 1 - x; return 1 - i * i * i
        case .easeInOut: return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
        case .hold: return x < 1 ? 0 : 1
        }
    }
}

extension Double {
    func clamped(_ lower: Double, _ upper: Double) -> Double { Swift.min(Swift.max(self, lower), upper) }
}

func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
