import SwiftUI
import UIKit

/// Row sizes of the timeline.
struct TimelineMetrics: Equatable {
    var mainHeight: CGFloat
    var laneHeight: CGFloat
    var gap: CGFloat = 6
    var overlayLanes: Int
    var audioLanes: Int

    var laneStep: CGFloat { laneHeight + gap }
    var overlayTop: CGFloat { mainHeight + gap * 2 }
    func overlayY(_ lane: Int) -> CGFloat { overlayTop + CGFloat(lane) * laneStep }
    var audioTop: CGFloat { overlayTop + CGFloat(overlayLanes) * laneStep + (overlayLanes > 0 ? gap : 0) }
    func audioY(_ lane: Int) -> CGFloat { audioTop + CGFloat(lane) * laneStep }
    var contentHeight: CGFloat { audioTop + CGFloat(audioLanes) * laneStep }

    static func make(_ project: Project, wide: Bool, large: Bool = false) -> TimelineMetrics {
        TimelineMetrics(mainHeight: large ? 72 : (wide ? 64 : 56), laneHeight: large ? 48 : (wide ? 40 : 34),
                        overlayLanes: (project.overlays.map(\.lane).max() ?? -1) + 1,
                        audioLanes: (project.audio.map(\.lane).max() ?? -1) + 1)
    }
}

