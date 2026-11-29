import SwiftUI
import UIKit

// MARK: - Buttons

enum MTButtonKind { case primary, secondary, quiet }

struct MTButtonStyle: ButtonStyle {
    var kind: MTButtonKind = .primary
    var fullWidth: Bool = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(MT.Font.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, MT.Space.l)
            .padding(.vertical, 13)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 50)
            .background(background(pressed: configuration.isPressed))
            .overlay(
                RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous)
                    .strokeBorder(kind == .secondary ? MT.Palette.lineStrong : Color.clear, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return MT.Palette.onIris
        case .secondary: return MT.Palette.pearl
        case .quiet: return MT.Palette.iris
        }
    }

    @ViewBuilder
    private func background(pressed: Bool) -> some View {
        switch kind {
        case .primary:
            LinearGradient(
                colors: pressed ? [MT.Palette.irisDeep, MT.Palette.irisDeep] : [MT.Palette.iris, MT.Palette.irisDeep],
                startPoint: .top, endPoint: .bottom
            )
        case .secondary:
            if pressed { MT.Palette.raised } else { Color.clear }
        case .quiet:
            Color.clear
        }
    }
}

extension ButtonStyle where Self == MTButtonStyle {
    static var mtPrimary: MTButtonStyle { MTButtonStyle(kind: .primary) }
    static var mtPrimaryWide: MTButtonStyle { MTButtonStyle(kind: .primary, fullWidth: true) }
    static var mtSecondary: MTButtonStyle { MTButtonStyle(kind: .secondary) }
    static var mtSecondaryWide: MTButtonStyle { MTButtonStyle(kind: .secondary, fullWidth: true) }
    static var mtQuiet: MTButtonStyle { MTButtonStyle(kind: .quiet) }
}

// MARK: - Structure

struct MTHairline: View {
    var body: some View {
        Rectangle().fill(MT.Palette.line).frame(height: 1 / max(UITraitCollection.current.displayScale, 1))
    }
}

/// Sentence-case section title.
struct MTSectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .mtTitle(20)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Small pill used for options (format, size, mode).
struct MTChip: View {
    let title: String
    var systemImage: String? = nil
    var selected: Bool
    var enabled: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: 13, weight: .semibold)).accessibilityHidden(true) }
                Text(title).font(MT.Font.label).lineLimit(1).fixedSize()
            }
            .foregroundStyle(selected ? MT.Palette.onIris : MT.Palette.pearl)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(selected ? MT.Palette.iris : MT.Palette.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? Color.clear : MT.Palette.line, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A group of chips that wraps onto more lines instead of truncating.
struct MTChipFlow<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        FlowLayout(spacing: MT.Space.s) { content() }
    }
}

/// Lays children out left to right, wrapping to a new line when the row is full. Sizing and placement share one
/// algorithm (`rows`), so the height it asks for always matches where it puts things.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    private func rows(maxWidth: CGFloat, subviews: Subviews) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = [[]]
        var x: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth + 0.5 {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append((index, size))
            x += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let lines = rows(maxWidth: maxWidth, subviews: subviews)
        var height: CGFloat = 0
        var widest: CGFloat = 0
        for (i, line) in lines.enumerated() {
            let lineWidth = line.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(max(0, line.count - 1))
            widest = max(widest, lineWidth)
            height += (line.map { $0.size.height }.max() ?? 0) + (i > 0 ? spacing : 0)
        }
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let lines = rows(maxWidth: proposal.width ?? bounds.width, subviews: subviews)
        var y = bounds.minY
        for line in lines {
            var x = bounds.minX
            let lineHeight = line.map { $0.size.height }.max() ?? 0
            for item in line {
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += lineHeight + spacing
        }
    }
}

// MARK: - Strength slider

