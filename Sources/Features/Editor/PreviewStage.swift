import SwiftUI
import UIKit

/// The preview: the player at the canvas ratio on ink, the selection frame with move / pinch / rotate, and the
/// editor's status messages. Tap an item on the canvas to select it; tap anywhere else to play or pause.
struct PreviewStage: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var playback: PlaybackController

    @State private var baseTransform: Transform2D?
    @State private var drag: CGSize = .zero
    @State private var magnification: CGFloat = 1
    @State private var rotation: Angle = .zero
    @State private var dragging = false
    @State private var pinching = false
    @State private var rotating = false

    var body: some View {
        GeometryReader { geo in
            let rect = CanvasGeometry.fit(aspect: model.project.canvas.aspect.ratio, in: geo.size)
            let box = selectionBox(canvas: rect.size)
            ZStack(alignment: .topLeading) {
                MT.Palette.ink
                PlayerSurface(player: playback.player)
                    .frame(width: rect.width, height: rect.height)
                    .background(Color.black)
                    .allowsHitTesting(false)
                    .offset(x: rect.minX, y: rect.minY)
                    .accessibilityHidden(true)
                if let box {
                    SelectionFrame(size: box.size)
                        .rotationEffect(.degrees(box.rotation))
                        .position(x: rect.minX + box.center.x, y: rect.minY + box.center.y)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { location in
                        handleTap(location, rect: rect)
                    }
                    .gesture(dragGesture(rect: rect), including: box != nil ? .all : GestureMask.none)
                    .simultaneousGesture(pinchGesture(), including: box != nil ? .all : GestureMask.none)
                    .simultaneousGesture(rotateGesture(), including: box != nil ? .all : GestureMask.none)
                    .accessibilityElement()
                    .accessibilityLabel(Text("Video preview"))
                    .accessibilityValue(Text(previewValue))
                    .accessibilityHint(Text("Double-tap to play or pause."))
                    .accessibilityAddTraits(.allowsDirectInteraction)
                    .accessibilityAction { playback.toggle() }
                statusLayer(rect: rect, stage: geo.size)
            }
            .clipped()
        }
        .onChangeCompat(of: playback.duration) { _, duration in
            guard !model.didInitialSeek, duration > 0 else { return }
            model.didInitialSeek = true
            if model.initialTime > 0 { playback.seek(to: min(model.initialTime, duration), precise: true) }
        }
    }

    private var previewValue: String {
        if model.project.mainTrack.isEmpty && model.project.overlays.isEmpty { return "Empty" }
        return playback.isPlaying ? "Playing" : "Paused at \(TimeMath.spoken(playback.currentTime))"
    }

    private func selectionBox(canvas: CGSize) -> CanvasGeometry.Box? {
        guard let sel = model.selection else { return nil }
        return CanvasGeometry.box(for: sel, project: model.project, time: playback.currentTime, canvas: canvas)
    }

    private func handleTap(_ location: CGPoint, rect: CGRect) {
        let point = CGPoint(x: location.x - rect.minX, y: location.y - rect.minY)
        if rect.contains(location),
           let id = CanvasGeometry.overlay(at: point, project: model.project, time: playback.currentTime, canvas: rect.size),
           model.selection != .overlay(id) {
            playback.pause()
            model.select(.overlay(id))
            MTHaptics.tap()
            return
        }
        playback.toggle()
    }

    // MARK: Gestures

    private func begin() {
        guard baseTransform == nil else { return }
        playback.pause()
        model.beginGesture()
        baseTransform = model.selectedPlacement?.transform(at: model.localTime ?? 0)
    }

    private func apply(rect: CGRect) {
        guard let base = baseTransform else { return }
        model.liveTransform(base: base,
                            dx: Double(drag.width / max(1, rect.width)),
                            dy: Double(drag.height / max(1, rect.height)),
                            scale: Double(magnification),
                            rotation: rotation.degrees)
    }

    private func finishIfIdle() {
        guard !dragging, !pinching, !rotating else { return }
        baseTransform = nil
        drag = .zero
        magnification = 1
        rotation = .zero
        model.endGesture("Move and resize")
    }

    private func dragGesture(rect: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                dragging = true
                begin()
                drag = v.translation
                apply(rect: rect)
            }
            .onEnded { _ in
                dragging = false
                finishIfIdle()
            }
    }

    private func pinchGesture() -> some Gesture {
        MagnificationGesture()
            .onChanged { v in
                pinching = true
                begin()
                magnification = v
                apply(rect: currentRect)
            }
            .onEnded { _ in
                pinching = false
                finishIfIdle()
            }
    }

    private func rotateGesture() -> some Gesture {
        RotationGesture()
            .onChanged { v in
                rotating = true
                begin()
                rotation = v
                apply(rect: currentRect)
            }
            .onEnded { _ in
                rotating = false
                finishIfIdle()
            }
    }

    /// Pinch and rotate do not need the canvas size (no translation), so any non-zero rect works.
    private var currentRect: CGRect { CGRect(x: 0, y: 0, width: 1, height: 1) }

    // MARK: Status

    @ViewBuilder
    private func statusLayer(rect: CGRect, stage: CGSize) -> some View {
        // A 9:16 canvas above an open drawer is only about 100 pt wide: messages, the recording badge and the empty
        // state get a readable width around it, or their words break apart.
        let width = max(rect.width, min(stage.width, 300))
        return ZStack {
            if model.project.mainTrack.isEmpty && model.project.overlays.isEmpty && model.busy == nil {
                emptyState
            } else if playback.isPreparing {
                ProgressView().tint(MT.Palette.iris)
                    .accessibilityLabel(Text("Preparing the preview"))
            } else if let error = playback.errorMessage {
                messageCard(error)
            }
            if !playback.missingMedia.isEmpty {
                MissingMediaNote(names: playback.missingMedia)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(MT.Space.s)
            }
            if let busy = model.busy {
                BusyCard(busy: busy) { model.cancelWork() }
            }
            if let n = model.countdown {
                Text("\(n)")
                    .font(.system(size: 88, weight: .semibold, design: .rounded))
                    .foregroundStyle(MT.Palette.champagne)
                    .frame(width: 160, height: 160)
                    .mtGlass(radius: 80)
                    .accessibilityLabel(Text("Recording starts in \(n)"))
            }
            RecordingBadge(recorder: model.recorder)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(MT.Space.m)
            if let notice = model.notice {
                Text(notice)
                    .font(MT.Font.callout)
                    .foregroundStyle(MT.Palette.pearl)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, MT.Space.m)
                    .padding(.vertical, 12)
                    .mtGlass(radius: MT.Radius.control)
                    .padding(MT.Space.m)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .onTapGesture { model.notice = nil }
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .frame(width: width, height: rect.height)
        .offset(x: rect.midX - width / 2, y: rect.minY)
    }

    private var emptyState: some View {
        VStack(spacing: MT.Space.m) {
            Text("Add a video or photo to start")
                .font(MT.Font.headline)
                .foregroundStyle(MT.Palette.pearl)
                .multilineTextAlignment(.center)
            Button {
                model.select(nil, panel: .addMedia)
            } label: {
                Label("Add media", systemImage: "plus")
            }
            .buttonStyle(.mtPrimary)
        }
        .padding(MT.Space.l)
    }

    private func messageCard(_ text: String) -> some View {
        Text(text)
            .font(MT.Font.callout)
            .foregroundStyle(MT.Palette.pearl)
            .multilineTextAlignment(.center)
            .padding(MT.Space.m)
            .mtGlass(radius: MT.Radius.tile)
            .padding(MT.Space.m)
    }
}

