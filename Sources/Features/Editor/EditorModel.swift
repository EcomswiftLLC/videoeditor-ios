import SwiftUI
import PhotosUI
import UIKit
import AVFoundation

/// The tool panels the editor can show (bottom drawer on iPhone portrait, inspector column elsewhere).
enum ToolPanel: String, Identifiable, Equatable {
    case addMedia, addAudio, addText, addSticker, addOverlay, captions, canvas, looksAll
    case speed, volume, reverse, crop, adjust, looks, lut, chroma, transition, animation, reorder
    case blend, textStyle, sticker, beats

    var id: String { rawValue }

    var title: String {
        switch self {
        case .addMedia: return "Add media"
        case .addAudio: return "Audio"
        case .addText: return "Add text"
        case .addSticker: return "Stickers"
        case .addOverlay: return "Overlay"
        case .captions: return "Captions"
        case .canvas: return "Canvas"
        case .looksAll: return "Filters"
        case .speed: return "Speed"
        case .volume: return "Volume"
        case .reverse: return "Reverse"
        case .crop: return "Crop and rotate"
        case .adjust: return "Adjust"
        case .looks: return "Looks"
        case .lut: return "LUT"
        case .chroma: return "Chroma key"
        case .transition: return "Transition"
        case .animation: return "Animation"
        case .reorder: return "Reorder clips"
        case .blend: return "Opacity and blend"
        case .textStyle: return "Text"
        case .sticker: return "Sticker"
        case .beats: return "Beats"
        }
    }
}

/// One button in the tool bar.
struct EditorTool: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var enabled: Bool = true
    var active: Bool = false
    let action: () -> Void
}

struct BusyState: Equatable {
    var title: String
    var progress: Double?
    var cancellable: Bool
}

#if DEBUG
/// How a debug screen or store capture opens the editor (selection, panel, time).
struct EditorSetup {
    var prepare: ((inout Project) -> Void)? = nil
    var select: ((Project) -> Selection?)? = nil
    var panel: ToolPanel? = nil
    var time: Double = 0
    var pointsPerSecond: CGFloat? = nil
    var showExport = false
}

extension EditorModel {
    convenience init(project: Project, library: ProjectLibrary, setup: EditorSetup) {
        var p = project
        if let prepare = setup.prepare {
            prepare(&p)
            library.save(p)
        }
        self.init(project: p, library: library)
        initialTime = setup.time
        if let pps = setup.pointsPerSecond {
            pointsPerSecond = pps
            zoomInitialized = true
        }
        showExport = setup.showExport
        if let select = setup.select { selection = select(p) }
        panel = setup.panel
    }
}
#endif

/// Everything the editor does goes through here: one project value, one undo history, one preview.
@MainActor
final class EditorModel: ObservableObject {
    enum Edge { case start, end }
    enum ImportTarget { case main, overlay, audio(AudioRole) }

    @Published private(set) var project: Project
    @Published var selection: Selection? = nil {
        didSet {
            if selection != oldValue {
                panel = nil
                history.breakCoalescing()
            }
        }
    }
    @Published var panel: ToolPanel?
    @Published var pointsPerSecond: CGFloat = 60
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var undoLabel: String?
    @Published private(set) var redoLabel: String?
    @Published var notice: String?
    @Published var busy: BusyState?
    /// True while a .cube file is being imported (Close and Export wait for it).
    @Published private(set) var lutImporting = false
    @Published var showExport = false
    @Published var isEditingText = false
    @Published var countdown: Int?
    @Published private(set) var snapGuide: Double?
    @Published var applyStyleToAllCaptions = true

    let playback: PlaybackController
    let library: ProjectLibrary
    let recorder = VoiceoverRecorder()
    var store: ProjectStore { library.store }
    var initialTime: Double = 0
    var zoomInitialized = false
    var didInitialSeek = false

    private var history = EditHistory()
    private var gestureBase: Project?
    private var workTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var lastSnapped = false
    private var voiceoverStart: Double = 0
    private var didClose = false
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?

    /// True from the moment a voiceover starts recording until it stops (Close and Export wait for it, so a take is
    /// never thrown away by leaving the editor).
    @Published private(set) var isRecordingVoiceover = false

    /// Work that writes files into the project is running: Close and Export are disabled until it ends.
    var isWorking: Bool { busy != nil || lutImporting || isRecordingVoiceover || countdown != nil }

    /// Export needs something to show (every Export button and the keyboard shortcut use this).
    var canExport: Bool { !(project.mainTrack.isEmpty && project.overlays.isEmpty) && !isWorking }