/// A labelled slider with its value shown as a percentage. Uses the system slider, so VoiceOver can adjust it.
struct StrengthSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var onCommit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(MT.Font.label).foregroundStyle(MT.Palette.mist)
                Spacer()
                Text(percent).font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
            }
            .accessibilityHidden(true)
            Slider(value: $value, in: range, onEditingChanged: { editing in if !editing { onCommit() } })
                .tint(MT.Palette.iris)
                .frame(minHeight: 44)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(percent))
        }
    }

    private var percent: String {
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? (value - range.lowerBound) / span : 0
        return "\(Int((fraction * 100).rounded())) %"
    }
}

// MARK: - The Montara mark

/// The brand mark, drawn with the app icon's geometry (tools/make_icon.py): two staggered clip ribbons, iris and
/// pearl, rising as two peaks that read as an M, and a champagne playhead with a diamond cap standing in the valley.
/// Where the ribbons cross, and where the playhead crosses them, a hairline is cut out, so it works on any background.
struct MontaraMark: View {
    var color: Color = MT.Palette.iris

    // Icon design units (1024 square). The mark occupies roughly x 140...884, y 160...820.
    private static let ribbonA: [CGPoint] = [CGPoint(x: 200, y: 760), CGPoint(x: 392, y: 300), CGPoint(x: 521, y: 626)]
    private static let ribbonB: [CGPoint] = [CGPoint(x: 452, y: 760), CGPoint(x: 648, y: 400), CGPoint(x: 824, y: 760)]
    private static let ribbonWidth: CGFloat = 118
    private static let gap: CGFloat = 16
    private static let playX: CGFloat = 556
    private static let playTop: CGFloat = 196
    private static let playBottom: CGFloat = 860
    private static let playWidth: CGFloat = 22
    /// The square of design space shown (centred on the mark).
    private static let box = CGRect(x: 120, y: 140, width: 784, height: 784)

    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let k = side / Self.box.width
            let ox = (size.width - side) / 2 - Self.box.minX * k
            let oy = (size.height - side) / 2 - Self.box.minY * k
            func pt(_ p: CGPoint) -> CGPoint { CGPoint(x: ox + p.x * k, y: oy + p.y * k) }
            func line(_ pts: [CGPoint]) -> Path {
                var path = Path()
                path.addLines(pts.map(pt))
                return path
            }
            func stroke(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width * k, lineCap: .round, lineJoin: .round) }
            func playhead(grow: CGFloat) -> Path {
                var path = Path()
                let w = (Self.playWidth + 2 * grow) * k
                let x = ox + Self.playX * k
                path.addRoundedRect(in: CGRect(x: x - w / 2, y: oy + (Self.playTop + 40 - grow) * k, width: w,
                                               height: (Self.playBottom - Self.playTop - 40 + 2 * grow) * k),
                                    cornerSize: CGSize(width: w / 2, height: w / 2))
                let cap = (34 + grow * 1.41) * k
                let cy = oy + (Self.playTop + 34) * k
                path.move(to: CGPoint(x: x, y: cy - cap))
                path.addLine(to: CGPoint(x: x + cap, y: cy))
                path.addLine(to: CGPoint(x: x, y: cy + cap))
                path.addLine(to: CGPoint(x: x - cap, y: cy))
                path.closeSubpath()
                return path
            }
            let a = line(Self.ribbonA), b = line(Self.ribbonB)
            ctx.drawLayer { layer in
                layer.stroke(a, with: .color(color), style: stroke(Self.ribbonWidth))
                // The pearl ribbon passes over the iris one, separated by a cut hairline.
                layer.blendMode = .destinationOut
                layer.stroke(b, with: .color(.black), style: stroke(Self.ribbonWidth + 2 * Self.gap))
                layer.blendMode = .normal
                layer.stroke(b, with: .color(MT.Palette.pearl), style: stroke(Self.ribbonWidth))
                // The playhead splits what it crosses.
                layer.blendMode = .destinationOut
                layer.fill(playhead(grow: Self.gap), with: .color(.black))
                layer.blendMode = .normal
                layer.fill(playhead(grow: 0), with: .color(MT.Palette.champagne))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - Haptics

enum MTHaptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}
