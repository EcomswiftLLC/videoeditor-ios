import SwiftUI

/// The tool bar contents for what is selected.
extension EditorModel {
    var tools: [EditorTool] {
        guard let sel = selection else { return rootTools }
        switch sel {
        case .main: return mainTools
        case .overlay: return overlayTools
        case .audio: return audioTools
        }
    }

    private func panelTool(_ title: String, _ symbol: String, _ p: ToolPanel, enabled: Bool = true) -> EditorTool {
        EditorTool(id: "panel-\(p.rawValue)", title: title, symbol: symbol, enabled: enabled, active: panel == p) { [weak self] in
            self?.togglePanel(p)
        }
    }

    private func actionTool(_ id: String, _ title: String, _ symbol: String, enabled: Bool = true, _ action: @escaping () -> Void) -> EditorTool {
        EditorTool(id: id, title: title, symbol: symbol, enabled: enabled, active: false, action: action)
    }

    private var rootTools: [EditorTool] {
        [
            panelTool("Media", "photo.on.rectangle.angled", .addMedia),
            actionTool("split", "Split", "scissors", enabled: !project.mainTrack.isEmpty) { [weak self] in self?.split() },
            panelTool("Audio", "music.note", .addAudio),
            panelTool("Text", "textformat", .addText),
            panelTool("Stickers", "star.circle", .addSticker),
            panelTool("Overlay", "pip", .addOverlay),
            panelTool("Captions", "captions.bubble", .captions),
            panelTool("Canvas", "aspectratio", .canvas),
            panelTool("Filters", "camera.filters", .looksAll, enabled: !project.mainTrack.isEmpty),
            panelTool("Reorder", "arrow.left.arrow.right", .reorder, enabled: project.mainTrack.count > 1),
        ]
    }

    private var mainTools: [EditorTool] {
        let clip = selectedMain
        let isPhoto = clip?.isPhoto ?? false
        let index = selectedMainIndex ?? 0
        let muted = clip?.audio.muted ?? false
        let hasSound = clip.flatMap { project.asset($0.mediaID)?.hasAudio } ?? false
        return [
            actionTool("split", "Split", "scissors") { [weak self] in self?.split() },
            panelTool("Speed", "speedometer", .speed, enabled: !isPhoto),
            panelTool("Volume", "speaker.wave.2", .volume, enabled: hasSound),
            actionTool("mute", muted ? "Unmute" : "Mute", muted ? "speaker.wave.2" : "speaker.slash", enabled: hasSound) { [weak self] in self?.toggleMute() },
            actionTool("extract", "Extract audio", "waveform", enabled: hasSound && !isPhoto) { [weak self] in self?.extractAudio() },
            panelTool("Reverse", "backward", .reverse, enabled: !isPhoto),
            actionTool("freeze", "Freeze frame", "snowflake") { [weak self] in self?.freezeFrame() },
            panelTool("Crop", "crop.rotate", .crop),
            actionTool("fit", clip?.visual.fit == .fit ? "Fill frame" : "Fit frame", clip?.visual.fit == .fit ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left") { [weak self] in self?.toggleFit() },
            panelTool("Adjust", "slider.horizontal.3", .adjust),
            panelTool("Looks", "camera.filters", .looks),
            panelTool("LUT", "cube", .lut),
            panelTool("Chroma key", "eyedropper.halffull", .chroma),
            panelTool("Transition", "square.split.2x1", .transition, enabled: index > 0),
            panelTool("Animation", "diamond", .animation),
            panelTool("Reorder", "arrow.left.arrow.right", .reorder, enabled: project.mainTrack.count > 1),
            actionTool("duplicate", "Duplicate", "plus.square.on.square") { [weak self] in self?.duplicateSelection() },
            actionTool("delete", "Delete", "trash") { [weak self] in self?.deleteSelection() },
        ]
    }

    private var overlayTools: [EditorTool] {
        guard let item = selectedOverlay else { return [] }
        let common: [EditorTool] = [
            panelTool("Animation", "diamond", .animation),
            panelTool("Opacity", "circle.lefthalf.filled", .blend),
            actionTool("split", "Split", "scissors") { [weak self] in self?.split() },
            actionTool("forward", "Bring forward", "square.2.layers.3d.top.filled") { [weak self] in self?.moveLane(by: 1) },
            actionTool("back", "Send back", "square.2.layers.3d.bottom.filled", enabled: item.lane > 0) { [weak self] in self?.moveLane(by: -1) },
            actionTool("duplicate", "Duplicate", "plus.square.on.square") { [weak self] in self?.duplicateSelection() },
            actionTool("delete", "Delete", "trash") { [weak self] in self?.deleteSelection() },
        ]
        switch item.content {
        case .media(let c):
            let hasSound = project.asset(c.mediaID)?.hasAudio ?? false
            let media: [EditorTool] = [
                panelTool("Speed", "speedometer", .speed, enabled: !c.isPhoto),
                panelTool("Volume", "speaker.wave.2", .volume, enabled: hasSound && !c.isPhoto),
                panelTool("Crop", "crop.rotate", .crop),
                panelTool("Adjust", "slider.horizontal.3", .adjust),
                panelTool("Looks", "camera.filters", .looks),
                panelTool("LUT", "cube", .lut),
                panelTool("Chroma key", "eyedropper.halffull", .chroma),
                panelTool("Reverse", "backward", .reverse, enabled: !c.isPhoto),
            ]
            return media + common
        case .text:
            return [panelTool("Edit text", "character.cursor.ibeam", .textStyle)] + common
        case .sticker:
            return [panelTool("Sticker", "paintpalette", .sticker)] + common
        }
    }

    private var audioTools: [EditorTool] {
        let muted = selectedAudio?.muted ?? false
        return [
            actionTool("split", "Split", "scissors") { [weak self] in self?.split() },
            panelTool("Volume", "speaker.wave.2", .volume),
            actionTool("mute", muted ? "Unmute" : "Mute", muted ? "speaker.wave.2" : "speaker.slash") { [weak self] in self?.toggleMute() },
            panelTool("Beats", "metronome", .beats),
            actionTool("duplicate", "Duplicate", "plus.square.on.square") { [weak self] in self?.duplicateSelection() },
            actionTool("delete", "Delete", "trash") { [weak self] in self?.deleteSelection() },
        ]
    }
}
