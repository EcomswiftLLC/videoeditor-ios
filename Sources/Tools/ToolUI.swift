import SwiftUI
import AVKit
import UIKit

// Pieces shared by the Compress and Convert screens, built from the Montara tokens.

extension View {
    /// The screen background and title style of a tool screen.
    func toolScreen() -> some View {
        mtScreen()
            .navigationBarTitleDisplayMode(.inline)
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    /// A full-width surface card with standard padding.
    func toolCard(padding: CGFloat = MT.Space.m) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mtCard(radius: MT.Radius.tile)
    }
}

extension View {
    /// A file name on one line, shortened in the middle; on up to three lines at accessibility text sizes.
    func toolFileName() -> some View { modifier(ToolFileName()) }
}

private struct ToolFileName: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.lineLimit(typeSize.isAccessibilitySize ? 3 : 1).truncationMode(.middle)
    }
}

/// "Close" on the first screen of a tool, back to Montara's home screen.
struct ToolCloseItem: ToolbarContent {
    let close: () -> Void
    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Close", action: close)
                .foregroundStyle(MT.Palette.iris)
                .accessibilityIdentifier("toolClose")
        }
    }
}

/// A labelled set of chips where one is chosen. Wraps instead of scrolling, so nothing is hidden off screen.
struct ToolChoices<T: Hashable>: View {
    let title: String
    let options: [(T, String)]
    let selected: T
    let pick: (T) -> Void

    var body: some View {
        PanelSection(title: title) {
            MTChipFlow {
                ForEach(options.indices, id: \.self) { index in
                    MTChip(title: options[index].1, selected: options[index].0 == selected) { pick(options[index].0) }
                }
            }
        }
    }
}

extension ToolChoices {
    init(title: String, options: [(T, String)], selection: Binding<T>) {
        self.init(title: title, options: options, selected: selection.wrappedValue) { selection.wrappedValue = $0 }
    }
}

/// A selectable tile with a title and one or two lines of explanation (formats, presets).
struct ToolTile: View {
    let title: String
    let detail: String
    var symbol: String? = nil
    let selected: Bool
    var identifier: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: MT.Space.xs) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(selected ? MT.Palette.onIris : MT.Palette.iris)
                        .frame(height: 22)
                }
                Text(title).font(MT.Font.headline).foregroundStyle(selected ? MT.Palette.onIris : MT.Palette.pearl)
                    .multilineTextAlignment(.leading)
                Text(detail).font(MT.Font.caption).foregroundStyle(selected ? MT.Palette.onIris : MT.Palette.mist)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(selected ? MT.Palette.iris : MT.Palette.deep,
                        in: RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous)
                .strokeBorder(selected ? Color.clear : MT.Palette.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(title). \(detail)"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(identifier)
    }
}

/// A still from a file, or a symbol while there is none.
struct ToolThumbnail: View {
    let image: UIImage?
    var symbol: String = "film"
    var width: CGFloat = 60
    var height: CGFloat = 60

    var body: some View {
        ZStack {
            MT.Palette.raised
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(MT.Palette.mist)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A short result message ("Saved to Photos") that goes away by itself and is read out by VoiceOver.
struct ToolMessage: Equatable, Identifiable {
    let id = UUID()
    let text: String
    var isError = false
}

private struct ToolMessageOverlay: ViewModifier {
    @Binding var message: ToolMessage?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    Label(message.text, systemImage: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(MT.Font.label)
                        .foregroundStyle(message.isError ? MT.Palette.danger : MT.Palette.pearl)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(MT.Space.m)
                        .background(MT.Palette.raised, in: RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous).strokeBorder(MT.Palette.lineStrong, lineWidth: 1))
                        .padding(MT.Space.m)
                        .accessibilityIdentifier("toolMessage")
                }
            }
            .task(id: message?.id) {
                guard let shown = message else { return }
                UIAccessibility.post(notification: .announcement, argument: shown.text)
                try? await Task.sleep(nanoseconds: shown.isError ? 8_000_000_000 : 4_000_000_000)
                if !Task.isCancelled { message = nil }
            }
    }
}

extension View {
    func toolMessage(_ message: Binding<ToolMessage?>) -> some View {
        modifier(ToolMessageOverlay(message: message))
    }
}

/// Full-screen playback of a finished file.
struct ToolPlayer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let player { VideoPlayer(player: player).ignoresSafeArea() }
            MTIconButton(symbol: "xmark", label: "Close player") { dismiss() }
                .padding(MT.Space.m)
        }
        .onAppear {
            let new = AVPlayer(url: url)
            player = new
            new.play()
        }
        .onDisappear { player?.pause() }
    }
}