/// The timeline: a fixed champagne playhead in the centre with the edit scrolling under it.
/// Drag sideways to scrub, up and down to see more lanes, pinch to zoom.
struct EditorTimeline: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var playback: PlaybackController
    let wide: Bool
    /// iPad-size timeline: taller lanes.
    var large: Bool = false

    @State private var scrubStart: Double?
    @State private var zoomStart: CGFloat?
    @State private var verticalOffset: CGFloat = 0
    @State private var verticalStart: CGFloat = 0
    @State private var horizontal: Bool?

    static let rulerHeight: CGFloat = 24

    var body: some View {
        GeometryReader { geo in
            let metrics = TimelineMetrics.make(model.project, wide: wide, large: large)
            let center = geo.size.width / 2
            let pps = model.pointsPerSecond
            let available = max(0, geo.size.height - Self.rulerHeight - 8)
            let minOffset = min(0, available - metrics.contentHeight - 8)
            ZStack(alignment: .topLeading) {
                MT.Palette.deep
                    .contentShape(Rectangle())
                    .onTapGesture { model.selection = nil }
                    .accessibilityHidden(true)
                TimelineContent(project: model.project, selection: model.selection, pps: pps, metrics: metrics,
                                projectID: model.project.id, model: model)
                    .equatable()
                    .offset(x: center - CGFloat(playback.currentTime) * pps,
                            y: Self.rulerHeight + 8 + verticalOffset.clamped(minOffset, 0))
                if let guide = model.snapGuide {
                    Rectangle()
                        .fill(MT.Palette.champagne.opacity(0.7))
                        .frame(width: 1, height: geo.size.height)
                        .offset(x: center + CGFloat(guide - playback.currentTime) * pps)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TimelineRuler(time: playback.currentTime, pps: pps, duration: playback.duration)
                    .frame(width: geo.size.width, height: Self.rulerHeight)
                    .background(MT.Palette.deep)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                PlayheadMarker(height: geo.size.height)
                    .offset(x: center - 7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                playheadAccessibility
                    .frame(width: 44, height: geo.size.height)
                    .offset(x: center - 22)
            }
            .clipped()
            .contentShape(Rectangle())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("timeline")
            .modifier(ProbeScrub(selected: model.selection != nil, scrub: scrubGesture(minOffset: minOffset)))
            .simultaneousGesture(zoomGesture)
            .onAppear {
                model.fitZoom(width: geo.size.width)
                reveal(model.selection, metrics: metrics, available: available, minOffset: minOffset)
            }
            .onChangeCompat(of: playback.duration) { _, _ in model.fitZoom(width: geo.size.width) }
            .onChangeCompat(of: model.selection) { _, sel in
                reveal(sel, metrics: metrics, available: available, minOffset: minOffset)
            }
            .onChangeCompat(of: geo.size.height) { _, _ in
                reveal(model.selection, metrics: metrics, available: available, minOffset: minOffset)
            }
        }
        .background(MT.Palette.deep)
    }

    /// Scrolls the lanes so the selected item's row is in view (the drawer makes the timeline shorter).
    private func reveal(_ sel: Selection?, metrics: TimelineMetrics, available: CGFloat, minOffset: CGFloat) {
        guard let sel else { return }
        var top: CGFloat = 0
        var height = metrics.mainHeight
        switch sel {
        case .main:
            top = 0
        case .overlay(let id):
            guard let i = model.project.overlayIndex(of: id) else { return }
            top = metrics.overlayY(model.project.overlays[i].lane)
            height = metrics.laneHeight
        case .audio(let id):
            guard let i = model.project.audioIndex(of: id) else { return }
            top = metrics.audioY(model.project.audio[i].lane)
            height = metrics.laneHeight
        }
        var target = verticalOffset.clamped(minOffset, 0)
        if top + target < 0 { target = -top }
        if top + height + target > available { target = available - top - height }
        verticalOffset = target.clamped(minOffset, 0)
    }

    private var playheadAccessibility: some View {
        Color.clear
            .contentShape(Rectangle())
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(Text("Playhead"))
            .accessibilityValue(Text("\(TimeMath.spoken(playback.currentTime)) of \(TimeMath.spoken(playback.duration))"))
            .accessibilityHint(Text("Swipe up or down to move by one second."))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: playback.seek(to: playback.currentTime + 1)
                case .decrement: playback.seek(to: playback.currentTime - 1)
                @unknown default: break
                }
            }
    }

    private func scrubGesture(minOffset: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                if ProbeTap.variant == 5 {
                    if model.probeBusy { return }
                    model.probeScrubbed = true
                }
                if horizontal == nil {
                    horizontal = abs(v.translation.width) >= abs(v.translation.height)
                    scrubStart = playback.currentTime
                    verticalStart = verticalOffset.clamped(minOffset, 0)
                    if horizontal == true { playback.pause() }
                }
                if horizontal == true, let start = scrubStart {
                    let t = start - Double(v.translation.width / model.pointsPerSecond)
                    playback.seek(to: min(t, lastFrameTime), precise: false)
                } else {
                    verticalOffset = (verticalStart + v.translation.height).clamped(minOffset, 0)
                }
            }
            .onEnded { v in
                DispatchQueue.main.async { model.probeScrubbed = false }
                if horizontal == true, let start = scrubStart {
                    // A short flick carries on a little, like a scroll view.
                    let extra = (v.predictedEndTranslation.width - v.translation.width) * 0.35
                    let t = start - Double((v.translation.width + extra) / model.pointsPerSecond)
                    playback.seek(to: min(t, lastFrameTime), precise: true)
                }
                horizontal = nil
                scrubStart = nil
            }
    }

    /// Scrubbing stops on the last frame, not after it (which shows black).
    private var lastFrameTime: Double { max(0, playback.duration - 1.0 / 30.0) }

    private var zoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { v in
                if zoomStart == nil { zoomStart = model.pointsPerSecond }
                model.setZoom((zoomStart ?? 60) * v)
            }
            .onEnded { _ in zoomStart = nil }
    }
}

/// Time labels and ticks for the visible range (drawn in place, never as one huge image).
private struct TimelineRuler: View {
    let time: Double
    let pps: CGFloat
    let duration: Double

    var body: some View {
        Canvas { ctx, size in
            let center = size.width / 2
            let candidates: [Double] = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600]
            let major = candidates.first { CGFloat($0) * pps >= 72 } ?? 600
            let minor = major / (major >= 10 ? 5 : (major >= 1 ? 4 : 5))
            let startT = time - Double(center / pps)
            let endT = time + Double(center / pps)
            var t = (max(0, startT) / minor).rounded(.down) * minor
            while t <= min(endT, max(duration, 0) + major) {
                let x = center + CGFloat(t - time) * pps
                let isMajor = abs((t / major).rounded() * major - t) < 0.001
                let h: CGFloat = isMajor ? 8 : 4
                ctx.fill(Path(CGRect(x: x - 0.5, y: size.height - h, width: 1, height: h)),
                         with: .color(isMajor ? MT.Palette.mist : MT.Palette.faint))
                if isMajor {
                    let label = TimeMath.format(t, tenths: major < 1)
                    ctx.draw(Text(label).font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundColor(MT.Palette.mist),
                             at: CGPoint(x: x + 3, y: 2), anchor: .topLeading)
                }
                t += minor
            }
        }
    }
}