    /// After Close, late results of cancelled work must not edit the project: their files are deleted instead.
    private func discardAfterClose(_ assets: [MediaAsset]) -> Bool {
        guard didClose else { return false }
        for a in assets { try? FileManager.default.removeItem(at: store.mediaURL(for: a, in: project.id)) }
        return true
    }

    static let minPPS: CGFloat = 8
    static let maxPPS: CGFloat = 400

    init(project: Project, library: ProjectLibrary) {
        self.project = project
        self.library = library
        self.playback = PlaybackController(store: library.store)
        playback.update(project: project)
        library.editorOpened(project.id)
        // A call, Siri or an alarm takes the audio session: pause the preview and keep what was recorded so far.
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                                      object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.handleAudioInterruption(note) }
        }
        // Headphones unplugged: pause instead of carrying on through the speaker.
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                               object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            MainActor.assumeIsolated { self?.playback.pause() }
        }
    }

    deinit {
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
    }

    /// Handles `AVAudioSession.interruptionNotification` (also called by tests with a made-up notification).
    func handleAudioInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
        playback.pause()
        if recorder.isRecording {
            stopVoiceover()
        } else if countdown != nil {
            cancelCountdown()
        }
    }

    // MARK: Reading the selection

    var playhead: Double { playback.currentTime }

    var selectedMainIndex: Int? {
        if case .main(let id) = selection { return project.mainIndex(of: id) }
        return nil
    }

    var selectedMain: Clip? { selectedMainIndex.map { project.mainTrack[$0] } }

    var selectedOverlay: OverlayItem? {
        if case .overlay(let id) = selection, let i = project.overlayIndex(of: id) { return project.overlays[i] }
        return nil
    }

    var selectedAudio: AudioClip? {
        if case .audio(let id) = selection, let i = project.audioIndex(of: id) { return project.audio[i] }
        return nil
    }

    /// The main clip, or the clip inside a picture-in-picture overlay.
    var selectedClip: Clip? { selectedMain ?? selectedOverlay?.clip }

    var selectedPlacement: Placement? { selectedMain?.placement ?? selectedOverlay?.placement }

    var selectionRange: (start: Double, end: Double)? { selection.flatMap { project.range(of: $0) } }

    /// Playhead time relative to the selected item's start, or nil when the playhead is outside it.
    var localTime: Double? {
        guard let r = selectionRange else { return nil }
        let t = playhead
        guard t >= r.start - TimeMath.epsilon, t <= r.end + TimeMath.epsilon else { return nil }
        return (t - r.start).clamped(0, r.end - r.start)
    }

    var keyframeAtPlayhead: Bool {
        guard let local = localTime, let p = selectedPlacement else { return false }
        return p.keyframe(near: local, tolerance: 1.0 / 60.0) != nil
    }

    /// Plain description for headers and VoiceOver.
    func describe(_ sel: Selection) -> String {
        switch sel {
        case .main(let id):
            let n = (project.mainIndex(of: id) ?? 0) + 1
            return "Clip \(n)"
        case .overlay(let id):
            guard let i = project.overlayIndex(of: id) else { return "Overlay" }
            let item = project.overlays[i]
            switch item.content {
            case .media(let c): return c.isPhoto ? "Photo overlay" : "Video overlay"
            case .text(let t): return item.isCaption ? "Caption “\(t.text)”" : "Text “\(t.text)”"
            case .sticker(let s): return "Sticker, \(s.shape.title)"
            }
        case .audio(let id):
            guard let i = project.audioIndex(of: id) else { return "Audio" }
            let a = project.audio[i]
            let name = project.asset(a.mediaID)?.displayName ?? a.role.title
            return "\(a.role.title), \(name)"
        }
    }

    // MARK: Selection and panels

    func select(_ sel: Selection?, panel newPanel: ToolPanel? = nil) {
        selection = sel
        panel = newPanel
    }

    func toggleSelect(_ sel: Selection) {
        if selection == sel { selection = nil } else { selection = sel }
        MTHaptics.tap()
    }

    func togglePanel(_ p: ToolPanel) {
        panel = panel == p ? nil : p
    }

    func closePanel() {
        panel = nil
        isEditingText = false
        history.breakCoalescing()
    }

    // MARK: Editing core

    /// Applies one recorded edit. Returns false when nothing changed (no undo step then).
    @discardableResult
    func edit(_ label: String, coalesce: String? = nil, _ change: (inout Project) -> Bool) -> Bool {
        guard !didClose else { return false }
        var next = project
        guard change(&next), next != project else { return false }
        history.record(project, label: label, coalesceKey: coalesce)
        commit(next)
        return true
    }

    /// Ends slider coalescing so the next drag is its own undo step.
    func endContinuousEdit() { history.breakCoalescing() }

    private func commit(_ next: Project) {
        project = next
        if let sel = selection, !next.contains(sel) { selection = nil }
        canUndo = history.canUndo
        canRedo = history.canRedo
        undoLabel = history.undoLabel
        redoLabel = history.redoLabel
        playback.update(project: next)
        library.scheduleSave(next)
    }

    func undo() {
        let label = history.undoLabel
        guard let p = history.undo(current: project) else { return }
        commit(p)
        announce("Undid \(label?.lowercased() ?? "the last change")")
    }

    func redo() {
        let label = history.redoLabel
        guard let p = history.redo(current: project) else { return }
        commit(p)
        announce("Redid \(label?.lowercased() ?? "the change")")
    }

    // Live gestures: every update starts again from the state at the beginning, so the end result is exact and
    // the whole gesture is one undo step.

    func beginGesture() {
        guard gestureBase == nil else { return }
        gestureBase = project
        lastSnapped = false
    }

    func updateGesture(_ change: (inout Project) -> Bool) {
        guard let base = gestureBase else { return }
        var next = base
        let changed = change(&next)
        let value = changed ? next : base
        guard value != project else { return }
        project = value
        playback.update(project: value)
    }

    func endGesture(_ label: String) {
        guard let base = gestureBase else { return }
        gestureBase = nil
        snapGuide = nil
        if project != base {
            history.record(base, label: label)
            commit(project)
        }
    }

    // MARK: Typed edit helpers

    @discardableResult
    func editClip(_ label: String, coalesce: String? = nil, _ change: (inout Clip) -> Void) -> Bool {
        guard let sel = selection else { return false }
        let key = coalesce.map { "\($0)-\(sel.id)" }
        return edit(label, coalesce: key) { p in
            switch sel {
            case .main(let id): return p.updateMain(id, change)
            case .overlay(let id):
                return p.updateOverlay(id) { item in
                    if case .media(var c) = item.content {
                        change(&c)
                        item.content = .media(c)
                    }
                }
            case .audio: return false
            }
        }
    }

    @discardableResult
    func editPlacement(_ label: String, coalesce: String? = nil, _ change: (inout Placement) -> Void) -> Bool {
        guard let sel = selection else { return false }
        let key = coalesce.map { "\($0)-\(sel.id)" }
        return edit(label, coalesce: key) { p in
            switch sel {
            case .main(let id): return p.updateMain(id) { change(&$0.placement) }
            case .overlay(let id): return p.updateOverlay(id) { change(&$0.placement) }
            case .audio: return false
            }
        }
    }

    @discardableResult
    func editOverlay(_ label: String, coalesce: String? = nil, _ change: (inout OverlayItem) -> Void) -> Bool {
        guard case .overlay(let id) = selection else { return false }
        return edit(label, coalesce: coalesce.map { "\($0)-\(id)" }) { p in p.updateOverlay(id, change) }
    }

    @discardableResult
    func editAudio(_ label: String, coalesce: String? = nil, _ change: (inout AudioClip) -> Void) -> Bool {
        guard case .audio(let id) = selection else { return false }
        return edit(label, coalesce: coalesce.map { "\($0)-\(id)" }) { p in p.updateAudio(id, change) }
    }

    @discardableResult
    func editText(_ label: String, coalesce: String? = nil, _ change: (inout TextContent) -> Void) -> Bool {
        editOverlay(label, coalesce: coalesce) { item in
            if case .text(var t) = item.content {
                change(&t)
                item.content = .text(t)
            }
        }
    }

    /// True when the text panel edits the shared caption style (no item selected, or a caption with "all captions" on).
    var textPanelEditsCaptionStyle: Bool {
        guard let item = selectedOverlay else { return true }
        return item.isCaption && applyStyleToAllCaptions
    }

    var textPanelStyle: TextStyle {
        if !textPanelEditsCaptionStyle, let t = selectedOverlay?.text { return t.style }
        return project.captionStyle
    }

    func editTextStyle(_ label: String, coalesce: String? = nil, _ change: (inout TextStyle) -> Void) {
        if textPanelEditsCaptionStyle {
            edit(label, coalesce: coalesce.map { "caption-\($0)" }) { p in
                var s = p.captionStyle
                change(&s)
                guard s != p.captionStyle || p.overlays.contains(where: { $0.isCaption && $0.text?.style != s }) else { return false }
                p.applyCaptionStyle(s)
                return true
            }
        } else {
            editText(label, coalesce: coalesce) { change(&$0.style) }
        }
    }

    // MARK: Actions

    func split() {
        let t = playhead
        if let sel = selection {
            let ok = edit("Split") { p in p.split(sel, at: t) != nil }
            if ok { MTHaptics.tap() } else { show("Move the playhead inside the selected item to split it.") }
        } else {
            let ok = edit("Split") { p in p.splitMain(at: t) != nil }
            if ok { MTHaptics.tap() } else { show("Move the playhead inside a clip to split it.") }
        }
    }

    func deleteSelection() {
        guard let sel = selection else { return }
        let name = describe(sel)
        if edit("Delete", { $0.delete(sel) }) {
            selection = nil
            announce("\(name) deleted")
        }
    }

    func duplicateSelection() {
        guard let sel = selection else { return }
        var copy: Selection?
        if edit("Duplicate", { p in copy = p.duplicate(sel); return copy != nil }), let copy {
            selection = copy
        }
    }

    var selectionIsMuted: Bool {
        if let a = selectedAudio { return a.muted }
        return selectedClip?.audio.muted ?? false
    }

    func toggleMute() {
        if selectedAudio != nil {
            editAudio(selectionIsMuted ? "Unmute" : "Mute") { $0.muted.toggle() }
        } else {
            editClip(selectionIsMuted ? "Unmute" : "Mute") { $0.audio.muted.toggle() }
        }
    }

    func toggleFit() {
        editClip("Fit or fill") { $0.visual.fit = $0.visual.fit == .fit ? .fill : .fit }
    }

    func extractAudio() {
        guard case .main(let id) = selection else { return }
        var newID: UUID?
        if edit("Extract audio", { p in newID = p.detachAudio(id); return newID != nil }), let newID {
            selection = .audio(newID)
            announce("Audio extracted to its own track")
        } else {
            show("Only video clips with sound, at normal speed and playing forwards, can have their audio extracted.")
        }
    }

    func moveLane(by delta: Int) {
        guard let item = selectedOverlay else { return }
        let target = item.lane + delta
        guard target >= 0 else {
            show("This item is already on the lowest layer.")
            return
        }
        let id = item.id
        edit(delta > 0 ? "Bring forward" : "Send back") { $0.moveOverlay(id, start: item.start, lane: target) }
    }

    func moveMain(from: Int, to: Int) {
        edit("Reorder") { $0.moveMain(from: from, to: to) }
    }

    func setAspect(_ aspect: AspectRatio) {
        edit("Canvas ratio") { p in p.canvas.aspect = aspect; return true }
    }

    func setBackground(_ background: CanvasBackground) {
        edit("Canvas background") { p in p.canvas.background = background; return true }
    }

    func applyLookToAll(_ id: String?) {
        edit("Look for every clip") { p in
            for i in p.mainTrack.indices {
                p.mainTrack[i].visual.lookID = id
                p.mainTrack[i].visual.lookIntensity = 1
            }
            return true
        }
    }

    func setTransition(_ kind: TransitionKind?, clipID: UUID) {
        edit("Transition") { p in
            p.updateMain(clipID) { c in
                if let kind {
                    c.transitionIn = Transition(kind: kind, duration: c.transitionIn?.duration ?? 0.5)
                } else {
                    c.transitionIn = nil
                }
            }
        }
    }

    func applyTransitionToAll(from clipID: UUID) {
        guard let i = project.mainIndex(of: clipID) else { return }
        let t = project.mainTrack[i].transitionIn
        edit("Transition for every cut") { p in
            for j in p.mainTrack.indices where j > 0 { p.mainTrack[j].transitionIn = t }
            return true
        }
    }

    func toggleKeyframe() {
        guard let local = localTime, let placement = selectedPlacement else { return }
        if let k = placement.keyframe(near: local, tolerance: 1.0 / 60.0) {
            editPlacement("Remove keyframe") { $0.removeKeyframe(near: k.time) }
            announce("Keyframe removed")
        } else {
            editPlacement("Add keyframe") { $0.setKeyframe(at: local, value: $0.transform(at: local)) }
            announce("Keyframe added")
            MTHaptics.tap()
        }
    }

    func setEasingAtPlayhead(_ easing: Easing) {
        guard let local = localTime else { return }
        editPlacement("Keyframe easing") { p in
            if let i = p.keyframes.lastIndex(where: { $0.time <= local + TimeMath.epsilon }) {
                p.keyframes[i].easing = easing
            }
        }
    }

    func clearKeyframes() {
        let local = localTime ?? 0
        editPlacement("Clear keyframes") { p in
            p.base = p.transform(at: local)
            p.keyframes.removeAll()
        }
    }

    func nudgeTrim(_ sel: Selection, edge: Edge, by seconds: Double) {
        let sd = edge == .start ? seconds : 0, ed = edge == .end ? seconds : 0
        edit("Trim", coalesce: "trim-\(sel.id)") { p in
            switch sel {
            case .main(let id): return p.trimMain(id, startDelta: sd, endDelta: ed)
            case .overlay(let id): return p.trimOverlay(id, startDelta: sd, endDelta: ed)
            case .audio(let id): return p.trimAudio(id, startDelta: sd, endDelta: ed)
            }
        }
    }

    /// Moves an overlay or audio clip in time and/or to another lane (VoiceOver actions and buttons).
    func moveItem(_ sel: Selection, to start: Double? = nil, by delta: Double = 0, laneDelta: Int = 0) {
        guard let r = project.range(of: sel) else { return }
        let newStart = max(0, (start ?? r.start) + delta)
        let moved = edit("Move", coalesce: "move-\(sel.id)") { p in
            switch sel {
            case .overlay(let id):
                guard let i = p.overlayIndex(of: id) else { return false }
                return p.moveOverlay(id, start: newStart, lane: max(0, p.overlays[i].lane + laneDelta))
            case .audio(let id):
                guard let i = p.audioIndex(of: id) else { return false }
                return p.moveAudio(id, start: newStart, lane: max(0, p.audio[i].lane + laneDelta))
            case .main:
                return false
            }
        }
        if moved, let r2 = project.range(of: sel) {
            announce("Starts at \(TimeMath.spoken(r2.start))")
        }
    }

    // MARK: Live timeline gestures

    private func noteSnap(_ snapped: Bool, at time: Double?) {
        if snapped && !lastSnapped { MTHaptics.tap() }
        lastSnapped = snapped
        snapGuide = snapped ? time : nil
    }

    func liveTrim(_ sel: Selection, edge: Edge, delta rawDelta: Double) {
        guard let base = gestureBase, let r = base.range(of: sel) else { return }
        var delta = rawDelta
        var snappedAt: Double?
        let canSnap: Bool
        if case .main = sel { canSnap = edge == .end } else { canSnap = true }
        if canSnap {
            let edgeTime = edge == .start ? r.start : r.end
            let points = Timeline.snapPoints(in: base, playhead: playhead, excluding: sel.id)
            let s = Timeline.snap(edgeTime + rawDelta, to: points, tolerance: Double(10 / pointsPerSecond))
            if s.snapped {
                delta = s.value - edgeTime
                snappedAt = s.value
            }
        }
        noteSnap(snappedAt != nil, at: snappedAt)
        let sd = edge == .start ? delta : 0, ed = edge == .end ? delta : 0
        updateGesture { p in
            switch sel {
            case .main(let id): return p.trimMain(id, startDelta: sd, endDelta: ed)
            case .overlay(let id): return p.trimOverlay(id, startDelta: sd, endDelta: ed)
            case .audio(let id): return p.trimAudio(id, startDelta: sd, endDelta: ed)
            }
        }
    }

    func liveMove(_ sel: Selection, delta: Double, laneDelta: Int) {
        guard let base = gestureBase, let r = base.range(of: sel) else { return }
        let length = r.end - r.start
        var start = max(0, r.start + delta)
        let points = Timeline.snapPoints(in: base, playhead: playhead, excluding: sel.id)
        let tol = Double(10 / pointsPerSecond)
        let a = Timeline.snap(start, to: points, tolerance: tol)
        let b = Timeline.snap(start + length, to: points, tolerance: tol)
        var snappedAt: Double?
        if a.snapped && (!b.snapped || abs(a.value - start) <= abs(b.value - start - length)) {
            start = a.value
            snappedAt = a.value
        } else if b.snapped {
            start = max(0, b.value - length)
            snappedAt = b.value
        }
        noteSnap(snappedAt != nil, at: snappedAt)
        updateGesture { p in
            switch sel {
            case .overlay(let id):
                guard let i = p.overlayIndex(of: id) else { return false }
                return p.moveOverlay(id, start: start, lane: max(0, p.overlays[i].lane + laneDelta))
            case .audio(let id):
                guard let i = p.audioIndex(of: id) else { return false }
                return p.moveAudio(id, start: start, lane: max(0, p.audio[i].lane + laneDelta))
            case .main: return false
            }
        }
    }

    /// Move, scale and rotate on the canvas. `base` is the transform when the gesture began.
    func liveTransform(base tr: Transform2D, dx: Double, dy: Double, scale: Double, rotation: Double) {
        guard let sel = selection, let local = localTime else { return }
        var x = tr.x + dx, y = tr.y + dy
        var snapped = false
        if abs(x - 0.5) < 0.012 { x = 0.5; snapped = true }
        if abs(y - 0.5) < 0.012 { y = 0.5; snapped = true }
        if snapped && !lastSnapped { MTHaptics.tap() }
        lastSnapped = snapped
        let newScale = (tr.scale * scale).clamped(Transform2D.minScale, Transform2D.maxScale)
        var angle = tr.rotation + rotation
        let nearest = (angle / 90).rounded() * 90
        if rotation != 0, abs(angle - nearest) < 2.5 { angle = nearest }
        let apply: (inout Transform2D) -> Void = { t in
            t.x = x.clamped(-0.5, 1.5)
            t.y = y.clamped(-0.5, 1.5)
            t.scale = newScale
            t.rotation = angle
        }
        updateGesture { p in
            switch sel {
            case .main(let id): return p.updateMain(id) { $0.placement.edit(at: local, apply) }
            case .overlay(let id): return p.updateOverlay(id) { $0.placement.edit(at: local, apply) }
            case .audio: return false
            }
        }
    }

    /// Live crop (one undo step per drag).
    func liveCrop(_ rect: CropRect) {
        guard let sel = selection else { return }
        let r = rect.normalized()
        updateGesture { p in
            switch sel {
            case .main(let id): return p.updateMain(id) { $0.visual.crop = r }
            case .overlay(let id):
                return p.updateOverlay(id) { item in
                    if case .media(var c) = item.content { c.visual.crop = r; item.content = .media(c) }
                }
            case .audio: return false
            }
        }
    }

    // MARK: Adding things

    func importPicker(_ items: [PhotosPickerItem], to target: ImportTarget) {
        guard !items.isEmpty else { return }
        let pid = project.id, store = self.store
        startImport(count: items.count, target: target) {
            await MediaImporter.importPickerItems(items, into: pid, store: store)
        }
    }

    func importFiles(_ urls: [URL], to target: ImportTarget) {
        guard !urls.isEmpty else { return }
        let pid = project.id, store = self.store
        var audioOnly = false
        if case .audio = target { audioOnly = true }
        startImport(count: urls.count, target: target) {
            await MediaImporter.importFiles(urls, into: pid, store: store, audioOnly: audioOnly)
        }
    }

    private func startImport(count: Int, target: ImportTarget, _ work: @escaping () async -> MediaImportResult) {
        playback.pause()
        busy = BusyState(title: count == 1 ? "Adding 1 file to the project" : "Adding \(count) files to the project", progress: nil, cancellable: false)
        workTask = Task {
            let result = await work()
            self.finishImport(result, target: target)
        }
    }

    private func finishImport(_ result: MediaImportResult, target: ImportTarget) {
        busy = nil
        if discardAfterClose(result.assets) { return }
        let t = playhead
        var newSelection: Selection?
        if !result.assets.isEmpty {
            let label: String
            switch target {
            case .main: label = "Add media"
            case .overlay: label = "Add overlay"
            case .audio: label = "Add audio"
            }
            edit(label) { p in
                p.media.append(contentsOf: result.assets)
                switch target {
                case .main:
                    let clips = result.assets.filter(\.isVisual).map { p.makeClip(for: $0) }
                    if !clips.isEmpty { p.insertMain(clips, at: t) }
                case .overlay:
                    for a in result.assets where a.isVisual {
                        let c = p.makeClip(for: a)
                        newSelection = .overlay(p.addOverlay(.media(c), at: t, duration: c.timelineDuration))
                    }
                case .audio(let role):
                    for a in result.assets where a.kind == .audio {
                        newSelection = .audio(p.addAudio(a, role: role, at: t))
                    }
                }
                return true
            }
            panel = nil
        }
        if let newSelection { selection = newSelection }
        if !result.failures.isEmpty {
            show(result.failures.joined(separator: "\n"))
        } else if !result.assets.isEmpty {
            announce(result.assets.count == 1 ? "1 file added" : "\(result.assets.count) files added")
        }
    }

    func addText(_ preset: TextPreset) {
        let t = playhead
        var id: UUID?
        edit("Add text") { p in
            let newID = p.addOverlay(.text(TextContent(text: preset.sample, style: preset.style)), at: t, duration: Project.defaultTextDuration)
            _ = p.updateOverlay(newID) { o in
                o.placement.base = preset.placement
                o.animationIn = preset.animationIn
                o.animationOut = preset.animationOut
            }
            id = newID
            return true
        }
        if let id { select(.overlay(id), panel: .textStyle) }
    }

    func addSticker(_ shape: StickerShape, color: RGBA = RGBA(hex: 0xF4D9A8), secondary: RGBA = .white) {
        let t = playhead
        var id: UUID?
        edit("Add sticker") { p in
            id = p.addOverlay(.sticker(StickerContent(shape: shape, color: color, secondaryColor: secondary)), at: t, duration: 3)
            return true
        }
        if let id { select(.overlay(id), panel: .sticker) }
    }

    func addCaption() {
        let t = playhead
        var id: UUID?
        edit("Add caption") { p in
            id = p.addOverlay(.text(TextContent(text: "New caption", style: p.captionStyle)), at: t, duration: 2, isCaption: true)
            return true
        }
        if let id { select(.overlay(id), panel: .textStyle) }
    }

    func removeAllCaptions() {
        edit("Remove captions") { p in
            let before = p.overlays.count
            p.overlays.removeAll { $0.isCaption }
            return p.overlays.count != before
        }
    }

    func generateCaptions() {
        let p0 = project, store = self.store
        playback.pause()
        busy = BusyState(title: "Making captions on this device", progress: nil, cancellable: true)
        workTask = Task {
            do {
                let lines = try await CaptionGenerator.generate(project: p0, store: store)
                // Cancelled or closed while recognising: nothing is added.
                guard !Task.isCancelled, !self.didClose else { return }
                self.busy = nil
                if lines.isEmpty {
                    self.show(MTEngineError.captionsNoSpeech.errorDescription ?? "")
                } else {
                    self.edit("Auto captions") { p in
                        p.replaceCaptions(lines.map { (text: $0.text, start: $0.start, end: $0.end) })
                        return true
                    }
                    self.announce("\(lines.count) captions added")
                }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                self.busy = nil
                self.show(MTEngineError.describe(error))
            }
        }
    }

    func cancelWork() {
        workTask?.cancel()
        workTask = nil
        busy = nil
    }

    func freezeFrame() {
        let t = playhead, p0 = project, store = self.store
        playback.pause()
        busy = BusyState(title: "Capturing the frame", progress: nil, cancellable: false)
        workTask = Task {
            do {
                let asset = try await FrameGrabber.grabFreezeFrame(project: p0, at: t, store: store)
                self.busy = nil
                if self.discardAfterClose([asset]) { return }
                var newID: UUID?
                self.edit("Freeze frame") { p in
                    p.media.append(asset)
                    newID = p.insertFreezeFrame(asset, at: t)
                    return newID != nil
                }
                if let newID { self.selection = .main(newID) }
            } catch {
                self.busy = nil
                self.show(MTEngineError.describe(error))
            }
        }
    }

    func reverseSelectedClip() {
        guard let sel = selection, let clip = selectedClip, !clip.isPhoto else { return }
        if clip.reversedMediaID != nil {
            editClip(clip.reversed ? "Play forwards" : "Reverse") { $0.reversed.toggle() }
            return
        }
        guard let media = project.asset(clip.mediaID) else { return }
        let pid = project.id, store = self.store
        playback.pause()
        busy = BusyState(title: "Reversing the clip", progress: 0, cancellable: true)
        workTask = Task {
            do {
                let asset = try await ReverseRenderer.makeReversedCopy(of: media, projectID: pid, store: store) { value in
                    Task { @MainActor [weak self] in
                        if self?.busy != nil { self?.busy?.progress = value }
                    }
                }
                self.busy = nil
                if self.discardAfterClose([asset]) { return }
                self.edit("Reverse") { p in
                    p.media.append(asset)
                    switch sel {
                    case .main(let id):
                        return p.updateMain(id) { $0.reversed = true; $0.reversedMediaID = asset.id }
                    case .overlay(let id):
                        return p.updateOverlay(id) { item in
                            if case .media(var c) = item.content {
                                c.reversed = true
                                c.reversedMediaID = asset.id
                                item.content = .media(c)
                            }
                        }
                    case .audio: return false
                    }
                }
            } catch {
                if Task.isCancelled { return }
                self.busy = nil
                if case MTEngineError.reverseCancelled = error { return }
                self.show(MTEngineError.describe(error))
            }
        }
    }

    func addBeatAtPlayhead() {
        guard let a = selectedAudio else { return }
        let t = playhead
        guard t >= a.start, t <= a.end else {
            show("Move the playhead over this audio clip to add a beat.")
            return
        }
        let source = TimeMath.quantize(a.sourceStart + (t - a.start))
        editAudio("Add beat") { clip in
            guard !clip.beats.contains(where: { abs($0 - source) < 0.05 }) else { return }
            clip.beats.append(source)
            clip.beats.sort()
        }
        MTHaptics.tap()
    }

    func detectBeats() {
        guard let a = selectedAudio, let asset = project.asset(a.mediaID) else { return }
        let url = store.mediaURL(for: asset, in: project.id)
        let id = a.id
        busy = BusyState(title: "Finding beats", progress: nil, cancellable: true)
        workTask = Task {
            do {
                let beats = try await BeatDetector.detectBeats(in: url)
                // Cancelled while detecting: the beats are not written.
                guard !Task.isCancelled, !self.didClose else { return }
                self.busy = nil
                self.edit("Detect beats") { p in p.updateAudio(id) { $0.beats = beats } }
                self.announce(beats.isEmpty ? "No clear beats found" : "\(beats.count) beats marked")
            } catch {
                // A cancelled run ends late: it must not clear the progress of one started after it.
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                self.busy = nil
                self.show(MTEngineError.describe(error))
            }
        }
    }

    // MARK: Voiceover

    func startVoiceover() {
        guard countdown == nil, !recorder.isRecording else { return }
        workTask = Task {
            guard await VoiceoverRecorder.requestPermission() else {
                self.show(MTEngineError.microphoneDenied.errorDescription ?? "")
                return
            }
            self.playback.pause()
            self.voiceoverStart = self.playhead
            for n in [3, 2, 1] {
                self.countdown = n
                UIAccessibility.post(notification: .announcement, argument: "\(n)")
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { self.countdown = nil; return }
            }
            self.countdown = nil
            do {
                try await self.recorder.start(projectID: self.project.id, store: self.store)
                self.isRecordingVoiceover = true
                self.playback.player.isMuted = true
                self.playback.play()
            } catch {
                self.show(MTEngineError.describe(error))
            }
        }
    }

    func cancelCountdown() {
        workTask?.cancel()
        countdown = nil
    }

    func stopVoiceover() {
        guard recorder.isRecording else { return }
        isRecordingVoiceover = false
        playback.pause()
        playback.player.isMuted = false
        let start = voiceoverStart
        let number = project.audio.filter { $0.role == .voiceover }.count + 1
        Task {
            do {
                let asset = try await self.recorder.stop(displayName: "Voiceover \(number)")
                if self.discardAfterClose([asset]) { return }
                var newID: UUID?
                self.edit("Record voiceover") { p in
                    p.media.append(asset)
                    newID = p.addAudio(asset, role: .voiceover, at: start)
                    return true
                }
                if let newID { self.selection = .audio(newID) }
            } catch {
                self.show(MTEngineError.describe(error))
            }
        }
    }

    // MARK: Messages

    func show(_ message: String) {
        guard !message.isEmpty else { return }
        notice = message
        UIAccessibility.post(notification: .announcement, argument: message)
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { self.notice = nil }
        }
    }

    func announce(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    // MARK: Zoom

    var maxPPS: CGFloat {
        let d = max(project.duration, 1)
        return max(Self.minPPS * 2, min(Self.maxPPS, CGFloat(14_000 / d)))
    }

    func setZoom(_ pps: CGFloat) {
        pointsPerSecond = pps.clamped(Self.minPPS, maxPPS)
    }

    func fitZoom(width: CGFloat) {
        guard !zoomInitialized, project.duration > 0, width > 0 else { return }
        zoomInitialized = true
        setZoom(width * 0.8 / CGFloat(project.duration))
    }

    // MARK: Close

    /// Saves, clears undo, and deletes media nothing uses any more. Safe to call twice.
    func close() {
        guard !didClose else { return }
        didClose = true
        workTask?.cancel()
        if recorder.isRecording { recorder.cancel() }
        isRecordingVoiceover = false
        countdown = nil
        playback.pause()
        library.save(project)
        library.flushPendingSaves()
        history.clear()
        _ = library.purgeUnusedMedia(project)
        library.flushPendingSaves()
        library.editorClosed(project.id)
    }

    // MARK: LUT import

    /// Imports a .cube file off the main thread. The LUT is applied to the clip that was selected when the import
    /// started (if any), never to whatever happens to be selected when it finishes.
    func importLUT(_ url: URL) {
        guard !lutImporting else { return }
        lutImporting = true
        let projectID = project.id, store = self.store
        let target = selection
        Task {
            defer { self.lutImporting = false }
            do {
                let lut = try await LUTLoader.importLUTAsync(from: url, into: projectID, store: store)
                if self.didClose {
                    try? FileManager.default.removeItem(at: store.lutURL(for: lut, in: projectID))
                    return
                }
                self.edit("Import LUT") { p in
                    p.luts.append(lut)
                    switch target {
                    case .main(let id):
                        _ = p.updateMain(id) { $0.visual.lutID = lut.id; $0.visual.lutIntensity = 1 }
                    case .overlay(let id):
                        _ = p.updateOverlay(id) { item in
                            if case .media(var c) = item.content {
                                c.visual.lutID = lut.id
                                c.visual.lutIntensity = 1
                                item.content = .media(c)
                            }
                        }
                    case .audio, .none:
                        break
                    }
                    return true
                }
            } catch {
                if !self.didClose { self.show(MTEngineError.describe(error)) }
            }
        }
    }
}

extension CGFloat {
    func clamped(_ lower: CGFloat, _ upper: CGFloat) -> CGFloat { Swift.min(Swift.max(self, lower), upper) }
}
