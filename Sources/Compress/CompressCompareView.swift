import SwiftUI
import UIKit

/// Before and after on the same frame: drag the divider, move through the video.
struct CompressCompareView: View {
    let job: CompressQueueItem
    @Environment(\.dismiss) private var dismiss
    @State private var original: UIImage?
    @State private var compressed: UIImage?
    @State private var time: Double = 0
    @State private var split: CGFloat = 0.5
    @State private var loading = false
    @State private var playing = false

    private var result: CompressionResult? {
        if case .done(let r) = job.state { return r }
        return nil
    }
    private var duration: Double { job.item.info.duration }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MT.Space.l) {
                    comparison
                    PanelNote(text: "Drag the line to compare the original (left) with the compressed video (right).")
                    if duration > 1 {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Frame at \(ToolFormat.duration(time))").font(MT.Font.label).foregroundStyle(MT.Palette.mist)
                            Slider(value: $time, in: 0...max(0.5, duration - 0.2)) { editing in
                                if !editing { Task { await loadFrames() } }
                            }
                            .tint(MT.Palette.champagne)
                            .frame(minHeight: 44)
                            .accessibilityLabel(Text("Frame time"))
                            .accessibilityValue(Text(ToolFormat.duration(time)))
                            .accessibilityIdentifier("compareTime")
                        }
                    }
                    if let r = result {
                        VStack(alignment: .leading, spacing: MT.Space.m) {
                            CompressSizeBars(before: r.originalBytes, after: r.outputBytes)
                            Text("\(String(r.width)) × \(String(r.height)), \(r.codec.title), \(r.savedPercent)\u{00A0}% smaller")
                                .font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
                        }
                        .toolCard()
                        Button { playing = true } label: {
                            Label("Play compressed video", systemImage: "play.fill")
                        }
                        .buttonStyle(.mtSecondaryWide)
                        .accessibilityIdentifier("playCompressed")
                    }
                }
                .padding(MT.Space.m)
                .readableWidth()
            }
            .toolScreen()
            .navigationTitle(job.item.info.displayName)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.foregroundStyle(MT.Palette.iris)
                }
            }
            .task {
                time = min(1, max(0, duration / 3))
                await loadFrames()
            }
            .fullScreenCover(isPresented: $playing) {
                if let url = result?.outputURL { ToolPlayer(url: url) }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var comparison: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            ZStack(alignment: .leading) {
                frame(original).frame(width: w, height: proxy.size.height).clipped()
                frame(compressed)
                    .frame(width: w, height: proxy.size.height)
                    .clipped()
                    .mask(alignment: .trailing) {
                        Rectangle().frame(width: max(0, w * (1 - split)))
                    }
                Rectangle().fill(MT.Palette.champagne).frame(width: 2)
                    .offset(x: w * split - 1)
                Circle().fill(MT.Palette.champagne).frame(width: 34, height: 34)
                    .overlay(Image(systemName: "arrow.left.and.right").font(.caption.weight(.bold)).foregroundStyle(MT.Palette.ink))
                    .position(x: w * split, y: proxy.size.height / 2)
                VStack {
                    HStack {
                        label("Original")
                        Spacer()
                        label("Compressed")
                    }
                    Spacer()
                }
                .padding(10)
                if loading { ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .clipShape(RoundedRectangle(cornerRadius: MT.Radius.tile, style: .continuous))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                split = min(0.98, max(0.02, value.location.x / max(1, w)))
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Before and after comparison"))
            .accessibilityValue(Text("Divider at \(Int(split * 100)) percent"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: split = min(0.98, split + 0.1)
                case .decrement: split = max(0.02, split - 0.1)
                @unknown default: break
                }
            }
        }
        .aspectRatio(CGFloat(max(1, job.item.info.width)) / CGFloat(max(1, job.item.info.height)), contentMode: .fit)
        .frame(maxHeight: 420)
        .frame(maxWidth: .infinity)
    }

    private func frame(_ image: UIImage?) -> some View {
        ZStack {
            MT.Palette.deep
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(MT.Font.label)
            .foregroundStyle(MT.Palette.pearl)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(MT.Palette.ink.opacity(0.72), in: Capsule())
    }

    private func loadFrames() async {
        loading = true
        async let a = CompressThumbnailer.image(for: job.item.info, at: time, maxDimension: 1100)
        async let b: UIImage? = {
            guard let url = result?.outputURL else { return nil }
            return await CompressThumbnailer.image(url: url, at: time, maxDimension: 1100)
        }()
        original = await a
        compressed = await b
        loading = false
    }
}
