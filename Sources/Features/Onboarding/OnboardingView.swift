import SwiftUI

/// One calm welcome screen: what Montara does, that files stay on the device, and that exports carry no watermark. Then Home.
struct OnboardingView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct Point: Identifiable {
        let id: Int
        let symbol: String
        let title: String
        let text: String
    }

    static let points: [Point] = [
        Point(id: 0, symbol: "square.stack.3d.up", title: "A real timeline",
              text: "Cut, layer and grade on multiple tracks: text, stickers, picture in picture, music, voiceover, captions and color looks."),
        Point(id: 1, symbol: "arrow.down.right.and.arrow.up.left", title: "Compress and convert",
              text: "Make videos small enough to send, or change the format of video, audio and GIF files."),
        Point(id: 2, symbol: "lock.shield", title: "Your files stay on your device",
              text: "Everything is processed on this iPhone or iPad. Montara never uploads your videos."),
        Point(id: 3, symbol: "checkmark.seal", title: "No watermark",
              text: "There is one banner ad on the Home screen. Exporting, compressing and converting never show an ad."),
    ]

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 700 && geo.size.width > geo.size.height
            ScrollView {
                Group {
                    if wide {
                        HStack(alignment: .center, spacing: MT.Space.xxl) {
                            hero.frame(maxWidth: .infinity).frame(height: min(max(geo.size.height - 120, 220), 480))
                            VStack(spacing: 0) {
                                copy
                                startButton
                            }
                            .frame(maxWidth: 460)
                        }
                        .padding(.horizontal, MT.Space.xl)
                        .frame(minHeight: geo.size.height)
                    } else {
                        VStack(alignment: .leading, spacing: MT.Space.l) {
                            hero.frame(height: min(geo.size.height * 0.2, 240)).padding(.top, MT.Space.s)
                            copy
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, MT.Space.m)
                        .frame(minHeight: max(geo.size.height - 92, 0))
                        .readableWidth(MT.Layout.narrow)
                    }
                }
            }
            .scrollBounceBasedOnSizeCompat()
            // Pinned below the scrolling copy, so it is on screen on small phones without scrolling.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !wide {
                    startButton
                        .padding(.horizontal, 20)
                        .readableWidth(MT.Layout.narrow)
                        .background(MT.Palette.ink)
                }
            }
        }
        .mtScreen()
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    private var hero: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x1D1F36), MT.Palette.deep], startPoint: .top, endPoint: .bottom)
            EmptyTimelineArt()
                .padding(.horizontal, MT.Space.l)
                .padding(.vertical, MT.Space.xl)
        }
        .clipShape(RoundedRectangle(cornerRadius: MT.Radius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MT.Radius.panel, style: .continuous).strokeBorder(MT.Palette.line, lineWidth: 1))
        .accessibilityHidden(true)
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MT.Space.s) {
                MontaraMark().frame(width: 28, height: 28)
                Text("Montara").mtTitle(19)
            }
            Text("Welcome to Montara.")
                .mtDisplay(36)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, MT.Space.m)
                .accessibilityAddTraits(.isHeader)
            Text("A video editor with tools to compress and convert.")
                .font(MT.Font.callout)
                .foregroundStyle(MT.Palette.mist)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, MT.Space.s)
            VStack(alignment: .leading, spacing: 0) {
                MTHairline()
                ForEach(Self.points) { point in
                    line(point)
                    MTHairline()
                }
            }
            .padding(.top, MT.Space.l)
        }
    }

    private var startButton: some View {
        Button {
            let change = { appState.hasOnboarded = true }
            if reduceMotion { change() } else { withAnimation(.easeInOut(duration: 0.25), change) }
        } label: {
            Text("Get started")
        }
        .buttonStyle(.mtPrimaryWide)
        .padding(.vertical, MT.Space.m)
    }

    private func line(_ point: Point) -> some View {
        HStack(alignment: .top, spacing: MT.Space.m) {
            Image(systemName: point.symbol)
                .font(.system(size: 19))
                .foregroundStyle(MT.Palette.iris)
                .frame(width: 32)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(point.title).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                Text(point.text).font(MT.Font.callout).foregroundStyle(MT.Palette.mist)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
