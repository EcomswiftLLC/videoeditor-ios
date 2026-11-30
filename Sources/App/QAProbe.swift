#if DEBUG
import SwiftUI
import UIKit

/// Debug builds only. UI tests launch with `-mtUITest YES`, which adds an invisible accessibility element
/// ("mt-state") whose value describes the editor, so tests can assert real outcomes (clip counts, transforms,
/// speed, undo) instead of only checking that screens open. `-mtFixtures <folder>` points the "qa-editor" debug
/// screen at the QA footage. None of this exists in Release builds.
enum QAFlags {
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "mtUITest") }

    static var fixtures: URL? {
        guard let path = UserDefaults.standard.string(forKey: "mtFixtures"), !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// "key=value;key=value" summary of the editor for UI tests.
@MainActor
enum QAState {
    static func describe(_ model: EditorModel) -> String {
        let p = model.project
        var kv: [(String, String)] = []
        func add(_ k: String, _ v: String) { kv.append((k, v.replacingOccurrences(of: ";", with: ",").replacingOccurrences(of: "=", with: ":"))) }
        func f(_ v: Double) -> String { String(format: "%.3f", v) }
        add("clips", "\(p.mainTrack.count)")
        add("photos", "\(p.mainTrack.filter(\.isPhoto).count)")
        add("overlays", "\(p.overlays.count)")
        add("texts", "\(p.overlays.filter { $0.text != nil && !$0.isCaption }.count)")
        add("stickers", "\(p.overlays.filter { $0.sticker != nil }.count)")
        add("pips", "\(p.overlays.filter { $0.clip != nil }.count)")
        add("captions", "\(p.captionCount)")
        add("audio", "\(p.audio.count)")
        add("vo", "\(p.audio.filter { $0.role == .voiceover }.count)")
        add("extracted", "\(p.audio.filter { $0.role == .extracted }.count)")
        add("luts", "\(p.luts.count)")
        add("dur", f(p.duration))
        add("time", f(model.playback.currentTime))
        add("playing", model.playback.isPlaying ? "1" : "0")
        add("preparing", model.playback.isPreparing ? "1" : "0")
        add("undo", model.canUndo ? "1" : "0")
        add("redo", model.canRedo ? "1" : "0")
        add("aspect", p.canvas.aspect.rawValue)
        switch p.canvas.background {
        case .blur: add("bg", "blur")
        case .color(let c): add("bg", String(format: "color-%.2f-%.2f-%.2f", c.r, c.g, c.b))
        }
        add("panel", model.panel?.rawValue ?? "none")
        add("busy", model.busy?.title ?? "none")
        add("notice", model.notice ?? "none")
        add("recording", model.recorder.isRecording ? "1" : "0")
        add("countdown", model.countdown.map(String.init) ?? "none")
        add("order", p.mainTrack.map { String($0.id.uuidString.prefix(4)) }.joined(separator: ","))
        add("transitions", p.mainTrack.map { $0.transitionIn?.kind.rawValue ?? "-" }.joined(separator: ","))
        if let sel = model.selection {
            let local = model.localTime ?? 0
            let range = p.range(of: sel)
            switch sel {
            case .main(let id): add("sel", "main:\(p.mainIndex(of: id) ?? -1)")
            case .overlay:
                let kind: String
                switch model.selectedOverlay?.content {
                case .media?: kind = "media"
                case .text?: kind = model.selectedOverlay?.isCaption == true ? "caption" : "text"
                case .sticker?: kind = "sticker"
                case nil: kind = "?"
                }
                add("sel", "overlay:\(kind)")
            case .audio: add("sel", "audio:\(model.selectedAudio?.role.rawValue ?? "?")")
            }
            if let r = range {
                add("selStart", f(r.start))
                add("selDur", f(r.end - r.start))
            }
            if let placement = model.selectedPlacement {
                let t = placement.transform(at: local)
                add("selX", f(t.x)); add("selY", f(t.y)); add("selS", f(t.scale)); add("selR", f(t.rotation)); add("selO", f(t.opacity))
                add("kf", "\(placement.keyframes.count)")
                add("blend", placement.blend.rawValue)
            }
            if let c = model.selectedClip {
                add("speed", c.speed.curve?.id ?? String(format: "%.2f", c.speed.rate))
                add("reversed", c.reversed ? "1" : "0")
                add("fit", c.visual.fit.rawValue)
                add("crop", c.visual.crop.isFull ? "full" : "cropped")
                add("turns", "\(c.visual.quarterTurns)")
                add("flipH", c.visual.flipHorizontal ? "1" : "0")
                add("flipV", c.visual.flipVertical ? "1" : "0")
                add("look", c.visual.lookID ?? "none")
                add("lut", c.visual.lutID == nil ? "none" : "set")
                add("chroma", c.visual.chromaKey == nil ? "0" : "1")
                add("adjusted", c.visual.adjustments.isNeutral ? "0" : "1")
                add("muted", c.audio.muted ? "1" : "0")
                add("vol", f(c.audio.volume))
                add("fadeIn", f(c.audio.fadeIn))
                add("fadeOut", f(c.audio.fadeOut))
                add("transition", model.selectedMain?.transitionIn?.kind.rawValue ?? "none")
            }
            if let o = model.selectedOverlay {
                add("animIn", o.animationIn.rawValue)
                add("animOut", o.animationOut.rawValue)
                add("lane", "\(o.lane)")
                if let t = o.text {
                    add("text", t.text)
                    add("font", t.style.fontID)
                }
                if let s = o.sticker { add("shape", s.shape.rawValue) }
            }
            if let a = model.selectedAudio {
                add("muted", a.muted ? "1" : "0")
                add("vol", f(a.volume))
                add("fadeIn", f(a.fadeIn))
                add("fadeOut", f(a.fadeOut))
                add("beats", "\(a.beats.count)")
                add("lane", "\(a.lane)")
            }
        } else {
            add("sel", "none")
        }
        return kv.map { "\($0.0)=\($0.1)" }.joined(separator: ";")
    }
}

/// The invisible state element (only with `-mtUITest YES`).
struct QAStateProbe: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var playback: PlaybackController
    @ObservedObject var recorder: VoiceoverRecorder

    var body: some View {
        if QAFlags.enabled {
            Color.black.opacity(0.02)
                .frame(width: 2, height: 2)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityIdentifier("mt-state")
                .accessibilityLabel(Text("QA state"))
                .accessibilityValue(Text(QAState.describe(model)))
        }
    }
}

