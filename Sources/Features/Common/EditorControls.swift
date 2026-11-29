import SwiftUI
import UIKit

// MARK: - Colours

extension RGBA {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }

    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: Double(r).clamped(0, 1), g: Double(g).clamped(0, 1), b: Double(b).clamped(0, 1), a: Double(a).clamped(0, 1))
    }

    /// Spoken names for the swatches (same order as `RGBA.swatches`).
    static let swatchNames = ["White", "Black", "Champagne", "Iris", "Coral", "Sun", "Mint", "Sky", "Rose", "Tangerine", "Navy", "Slate"]

    func sameColour(_ other: RGBA) -> Bool {
        abs(r - other.r) < 0.01 && abs(g - other.g) < 0.01 && abs(b - other.b) < 0.01
    }
}

// MARK: - Panel building blocks

/// A titled group inside a tool panel.
struct PanelSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            Text(title)
                .font(MT.Font.label)
                .foregroundStyle(MT.Palette.mist)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A short explanatory line under a control.
struct PanelNote: View {
    let text: String
    var body: some View {
        Text(text)
            .font(MT.Font.caption)
            .foregroundStyle(MT.Palette.mist)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Slider with its title and a readable value. VoiceOver hears the same value.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    var format: (Double) -> String = { "\(Int(($0 * 100).rounded())) %" }
    var onEnd: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(MT.Font.label).foregroundStyle(MT.Palette.mist)
                Spacer(minLength: 8)
                Text(format(value)).font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
            }
            .accessibilityHidden(true)
            slider
                .tint(MT.Palette.iris)
                .frame(minHeight: 44)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(format(value)))
        }
    }

    @ViewBuilder private var slider: some View {
        if let step {
            Slider(value: $value, in: range, step: step, onEditingChanged: { editing in if !editing { onEnd() } })
        } else {
            Slider(value: $value, in: range, onEditingChanged: { editing in if !editing { onEnd() } })
        }
    }

    static func signedPercent(_ v: Double) -> String {
        let n = Int((v * 100).rounded())
        return n > 0 ? "+\(n)" : "\(n)"
    }

    static func seconds(_ v: Double) -> String { String(format: "%.1f s", v) }
}

/// A row of colour swatches plus the system colour picker.
struct SwatchRow: View {
    let selected: RGBA
    var allowsOpacity: Bool = false
    var title: String = "Colour"
    let onPick: (RGBA) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(RGBA.swatches.enumerated()), id: \.offset) { index, swatch in
                    swatchButton(swatch, name: index < RGBA.swatchNames.count ? RGBA.swatchNames[index] : swatch.hexString)
                }
                ColorPicker(selection: Binding(get: { selected.color }, set: { onPick(RGBA($0)) }), supportsOpacity: allowsOpacity) {
                    Text("Custom \(title.lowercased())")
                }
                .labelsHidden()
                .frame(width: 44, height: 44)
                .accessibilityLabel(Text("Custom \(title.lowercased())"))
            }
            .padding(.vertical, 2)
        }
    }

    private func swatchButton(_ swatch: RGBA, name: String) -> some View {
        let isOn = selected.sameColour(swatch)
        return Button {
            var picked = swatch
            if allowsOpacity { picked.a = selected.a }
            onPick(picked)
        } label: {
            Circle()
                .fill(swatch.color)
                .frame(width: 30, height: 30)
                .overlay(Circle().strokeBorder(MT.Palette.lineStrong, lineWidth: 1))
                .overlay(Circle().strokeBorder(isOn ? MT.Palette.iris : .clear, lineWidth: 2).padding(-4))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(name))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// On/off row with a 44 pt target.
struct PanelToggle: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).font(MT.Font.body).foregroundStyle(MT.Palette.pearl)
        }
        .tint(MT.Palette.iris)
        .frame(minHeight: 44)
    }
}

/// A wide, quiet action row used inside panels (icon + title).
struct PanelActionButton: View {
    let title: String
    let symbol: String
    var role: ButtonRole? = nil
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: MT.Space.s) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 22).accessibilityHidden(true)
                Text(title).font(MT.Font.callout.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(role == .destructive ? MT.Palette.danger : MT.Palette.pearl)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(MT.Palette.raised, in: RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .hoverEffect(.highlight)
    }
}

/// Square tile with a symbol and a title (transitions, looks without pictures, presets).
struct PanelTile: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium)).frame(height: 24).accessibilityHidden(true)
                Text(title).font(MT.Font.caption).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
            }
            .foregroundStyle(selected ? MT.Palette.onIris : MT.Palette.pearl)
            .frame(maxWidth: .infinity, minHeight: 72)
            .padding(.horizontal, 4)
            .background(selected ? MT.Palette.iris : MT.Palette.raised, in: RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .hoverEffect(.highlight)
    }
}

/// Glass status card (import, reverse, captions).
struct BusyCard: View {
    let busy: BusyState
    var onCancel: (() -> Void)?

    var body: some View {
        VStack(spacing: MT.Space.s) {
            if let p = busy.progress {
                ProgressView(value: p).tint(MT.Palette.iris).frame(width: 180)
                Text("\(Int((p * 100).rounded())) %").font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
            } else {
                ProgressView().tint(MT.Palette.iris)
            }
            Text(busy.title).font(MT.Font.callout).foregroundStyle(MT.Palette.pearl).multilineTextAlignment(.center)
            if busy.cancellable, let onCancel {
                Button("Cancel", action: onCancel).buttonStyle(.mtQuiet)
            }
        }
        .padding(MT.Space.m)
        .frame(maxWidth: 280)
        .mtGlass(radius: MT.Radius.tile)
        .accessibilityElement(children: .contain)
    }
}