/// The champagne playhead with its diamond cap.
private struct PlayheadMarker: View {
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle()
                .fill(MT.Palette.champagne)
                .frame(width: 2, height: height)
                .shadow(color: .black.opacity(0.5), radius: 2)
            Rectangle()
                .fill(MT.Palette.champagne)
                .frame(width: 10, height: 10)
                .rotationEffect(.degrees(45))
                .offset(y: EditorTimeline.rulerHeight - 9)
        }
        .frame(width: 14, height: height, alignment: .top)
    }
}

/// Everything that scrolls. Equatable on its values, so scrubbing (which only moves it) never rebuilds the lanes.
struct TimelineContent: View, Equatable {
    let project: Project
    let selection: Selection?
    let pps: CGFloat
    let metrics: TimelineMetrics
    let projectID: UUID
    let model: EditorModel

    static func == (a: TimelineContent, b: TimelineContent) -> Bool {
        a.pps == b.pps && a.selection == b.selection && a.metrics == b.metrics && a.project == b.project
    }

    var body: some View {
        let slots = Timeline.mainLayout(project.mainTrack)
        let mainEnd = slots.last?.end ?? 0
        ZStack(alignment: .topLeading) {
            if slots.isEmpty {
                emptyMain
            }
            ForEach(slots, id: \.clipID) { slot in
                mainRibbon(slot, slots: slots)
            }
            ForEach(slots.filter { $0.index > 0 }, id: \.clipID) { slot in
                transitionButton(slot, slots: slots)
            }
            if !slots.isEmpty {
                addButton.offset(x: CGFloat(mainEnd) * pps + 10, y: 0)
            }
            ForEach(project.overlays) { item in
                OverlayRibbon(item: item, project: project, projectID: projectID, selected: selection == .overlay(item.id),
                              pps: pps, height: metrics.laneHeight, laneStep: metrics.laneStep, model: model)
                    .frame(width: max(8, CGFloat(item.duration) * pps), height: metrics.laneHeight)
                    .offset(x: CGFloat(item.start) * pps, y: metrics.overlayY(item.lane))
            }
            ForEach(project.audio) { clip in
                AudioRibbon(clip: clip, project: project, projectID: projectID, selected: selection == .audio(clip.id),
                            pps: pps, height: metrics.laneHeight, laneStep: metrics.laneStep, model: model)
                    .frame(width: max(8, CGFloat(clip.duration) * pps), height: metrics.laneHeight)
                    .offset(x: CGFloat(clip.start) * pps, y: metrics.audioY(clip.lane))
            }
        }
        .frame(width: CGFloat(max(project.duration, 1)) * pps + 120, height: metrics.contentHeight, alignment: .topLeading)
    }

    private func visibleRange(_ slot: MainSlot, slots: [MainSlot]) -> (x: CGFloat, width: CGFloat) {
        let nextOverlap = slot.index + 1 < slots.count ? slots[slot.index + 1].overlapIn : 0
        let start = slot.start + slot.overlapIn / 2
        let end = slot.end - nextOverlap / 2
        return (CGFloat(start) * pps + 1, max(6, CGFloat(end - start) * pps - 2))
    }

    @ViewBuilder
    private func mainRibbon(_ slot: MainSlot, slots: [MainSlot]) -> some View {
        let clip = project.mainTrack[slot.index]
        let range = visibleRange(slot, slots: slots)
        MainRibbon(clip: clip, index: slot.index, duration: slot.duration, leadIn: slot.overlapIn / 2,
                   asset: project.asset(clip.playbackMediaID), projectID: projectID,
                   selected: selection == .main(clip.id), pps: pps, height: metrics.mainHeight, model: model)
            .frame(width: range.width, height: metrics.mainHeight)
            .offset(x: range.x, y: 0)
    }

