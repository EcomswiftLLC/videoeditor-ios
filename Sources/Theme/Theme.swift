import SwiftUI
import UIKit

/// Montara design tokens, from docs/DESIGN.md. Every colour, size and font of the app lives in this one file.
///
/// "Velvet night and iris": a deep indigo night for a content-first editor, one lavender-iris accent for actions and
/// selection, and champagne for the playhead and keyframes. Footage always sits on `ink`, untinted.
enum MT {
    enum Palette {
        /// App background, preview surround and launch background.
        static let ink = Color(hex: 0x0E0F1C)
        /// First surface: panels, sheets, the timeline bed.
        static let deep = Color(hex: 0x171929)
        /// Raised surface: pressed rows, chips, slider tracks, track headers.
        static let raised = Color(hex: 0x22253A)
        static let line = Color.white.opacity(0.08)
        static let lineStrong = Color.white.opacity(0.16)
        /// Primary text (16.9:1 on ink).
        static let pearl = Color(hex: 0xF2F1FA)
        /// Secondary text (8.2:1 on ink, 6.4:1 on raised).
        static let mist = Color(hex: 0xA9ABC6)
        /// Tertiary text: large text or icons only.
        static let faint = Color(hex: 0x6F7292)
        /// The accent: primary button, selection, progress, links (9.6:1 on ink).
        static let iris = Color(hex: 0xB4A6FF)
        static let irisDeep = Color(hex: 0x8D7BF5)
        /// The playhead, keyframes and snapping guides.
        static let champagne = Color(hex: 0xF4D9A8)
        /// Text and icons on iris (10.4:1).
        static let onIris = Color(hex: 0x15102E)
        static let success = Color(hex: 0x74D8A8)
        static let warning = Color(hex: 0xF4C56A)
        static let danger = Color(hex: 0xFF8E8A)
        /// Recording dot (voiceover).
        static let record = Color(hex: 0xFF5D6C)

        /// Timeline lane colours, one per kind of item.
        enum Track {
            static let video = Color(hex: 0x6F5FE0)
            static let overlay = Color(hex: 0x3E8FD0)
            static let text = Color(hex: 0xC9A867)
            static let sticker = Color(hex: 0xC06AA8)
            static let audio = Color(hex: 0x3FA486)
            static let voiceover = Color(hex: 0xD0607E)
            static let caption = Color(hex: 0x8A8FB5)
        }
    }

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 16
        static let l: CGFloat = 24
        static let xl: CGFloat = 32
        static let xxl: CGFloat = 48
    }

    enum Radius {
        static let chip: CGFloat = 10
        static let control: CGFloat = 14
        static let tile: CGFloat = 18
        static let panel: CGFloat = 24
    }

    /// Widths that keep content comfortable on iPad.
    enum Layout {
        /// Forms and settings on iPad.
        static let readable: CGFloat = 760
        static let narrow: CGFloat = 560
        static let inspector: CGFloat = 360
        static let homeRail: CGFloat = 400
        /// Editor inspector column on iPad and in landscape.
        static let editorInspector: CGFloat = 340
    }

    enum Font {
        /// Display face at an already scaled size (`mtDisplay` does the scaling).
        static func display(fixed s: CGFloat) -> SwiftUI.Font {
            if let name = displayEntry?.postScriptName { return .custom(name, fixedSize: s) }
            return .system(size: s, weight: .semibold)
        }
        /// Bricolage Grotesque (SIL OFL) when the build bundles it; the system font otherwise.
        static let displayEntry: FontEntry? = FontCatalog.bundled.first {
            $0.family.localizedCaseInsensitiveContains("Bricolage") && !$0.postScriptName.localizedCaseInsensitiveContains("Condensed")
        }
        static let headline = SwiftUI.Font.system(.headline).weight(.semibold)
        static let body = SwiftUI.Font.system(.body)
        static let callout = SwiftUI.Font.system(.callout)
        static let label = SwiftUI.Font.system(.footnote).weight(.medium)
        static let caption = SwiftUI.Font.system(.caption)
        /// Real readouts only: 4×, 3024 × 4032, 12.2 MP, 84 %.
        static let readout = SwiftUI.Font.system(.callout, design: .monospaced).monospacedDigit().weight(.medium)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension View {
    /// Full-screen background in the app's base colour.
    func mtScreen() -> some View {
        background(MT.Palette.ink.ignoresSafeArea())
    }

    func mtDisplay(_ size: CGFloat = 34) -> some View {
        modifier(MTScaledFont(kind: .display, size: size)).tracking(-0.8).foregroundStyle(MT.Palette.pearl)
    }

    func mtTitle(_ size: CGFloat = 22) -> some View {
        modifier(MTScaledFont(kind: .title, size: size)).tracking(-0.4).foregroundStyle(MT.Palette.pearl)
    }
}

/// Display and title type that follows the text size setting live, inside each screen's Dynamic Type limit.
/// `@ScaledMetric` reads the SwiftUI environment, so a change in Settings (or the audit's size sweep) re-renders the
/// heading at once; the cap keeps a headline from outgrowing the screen.
struct MTScaledFont: ViewModifier {
    enum Kind { case display, title }
    let kind: Kind
    let base: CGFloat
    @ScaledMetric private var scaledSize: CGFloat

    init(kind: Kind, size: CGFloat) {
        self.kind = kind
        self.base = size
        _scaledSize = ScaledMetric(wrappedValue: size, relativeTo: kind == .display ? .largeTitle : .title2)
    }

    func body(content: Content) -> some View {
        let s = min(scaledSize, base * (kind == .display ? 1.5 : 1.6))
        let font: SwiftUI.Font = kind == .display ? MT.Font.display(fixed: s) : .system(size: s, weight: .semibold)
        return content.font(font)
    }
}

/// Appearance for system bars, set once at launch.
enum MTAppearance {
    static func configure() {
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.titleTextAttributes = [.foregroundColor: UIColor(hex: 0xF2F1FA)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(hex: 0xF2F1FA)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = UIColor(hex: 0xB4A6FF)
        // Below iOS 26 nothing blurs what scrolls under a clear bar, so it takes the screen colour once content is behind it.
        if #unavailable(iOS 26.0) {
            let scrolled = UINavigationBarAppearance(barAppearance: nav)
            scrolled.backgroundColor = UIColor(MT.Palette.ink)
            UINavigationBar.appearance().standardAppearance = scrolled
            UINavigationBar.appearance().compactAppearance = scrolled
        }
    }
}
