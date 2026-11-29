import SwiftUI

/// Crop on the clip's own frame (before rotation), quarter turns and flips.
struct CropPanel: View {
    @ObservedObject var model: EditorModel
    @State private var frame: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            if let clip = model.selectedClip {
                CropEditor(image: frame, aspect: aspect(clip), crop: clip.visual.crop,
                           onBegin: { model.beginGesture() },
                           onChange: { model.liveCrop($0) },
                           onEnd: { model.endGesture("Crop") })
                    .frame(height: 210)
                HStack(spacing: MT.Space.s) {
                    MTIconButton(symbol: "rotate.left", label: "Rotate left") {
                        model.editClip("Rotate") { $0.visual.quarterTurns = ($0.visual.quarterTurns + 3) % 4 }
                    }
                    MTIconButton(symbol: "rotate.right", label: "Rotate right") {
                        model.editClip("Rotate") { $0.visual.quarterTurns = ($0.visual.quarterTurns + 1) % 4 }
                    }
                    MTIconButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", label: "Flip horizontally",
                                 tint: clip.visual.flipHorizontal ? MT.Palette.iris : MT.Palette.pearl) {
                        model.editClip("Flip") { $0.visual.flipHorizontal.toggle() }
                    }
                    MTIconButton(symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down", label: "Flip vertically",
                                 tint: clip.visual.flipVertical ? MT.Palette.iris : MT.Palette.pearl) {
                        model.editClip("Flip") { $0.visual.flipVertical.toggle() }
                    }
                    Spacer()
                    Button("Reset") {
                        model.editClip("Reset crop") { c in
                            c.visual.crop = .full
                            c.visual.quarterTurns = 0
                            c.visual.flipHorizontal = false
                            c.visual.flipVertical = false
                        }
                    }
                    .buttonStyle(.mtQuiet)
                    .disabled(clip.visual.crop.isFull && clip.visual.quarterTurns == 0 && !clip.visual.flipHorizontal && !clip.visual.flipVertical)
                }
                PanelNote(text: "Drag the corners to crop, or drag inside to move the crop.")
            }
        }
        .task(id: model.selectedClip?.mediaID) { await loadFrame() }
    }

    private func aspect(_ clip: Clip) -> CGFloat {
        guard let a = model.project.asset(clip.mediaID), a.pixelHeight > 0 else { return 16.0 / 9.0 }
        return CGFloat(a.pixelWidth / a.pixelHeight)
    }

    private func loadFrame() async {
        guard let clip = model.selectedClip, let asset = model.project.asset(clip.mediaID) else { return }
        let url = model.store.mediaURL(for: asset, in: model.project.id)
        frame = await ThumbnailCache.shared.thumbnail(for: url, isPhoto: clip.isPhoto, time: clip.sourceStart + min(0.3, clip.sourceDuration / 2), height: 480)
    }
}

private struct CropEditor: View {
    let image: CGImage?
    let aspect: CGFloat
    let crop: CropRect
    let onBegin: () -> Void
    let onChange: (CropRect) -> Void
    let onEnd: () -> Void

    @State private var start: CropRect?

    var body: some View {
        GeometryReader { geo in
            let fit = CanvasGeometry.fit(aspect: Double(aspect), in: geo.size, inset: 14)
            let r = CGRect(x: fit.minX + fit.width * crop.x, y: fit.minY + fit.height * crop.y,
                           width: fit.width * crop.width, height: fit.height * crop.height)
            ZStack(alignment: .topLeading) {
                Group {
                    if let image {
                        Image(decorative: image, scale: 1).resizable()
                    } else {
                        MT.Palette.raised
                    }
                }
                .frame(width: fit.width, height: fit.height)
                .offset(x: fit.minX, y: fit.minY)
                Path { p in
                    p.addRect(fit)
                    p.addRect(r)
                }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                Rectangle()
                    .strokeBorder(MT.Palette.iris, lineWidth: 2)
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                    .contentShape(Rectangle())
                    .gesture(moveGesture(fit))
                ForEach(0..<4, id: \.self) { corner in
                    Circle()
                        .fill(MT.Palette.pearl)
                        .overlay(Circle().strokeBorder(MT.Palette.iris, lineWidth: 2))
                        .frame(width: 18, height: 18)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .position(x: corner % 2 == 0 ? r.minX : r.maxX, y: corner < 2 ? r.minY : r.maxY)
                        .gesture(cornerGesture(corner, fit))
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Crop"))
        .accessibilityValue(Text("\(Int((crop.width * 100).rounded())) % wide, \(Int((crop.height * 100).rounded())) % tall"))
        .accessibilityAdjustableAction { direction in
            onBegin()
            let step = direction == .increment ? -0.05 : 0.05
            var c = crop
            c.x -= step / 2; c.y -= step / 2; c.width += step; c.height += step
            onChange(c.normalized())
            onEnd()
        }
    }

    private func moveGesture(_ fit: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                if start == nil { start = crop; onBegin() }
                guard let s = start else { return }
                var c = s
                c.x = (s.x + Double(v.translation.width / fit.width)).clamped(0, 1 - s.width)
                c.y = (s.y + Double(v.translation.height / fit.height)).clamped(0, 1 - s.height)
                onChange(c)
            }
            .onEnded { _ in start = nil; onEnd() }
    }

    private func cornerGesture(_ corner: Int, _ fit: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                if start == nil { start = crop; onBegin() }
                guard let s = start else { return }
                let dx = Double(v.translation.width / fit.width), dy = Double(v.translation.height / fit.height)
                var left = s.x, top = s.y, right = s.x + s.width, bottom = s.y + s.height
                if corner % 2 == 0 { left = (left + dx).clamped(0, right - 0.05) } else { right = (right + dx).clamped(left + 0.05, 1) }
                if corner < 2 { top = (top + dy).clamped(0, bottom - 0.05) } else { bottom = (bottom + dy).clamped(top + 0.05, 1) }
                onChange(CropRect(x: left, y: top, width: right - left, height: bottom - top))
            }
            .onEnded { _ in start = nil; onEnd() }
    }
}