    private func transitionButton(_ slot: MainSlot, slots: [MainSlot]) -> some View {
        let clip = project.mainTrack[slot.index]
        let x = CGFloat(slot.start + slot.overlapIn / 2) * pps
        let hit = TransitionMarkMetrics.hitWidth(before: visibleRange(slots[slot.index - 1], slots: slots).width,
                                                 after: visibleRange(slot, slots: slots).width)
        let has = clip.transitionIn != nil
        let label = has ? "Transition before clip \(slot.index + 1): \(clip.transitionIn?.kind.title ?? "")" : "Add a transition before clip \(slot.index + 1)"
        return Button {
            model.select(.main(clip.id), panel: .transition)
        } label: {
            Image(systemName: has ? (clip.transitionIn?.kind.symbol ?? "plus") : "plus")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(has ? MT.Palette.onIris : MT.Palette.pearl)
                .frame(width: 22, height: 22)
                .background(has ? MT.Palette.champagne : MT.Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(MT.Palette.ink, lineWidth: 1.5))
                .frame(width: hit, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .offset(x: x - hit / 2, y: (metrics.mainHeight - 44) / 2)
    }

    private var addButton: some View {
        Button {
            model.select(nil, panel: .addMedia)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(MT.Palette.onIris)
                .frame(width: 44, height: metrics.mainHeight)
                .background(MT.Palette.iris, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Add media at the playhead"))
    }

    private var emptyMain: some View {
        Button {
            model.select(nil, panel: .addMedia)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                Text("Add a video or photo")
            }
            .font(MT.Font.callout.weight(.semibold))
            .foregroundStyle(MT.Palette.pearl)
            .frame(width: 220, height: metrics.mainHeight)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(MT.Palette.lineStrong, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Ribbons

/// Selection outline, trim handles, tap to select, drag to move (overlays and audio), VoiceOver actions.
private struct RibbonChrome: ViewModifier {
    let selection: Selection
    let selected: Bool
    let movable: Bool
    let pps: CGFloat
    let laneStep: CGFloat
    let label: String
    let model: EditorModel

    /// The ribbon's frame in global coordinates, to tell where a drag started on it.
    @State private var globalFrame: CGRect = .zero
    /// What the current drag does, decided once from where it started.
    @State private var dragZone: TrimHandleMetrics.Zone?

    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? MT.Palette.iris : Color.white.opacity(0.12), lineWidth: selected ? 2 : 1)
            }
            .overlay {
                if selected {
                    GeometryReader { g in
                        let w = TrimHandleMetrics.trimHandleWidth(ribbonWidth: g.size.width)
                        ZStack {
                            // Movable items: the handles only draw; one drag on the ribbon decides from where it
                            // started whether it trims or moves (see editGesture). Main clips keep their own handles.
                            TrimHandle(edge: .start, selection: selection, pps: pps, model: model, width: w, interactive: !movable)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            TrimHandle(edge: .end, selection: selection, pps: pps, model: model, width: w, interactive: !movable)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
            }
            .background {
                GeometryReader { g in
                    Color.clear
                        .onAppear { globalFrame = g.frame(in: .global) }
                        .onChangeCompat(of: g.frame(in: .global)) { _, f in globalFrame = f }
                }
            }
            // A selected movable item also takes touches 8 pt past its ends, where its handles reach.
            .contentShape(Rectangle().inset(by: selected && movable ? -8 : 0))
            .onTapGesture { if ProbeTap.variant == 5 && model.probeScrubbed { return }; model.toggleSelect(selection) }
            .gesture(editGesture, including: selected && movable ? .all : .subviews)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
            .accessibilityHint(Text(selected ? "Double-tap to deselect." : "Double-tap to select."))
            .accessibilityAction { model.toggleSelect(selection) }
            .accessibilityAction(named: Text("Trim start later")) { model.nudgeTrim(selection, edge: .start, by: 0.1) }
            .accessibilityAction(named: Text("Trim start earlier")) { model.nudgeTrim(selection, edge: .start, by: -0.1) }
            .accessibilityAction(named: Text("Trim end earlier")) { model.nudgeTrim(selection, edge: .end, by: -0.1) }
            .accessibilityAction(named: Text("Trim end later")) { model.nudgeTrim(selection, edge: .end, by: 0.1) }
            .modifier(MoveActions(selection: selection, enabled: movable, model: model))
    }

    /// Trim from either end, move from the middle. The zone is fixed when the drag starts (in global coordinates, as
    /// the ribbon itself moves under the finger while it is dragged).
    private var editGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { v in
                let zone = dragZone ?? TrimHandleMetrics.zone(at: v.startLocation.x - globalFrame.minX, ribbonWidth: globalFrame.width)
                dragZone = zone
                model.beginGesture()
                let dx = Double(v.translation.width / pps)
                switch zone {
                case .trimStart: model.liveTrim(selection, edge: .start, delta: dx)
                case .trimEnd: model.liveTrim(selection, edge: .end, delta: dx)
                case .move:
                    let lanes = Int((v.translation.height / laneStep).rounded())
                    model.liveMove(selection, delta: dx, laneDelta: lanes)
                }
            }
            .onEnded { _ in
                let zone = dragZone
                dragZone = nil
                model.endGesture(zone == .move ? "Move" : "Trim")
            }
    }
}

/// VoiceOver alternatives to dragging an overlay or audio clip.
private struct MoveActions: ViewModifier {
    let selection: Selection
    let enabled: Bool
    let model: EditorModel

    private var isAudio: Bool {
        if case .audio = selection { return true }
        return false
    }

    func body(content: Content) -> some View {
        if enabled {
            content
                .accessibilityAction(named: Text("Move to playhead")) { model.moveItem(selection, to: model.playhead) }
                .accessibilityAction(named: Text("Move earlier 0.1 s")) { model.moveItem(selection, by: -0.1) }
                .accessibilityAction(named: Text("Move later 0.1 s")) { model.moveItem(selection, by: 0.1) }
                .accessibilityAction(named: Text(isAudio ? "Move to lane above" : "Bring forward")) {
                    // Overlays: a higher lane draws on top. Audio: lanes are listed top to bottom.
                    model.moveItem(selection, laneDelta: isAudio ? -1 : 1)
                }
                .accessibilityAction(named: Text(isAudio ? "Move to lane below" : "Send backward")) {
                    model.moveItem(selection, laneDelta: isAudio ? 1 : -1)
                }
        } else {
            content
        }
    }
}

/// The touch area of the transition mark between two clips. 44 pt wide next to normal clips; next to a short clip it
/// narrows so the clip keeps a middle to tap (a 1 s clip on a 4.7" iPhone is about 39 pt wide, and two 44 pt marks
/// covered all of it: a tap on the clip opened the transition panel instead of selecting it).
enum TransitionMarkMetrics {
    static func hitWidth(before: CGFloat, after: CGFloat) -> CGFloat {
        max(22, min(44, min(before, after) - 12))
    }
}

enum TrimHandleMetrics {
    enum Zone: Equatable { case trimStart, trimEnd, move }

    /// What a drag that starts `x` points from a selected ribbon's left edge does: the handles' touch areas (the
    /// handle plus 8 pt each side) trim, the rest moves. Short ribbons keep a middle to move by.
    static func zone(at x: CGFloat, ribbonWidth: CGFloat) -> Zone {
        guard ribbonWidth > 0 else { return .move }
        let reach = trimHandleWidth(ribbonWidth: ribbonWidth) + 8
        if x <= reach { return .trimStart }
        if x >= ribbonWidth - reach { return .trimEnd }
        return .move
    }

    /// Width of each trim handle on a selected ribbon (its touch area reaches 8 pt further on every side).
    /// 28 pt normally; on a short ribbon (a 2.5 s title on a 4.7" iPhone is about 56 pt) the handles shrink so the
    /// middle stays free to drag the item. Before, the two 44 pt touch areas covered the whole ribbon and every drag
    /// trimmed it instead of moving it.
    static func trimHandleWidth(ribbonWidth: CGFloat) -> CGFloat {
        max(12, min(28, (ribbonWidth - 24) / 2 - 8))
    }

    /// The part of a ribbon left for moving it, between the two handles' touch areas.
    static func movableWidth(ribbonWidth: CGFloat) -> CGFloat {
        max(0, ribbonWidth - 2 * (trimHandleWidth(ribbonWidth: ribbonWidth) + 8))
    }
}

private struct TrimHandle: View {
    let edge: EditorModel.Edge
    let selection: Selection
    let pps: CGFloat
    let model: EditorModel
    var width: CGFloat = 28
    /// False when the ribbon's own drag handles trimming (overlays and audio): the handle only draws.
    var interactive: Bool = true

    var body: some View {
        HStack(spacing: 0) {
            if edge == .end { Spacer(minLength: 0) }
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(MT.Palette.iris)
                Capsule().fill(MT.Palette.onIris).frame(width: 2, height: 12)
            }
            .frame(width: 12)
            if edge == .start { Spacer(minLength: 0) }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        // 44 pt to touch (Apple's minimum target) on a normal ribbon: the hit area reaches 8 pt past each side.
        .contentShape(Rectangle().inset(by: -8))
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    model.beginGesture()
                    model.liveTrim(selection, edge: edge, delta: Double(v.translation.width / pps))
                }
                .onEnded { _ in model.endGesture("Trim") },
            including: interactive ? .all : .none
        )
        .allowsHitTesting(interactive)
        .accessibilityHidden(true)
    }
}

private struct MainRibbon: View {
    let clip: Clip
    let index: Int
    let duration: Double
    let leadIn: Double
    let asset: MediaAsset?
    let projectID: UUID
    let selected: Bool
    let pps: CGFloat
    let height: CGFloat
    let model: EditorModel

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // The filmstrip is whole thumbnails, wider than the ribbon. As an overlay it cannot size the ribbon: as a
            // ZStack child it made the ribbon wider than its slot, and the slot's frame centred it, so every clip was
            // drawn shifted left over the clip before it (a tap on clip 1's middle selected clip 2).
            MT.Palette.Track.video.opacity(0.45)
                .overlay(alignment: .leading) {
                    if let asset {
                        Filmstrip(url: model.store.mediaURL(for: asset, in: projectID), isPhoto: clip.isPhoto,
                                  times: thumbTimes, thumbWidth: thumbWidth, height: height)
                            .offset(x: -CGFloat(leadIn) * pps)
                    }
                }
            LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
            durationLabel
            badges
            if selected { keyframeMarks }
        }
        .modifier(RibbonChrome(selection: .main(clip.id), selected: selected, movable: false, pps: pps, laneStep: 1,
                               label: "Clip \(index + 1), \(TimeMath.spoken(duration))\(clip.isPhoto ? ", photo" : "")", model: model))
    }

    private var aspect: CGFloat {
        guard let a = asset, a.pixelHeight > 0 else { return 16.0 / 9.0 }
        return CGFloat(a.pixelWidth / a.pixelHeight)
    }

    private var thumbWidth: CGFloat { (height * aspect).clamped(height * 0.56, height * 1.4) }

    private var thumbTimes: [Double] {
        let width = CGFloat(duration) * pps
        let count = min(60, max(1, Int((width / thumbWidth).rounded(.up))))
        let range = clip.playbackSourceRange(mediaDuration: asset?.duration ?? 0)
        return (0..<count).map { i in
            let offset = Double((CGFloat(i) + 0.5) * thumbWidth / pps)
            return range.start + clip.sourceOffset(forTimelineOffset: offset)
        }
    }

    private var hasBadges: Bool {
        !clip.speed.isNormal || clip.reversed || clip.audio.muted || clip.visual.hasColorWork
    }

    /// Length in a small dark pill, bottom left (only when there is room).
    @ViewBuilder private var durationLabel: some View {
        if CGFloat(duration) * pps > 64 {
            Text(TimeMath.format(duration))
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(MT.Palette.pearl)
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(MT.Palette.ink.opacity(0.72), in: Capsule())
                .padding(.leading, selected ? 16 : 5)
                .padding(.bottom, 4)
        }
    }

    /// Speed, reverse, mute and colour marks together in the top right corner.
    @ViewBuilder private var badges: some View {
        if hasBadges && CGFloat(duration) * pps > 40 {
            HStack(spacing: 3) {
                if !clip.speed.isNormal {
                    Text(clip.speed.curve?.title ?? String(format: "%.2g×", clip.speed.rate))
                }
                if clip.reversed { Image(systemName: "backward.fill") }
                if clip.audio.muted { Image(systemName: "speaker.slash.fill") }
                if clip.visual.hasColorWork { Image(systemName: "camera.filters") }
            }
            .font(.system(size: 9, weight: .semibold).monospacedDigit())
            .foregroundStyle(MT.Palette.pearl)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(MT.Palette.ink.opacity(0.72), in: Capsule())
            .padding(.trailing, selected ? 16 : 4)
            .padding(.top, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
    }

    private var keyframeMarks: some View {
        ZStack(alignment: .topLeading) {
            ForEach(clip.placement.keyframes) { k in
                KeyframeDiamond()
                    .offset(x: CGFloat(k.time - leadIn) * pps - 5, y: 3)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct KeyframeDiamond: View {
    var body: some View {
        Rectangle()
            .fill(MT.Palette.champagne)
            .frame(width: 7, height: 7)
            .rotationEffect(.degrees(45))
            .frame(width: 10, height: 10)
            .accessibilityHidden(true)
    }
}

private struct OverlayRibbon: View {
    let item: OverlayItem
    let project: Project
    let projectID: UUID
    let selected: Bool
    let pps: CGFloat
    let height: CGFloat
    let laneStep: CGFloat
    let model: EditorModel

    var body: some View {
        ZStack(alignment: .leading) {
            // Content as an overlay so it never sizes the ribbon (a filmstrip or a sticker label wider than a short
            // item made it wider than its slot, drawn off its time).
            color.opacity(item.clip == nil ? 0.32 : 0.45)
                .overlay(alignment: .leading) { content }
            if selected {
                ZStack(alignment: .topLeading) {
                    ForEach(item.placement.keyframes) { k in
                        KeyframeDiamond().offset(x: CGFloat(k.time) * pps - 5, y: 1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .modifier(RibbonChrome(selection: .overlay(item.id), selected: selected, movable: true, pps: pps, laneStep: laneStep,
                               label: label, model: model))
    }

    private var color: Color {
        if item.isCaption { return MT.Palette.Track.caption }
        switch item.content {
        case .media: return MT.Palette.Track.overlay
        case .text: return MT.Palette.Track.text
        case .sticker: return MT.Palette.Track.sticker
        }
    }

    private var label: String {
        let kind: String
        switch item.content {
        case .media(let c): kind = c.isPhoto ? "Photo overlay" : "Video overlay"
        case .text(let t): kind = (item.isCaption ? "Caption, " : "Text, ") + t.text
        case .sticker(let s): kind = "Sticker, \(s.shape.title)"
        }
        return "\(kind), \(TimeMath.spoken(item.duration)), layer \(item.lane + 1)"
    }

    @ViewBuilder private var content: some View {
        switch item.content {
        case .media(let c):
            if let asset = project.asset(c.playbackMediaID) {
                let w = height * 0.8
                let count = min(40, max(1, Int((CGFloat(item.duration) * pps / w).rounded(.up))))
                let range = c.playbackSourceRange(mediaDuration: asset.duration)
                Filmstrip(url: model.store.mediaURL(for: asset, in: projectID), isPhoto: c.isPhoto,
                          times: (0..<count).map { range.start + c.sourceOffset(forTimelineOffset: Double((CGFloat($0) + 0.5) * w / pps)) },
                          thumbWidth: w, height: height)
            }
        case .text(let t):
            labelRow(symbol: item.isCaption ? "captions.bubble" : "textformat", text: t.text)
        case .sticker(let s):
            HStack(spacing: 6) {
                StickerThumb(sticker: s, side: height - 10)
                Text(s.shape.title).lineLimit(1)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MT.Palette.pearl)
            .padding(.leading, selected ? 18 : 6)
        }
    }

    private func labelRow(symbol: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold))
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(MT.Palette.pearl)
        .padding(.leading, selected ? 18 : 6)
    }
}

private struct AudioRibbon: View {
    let clip: AudioClip
    let project: Project
    let projectID: UUID
    let selected: Bool
    let pps: CGFloat
    let height: CGFloat
    let laneStep: CGFloat
    let model: EditorModel

    var body: some View {
        let color = clip.role == .voiceover ? MT.Palette.Track.voiceover : MT.Palette.Track.audio
        ZStack(alignment: .topLeading) {
            color.opacity(0.32)
            if let asset = project.asset(clip.mediaID) {
                WaveformStrip(url: model.store.mediaURL(for: asset, in: projectID), sourceStart: clip.sourceStart,
                              duration: clip.sourceDuration, color: color, muted: clip.muted)
                    .padding(.vertical, 4)
            }
            ForEach(Array(clip.timelineBeats.enumerated()), id: \.offset) { _, beat in
                Rectangle()
                    .fill(MT.Palette.champagne)
                    .frame(width: 1.5, height: height)
                    .offset(x: CGFloat(beat - clip.start) * pps)
            }
            HStack(spacing: 4) {
                Image(systemName: clip.role == .voiceover ? "mic.fill" : "music.note")
                Text(project.asset(clip.mediaID)?.displayName ?? clip.role.title).lineLimit(1)
                if clip.muted { Image(systemName: "speaker.slash.fill") }
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(MT.Palette.pearl)
            .padding(.leading, selected ? 18 : 6)
            .padding(.top, 3)
        }
        .modifier(RibbonChrome(selection: .audio(clip.id), selected: selected, movable: true, pps: pps, laneStep: laneStep,
                               label: "\(clip.role.title), \(project.asset(clip.mediaID)?.displayName ?? ""), \(TimeMath.spoken(clip.duration))\(clip.beats.isEmpty ? "" : ", \(clip.timelineBeats.count) beat markers")",
                               model: model))
    }
}

// MARK: - Pictures

/// Filmstrip frames, loaded from the shared thumbnail cache.
struct Filmstrip: View {
    let url: URL
    let isPhoto: Bool
    let times: [Double]
    let thumbWidth: CGFloat
    let height: CGFloat

    @Environment(\.displayScale) private var scale
    @State private var images: [CGImage?] = []

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<times.count, id: \.self) { i in
                Group {
                    if i < images.count, let image = images[i] {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        Color.clear
                    }
                }
                .frame(width: thumbWidth, height: height)
                .clipped()
            }
        }
        .frame(width: thumbWidth * CGFloat(times.count), height: height, alignment: .leading)
        .task(id: taskKey) {
            let loaded = await ThumbnailCache.shared.thumbnails(for: url, isPhoto: isPhoto, times: times, height: height * scale)
            if !Task.isCancelled { images = loaded }
        }
        .accessibilityHidden(true)
    }

    private var taskKey: String {
        "\(url.lastPathComponent)|\(Int(thumbWidth))|\(times.map { String(format: "%.2f", $0) }.joined(separator: ","))"
    }
}

/// Audio peaks of a clip's source range.
struct WaveformStrip: View {
    let url: URL
    let sourceStart: Double
    let duration: Double
    let color: Color
    var muted: Bool = false

    @State private var wave: Waveform?

    var body: some View {
        Canvas { ctx, size in
            guard let wave else { return }
            let count = max(1, Int(size.width / 3))
            let peaks = wave.slice(start: sourceStart, duration: duration, count: count)
            let mid = size.height / 2
            for (i, p) in peaks.enumerated() {
                let h = max(1.5, CGFloat(p) * size.height)
                let rect = CGRect(x: CGFloat(i) * 3, y: mid - h / 2, width: 2, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(muted ? MT.Palette.faint : color))
            }
        }
        .task(id: url) { wave = try? await WaveformCache.shared.waveform(for: url) }
        .accessibilityHidden(true)
    }
}

struct StickerThumb: View {
    let sticker: StickerContent
    let side: CGFloat
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let image = StickerRenderer.render(sticker, size: CGSize(width: side * scale, height: side * scale)) {
                Image(decorative: image, scale: scale).resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

// PROBE ONLY (branch scrub-probe): variants of how the timeline's scrub competes with taps on its items.
private enum ProbeTap { static let variant = UserDefaults.standard.integer(forKey: "mtProbe") }

private struct ProbeScrub<G: Gesture>: ViewModifier {
    let selected: Bool
    let scrub: G
    @ViewBuilder func body(content: Content) -> some View {
        switch ProbeTap.variant {
        case 4: content.highPriorityGesture(scrub)
        case 5: content.simultaneousGesture(scrub)
        case 6:
            content
                .gesture(scrub, including: selected ? .all : .subviews)
                .highPriorityGesture(scrub, including: selected ? .subviews : .all)
        default: content.gesture(scrub)
        }
    }
}