/// The export sheet's state for UI tests (phase, progress, file).
struct QAExportProbe: View {
    let phase: String
    let progress: Double
    var save: String = "idle"

    var body: some View {
        if QAFlags.enabled {
            Color.black.opacity(0.02)
                .frame(width: 2, height: 2)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityIdentifier("mt-export-state")
                .accessibilityLabel(Text("QA export state"))
                .accessibilityValue(Text("phase=\(phase);progress=\(String(format: "%.2f", progress));save=\(save)"))
        }
    }
}

/// Writes `<export>.qa.json` next to a finished export (UI test runs only), so the CI host can check the file
/// against what was chosen: size, frame rate, codec, duration, cut times and whether sound is expected.
enum QAExportSidecar {
    static func write(for url: URL, project: Project, settings: ExportSettings) {
        guard QAFlags.enabled else { return }
        let size = project.canvas.aspect.renderSize(shortSide: settings.resolution.shortSide)
        let slots = Timeline.mainLayout(project.mainTrack)
        let cuts: [[String: Any]] = slots.dropFirst().map { s in
            ["time": s.start + s.overlapIn / 2, "overlap": s.overlapIn,
             "transition": project.mainTrack[s.index].transitionIn?.kind.rawValue ?? "none"]
        }
        let audibleMain = project.mainTrack.contains { c in
            !c.isPhoto && !c.audio.muted && c.audio.volume > 0.0001 && (project.asset(c.playbackMediaID)?.hasAudio ?? false)
        }
        let audibleLanes = project.audio.contains { !$0.muted && $0.volume > 0.0001 }
        let audibleOverlays = project.overlays.contains { o in
            guard let c = o.clip else { return false }
            return !c.audio.muted && c.audio.volume > 0.0001 && (project.asset(c.playbackMediaID)?.hasAudio ?? false)
        }
        let info: [String: Any] = [
            "file": url.lastPathComponent,
            "width": Int(size.width), "height": Int(size.height),
            "fps": settings.fps, "codec": settings.codec.rawValue,
            "duration": project.duration,
            "expectAudio": audibleMain || audibleLanes || audibleOverlays,
            "cuts": cuts,
            "mainEnd": slots.last?.end ?? 0,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url.appendingPathExtension("qa.json"))
        }
    }
}
#endif