/// Calm note when some of the project's files are gone (those clips show black and play no sound).
struct MissingMediaNote: View {
    let names: [String]

    var body: some View {
        HStack(alignment: .top, spacing: MT.Space.s) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(MT.Palette.warning)
                .accessibilityHidden(true)
            Text(MissingMediaNote.message(names))
                .font(MT.Font.caption)
                .foregroundStyle(MT.Palette.pearl)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .mtGlass(radius: MT.Radius.control)
        .accessibilityElement(children: .combine)
    }

    static func message(_ names: [String]) -> String {
        let shown = names.prefix(3).map { "“\($0)”" }.joined(separator: ", ")
        let more = names.count > 3 ? " and \(names.count - 3) more" : ""
        return "Missing from this project: \(shown)\(more). Those parts show black and play no sound. Delete the clips and add the files again."
    }
}

/// Iris outline with corner grips around the selected item on the canvas.
private struct SelectionFrame: View {
    let size: CGSize

    var body: some View {
        let w = max(24, size.width), h = max(24, size.height)
        ZStack {
            Rectangle()
                .strokeBorder(MT.Palette.iris, lineWidth: 1.5)
            ForEach(0..<4, id: \.self) { i in
                Circle()
                    .fill(MT.Palette.pearl)
                    .overlay(Circle().strokeBorder(MT.Palette.iris, lineWidth: 2))
                    .frame(width: 11, height: 11)
                    .position(x: i % 2 == 0 ? 0 : w, y: i < 2 ? 0 : h)
            }
        }
        .frame(width: w, height: h)
    }
}

/// Red dot, time and live level while a voiceover records.
private struct RecordingBadge: View {
    @ObservedObject var recorder: VoiceoverRecorder

    var body: some View {
        if recorder.isRecording { badge }
    }

    private var badge: some View {
        HStack(spacing: 8) {
            Circle().fill(MT.Palette.record).frame(width: 10, height: 10)
            Text(TimeMath.format(recorder.elapsed)).font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
            LevelMeter(level: Double(recorder.level)).frame(width: 60, height: 6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .mtGlass(radius: 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Recording, \(TimeMath.spoken(recorder.elapsed))"))
    }
}

struct LevelMeter: View {
    let level: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(MT.Palette.raised)
                Capsule().fill(level > 0.9 ? MT.Palette.danger : MT.Palette.success)
                    .frame(width: geo.size.width * CGFloat(level.clamped(0, 1)))
            }
        }
        .accessibilityHidden(true)
    }
}
