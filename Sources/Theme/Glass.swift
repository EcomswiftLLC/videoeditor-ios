import SwiftUI

/// The glass panel: a blurred, lightly tinted surface with a hairline edge. Used for panels that sit over a photo.
struct MTGlass: ViewModifier {
    var radius: CGFloat = MT.Radius.panel
    var tint: Double = 0.78

    func body(content: Content) -> some View {
        content.background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(MT.Palette.deep.opacity(tint)))
                .overlay(shape.strokeBorder(MT.Palette.line, lineWidth: 1))
        }
    }
}

/// A plain surface card (no blur), for content on the app background.
struct MTCard: ViewModifier {
    var radius: CGFloat = MT.Radius.panel
    func body(content: Content) -> some View {
        content.background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            shape.fill(MT.Palette.deep).overlay(shape.strokeBorder(MT.Palette.line, lineWidth: 1))
        }
    }
}

extension View {
    func mtGlass(radius: CGFloat = MT.Radius.panel, tint: Double = 0.78) -> some View {
        modifier(MTGlass(radius: radius, tint: tint))
    }

    func mtCard(radius: CGFloat = MT.Radius.panel) -> some View {
        modifier(MTCard(radius: radius))
    }

    /// On iPad, keeps reading content a comfortable width and centred. On iPhone it changes nothing.
    func readableWidth(_ width: CGFloat = MT.Layout.readable) -> some View {
        frame(maxWidth: width).frame(maxWidth: .infinity)
    }
}

/// Large headline and one supporting line, used at the top of full screens and sheets.
struct MTHeader: View {
    let title: String
    var subtitle: String? = nil
    var size: CGFloat = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).mtDisplay(size)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle).font(MT.Font.callout).foregroundStyle(MT.Palette.mist)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One tappable row in a settings-style list: symbol, title, optional value and a chevron.
struct MTRow: View {
    let title: String
    let symbol: String
    var value: String? = nil
    var showsChevron: Bool = true
    var external: Bool = false

    var body: some View {
        HStack(spacing: MT.Space.m) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(MT.Palette.iris)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(title).font(MT.Font.body).foregroundStyle(MT.Palette.pearl)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let value {
                Text(value).font(MT.Font.callout).foregroundStyle(MT.Palette.mist)
                    .multilineTextAlignment(.trailing)
            }
            if showsChevron {
                Image(systemName: external ? "arrow.up.right" : "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MT.Palette.mist)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

/// Round icon button with a 44 pt target, used in bars.
struct MTIconButton: View {
    let symbol: String
    let label: String
    var disabled: Bool = false
    var tint: Color = MT.Palette.pearl
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(MT.Palette.deep.opacity(0.7), in: Circle())
                .overlay(Circle().strokeBorder(MT.Palette.line, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(Text(label))
    }
}
