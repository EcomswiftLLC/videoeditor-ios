import SwiftUI
import UIKit

/// The editor screen. iPhone portrait: preview, transport, timeline, tool bar, and a drawer for the open tool.
/// iPad and landscape: preview on the left, an inspector column on the right, the timeline across the bottom.
struct EditorView: View {
    @StateObject private var model: EditorModel
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.scenePhase) private var scenePhase
    let onClose: () -> Void

    init(project: Project, library: ProjectLibrary, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: EditorModel(project: project, library: library))
        self.onClose = onClose
    }

    #if DEBUG
    init(project: Project, library: ProjectLibrary, setup: EditorSetup, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: EditorModel(project: project, library: library, setup: setup))
        self.onClose = onClose
    }
    #endif

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height || (hSize == .regular && geo.size.width >= 700)
            Group {
                if wide {
                    EditorWideLayout(model: model, size: geo.size, close: close)
                } else {
                    EditorCompactLayout(model: model, size: geo.size, close: close)
                }
            }
        }
        .background(MT.Palette.ink.ignoresSafeArea())
        .overlay(alignment: .top) {
            SaveErrorBanner(library: model.library)
                .padding(.top, 58)
                .padding(.horizontal, MT.Space.m)
        }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            QAStateProbe(model: model, playback: model.playback, recorder: model.recorder)
        }
        #endif
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.showExport) {
            ExportView(project: model.project, store: model.store, missingMedia: model.playback.missingMedia)
                .exportSheetSizing()
        }
        .onChangeCompat(of: scenePhase) { _, phase in
            if phase == .background {
                model.playback.pause()
                model.library.flushPendingSaves()
            }
        }
    }

    private func close() {
        model.close()
        onClose()
    }
}

/// Shows the library's last save error (plain message) with a retry; disappears after a successful save.
private struct SaveErrorBanner: View {
    @ObservedObject var library: ProjectLibrary

    var body: some View {
        if let message = library.lastSaveError {
            HStack(alignment: .top, spacing: MT.Space.s) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(MT.Palette.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your latest changes are not saved yet")
                        .font(MT.Font.headline)
                        .foregroundStyle(MT.Palette.pearl)
                    Text(message)
                        .font(MT.Font.caption)
                        .foregroundStyle(MT.Palette.mist)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("Try again") { library.flushPendingSaves() }
                    .font(MT.Font.callout.weight(.semibold))
                    .foregroundStyle(MT.Palette.iris)
                    .frame(minHeight: 44)
            }
            .padding(12)
            .frame(maxWidth: 560)
            .mtGlass(radius: MT.Radius.control)
            .accessibilityElement(children: .contain)
            .onAppear {
                UIAccessibility.post(notification: .announcement, argument: "Your latest changes are not saved yet. \(message)")
            }
        }
    }
}

// MARK: - Layouts

private struct EditorCompactLayout: View {
    @ObservedObject var model: EditorModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let size: CGSize
    let close: () -> Void

    var body: some View {
        // The preview keeps at least about 42 % of the height; the drawer content scrolls. On a 4.7-inch iPhone the drawer
        // keeps 214 pt so a panel shows more than one row of choices.
        let drawerHeight = min(340, max(214, size.height * 0.58 - 236))
        VStack(spacing: 0) {
            EditorTopBar(model: model, close: close)
            PreviewStage(model: model, playback: model.playback)
                .frame(maxHeight: .infinity)
            TransportBar(model: model, playback: model.playback, wide: false)
            EditorTimeline(model: model, playback: model.playback, wide: false)
                .frame(height: model.panel == nil ? min(230, max(150, size.height * 0.26)) : 118)
            if let panel = model.panel {
                PanelDrawer(model: model, panel: panel)
                    .frame(height: drawerHeight)
                    .transition(.move(edge: .bottom))
            } else {
                ToolStrip(model: model)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.panel)
    }
}

private struct EditorWideLayout: View {
    @ObservedObject var model: EditorModel
    let size: CGSize
    let close: () -> Void

    var body: some View {
        let inspector = min(MT.Layout.editorInspector, size.width * 0.38)
        // iPhone landscape: one combined bar, so the preview keeps most of the height.
        let short = size.height < 520
        VStack(spacing: 0) {
            if short {
                ShortEditorBar(model: model, playback: model.playback, close: close)
            } else {
                EditorTopBar(model: model, close: close)
            }
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    PreviewStage(model: model, playback: model.playback)
                    if !short {
                        TransportBar(model: model, playback: model.playback, wide: true)
                    }
                }
                Rectangle().fill(MT.Palette.line).frame(width: 1)
                InspectorColumn(model: model, compact: short)
                    .frame(width: inspector)
            }
            .frame(maxHeight: .infinity)
            Rectangle().fill(MT.Palette.line).frame(height: 1)
            EditorTimeline(model: model, playback: model.playback, wide: !short, large: !short && size.width >= 900 && size.height >= 700)
                .frame(height: short ? max(118, size.height * 0.3) : min(300, max(132, size.height * 0.32)))
        }
    }
}

// MARK: - Bars

private struct EditorTopBar: View {
    @ObservedObject var model: EditorModel
    let close: () -> Void

    var body: some View {
        HStack(spacing: MT.Space.s) {
            MTIconButton(symbol: "xmark", label: "Close", disabled: model.isWorking, action: close)
                .accessibilityHint(Text("Saves the project and returns to your projects."))
                .hoverEffect(.highlight)
            Spacer(minLength: MT.Space.s)
            Text(model.project.name)
                .font(MT.Font.headline)
                .foregroundStyle(MT.Palette.pearl)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: MT.Space.s)
            MTIconButton(symbol: "arrow.uturn.backward", label: "Undo", disabled: !model.canUndo) { model.undo() }
                .editorShortcut(EditorShortcut.undo, model)
                .accessibilityHint(Text(model.undoLabel ?? ""))
                .hoverEffect(.highlight)
            MTIconButton(symbol: "arrow.uturn.forward", label: "Redo", disabled: !model.canRedo) { model.redo() }
                .editorShortcut(EditorShortcut.redo, model)
                .accessibilityHint(Text(model.redoLabel ?? ""))
                .hoverEffect(.highlight)
            Button {
                model.playback.pause()
                model.showExport = true
            } label: {
                ExportPillLabel()
            }
            .buttonStyle(.plain)
            .editorShortcut(EditorShortcut.export, model)
            .disabled(!model.canExport)
            .opacity(model.canExport ? 1 : 0.4)
            .hoverEffect(.lift)
            .layoutPriority(1)
            .accessibilityLabel(Text("Export"))
        }
        .padding(.horizontal, MT.Space.m)
        .padding(.vertical, 6)
    }
}

private struct TransportBar: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var playback: PlaybackController
    let wide: Bool

    var body: some View {
        Group {
            if wide {
                // One row with no overlap: the narrow preview column of an iPad mini in portrait used to draw the
                // time over the frame-step button. The zoom buttons go first when the row is short (pinch still zooms).
                ViewThatFits(in: .horizontal) {
                    wideRow(zoom: true)
                    wideRow(zoom: false)
                }
            } else {
                // Play stays centred; the time gets the left half only, so on a 4.7" iPhone (or with large text) it
                // shrinks instead of running under the play button.
                HStack(spacing: MT.Space.s) {
                    timeReadout
                        .frame(maxWidth: .infinity, alignment: .leading)
                    playButton
                    keyframeButton
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, MT.Space.m)
        .padding(.vertical, 6)
    }

    private func wideRow(zoom: Bool) -> some View {
        HStack(spacing: MT.Space.s) {
            timeReadout
                .fixedSize()
            Spacer(minLength: MT.Space.s)
            MTIconButton(symbol: "backward.frame.fill", label: "Previous frame") { playback.step(by: -1) }
                .editorShortcut(EditorShortcut.previousFrame, model)
                .hoverEffect(.highlight)
            playButton
            MTIconButton(symbol: "forward.frame.fill", label: "Next frame") { playback.step(by: 1) }
                .editorShortcut(EditorShortcut.nextFrame, model)
                .hoverEffect(.highlight)
            Spacer(minLength: MT.Space.s)
            if zoom {
                MTIconButton(symbol: "minus.magnifyingglass", label: "Zoom out timeline") {
                    model.setZoom(model.pointsPerSecond / 1.5)
                }
                MTIconButton(symbol: "plus.magnifyingglass", label: "Zoom in timeline") {
                    model.setZoom(model.pointsPerSecond * 1.5)
                }
            }
            keyframeButton
        }
    }

    private var timeReadout: some View {
        Text("\(TimeMath.format(playback.currentTime)) / \(TimeMath.format(playback.duration))")
            .font(MT.Font.readout)
            .foregroundStyle(MT.Palette.pearl)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityLabel(Text("Time"))
            .accessibilityValue(Text("\(TimeMath.spoken(playback.currentTime)) of \(TimeMath.spoken(playback.duration))"))
    }

    private var playButton: some View {
        Button {
            playback.toggle()
        } label: {
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(MT.Palette.ink)
                .frame(width: 50, height: 50)
                .background(MT.Palette.pearl, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .editorShortcut(EditorShortcut.playPause, model)
        .hoverEffect(.lift)
        .accessibilityLabel(Text(playback.isPlaying ? "Pause" : "Play"))
    }

    private var keyframeButton: some View { KeyframeButton(model: model, playback: model.playback) }
}

/// The Export pill. It never wraps ("Ex-port" on a 4.7" iPhone); the project name gives up the room instead, and with
/// the largest accessibility text sizes on a narrow screen it becomes an icon (still read as "Export").
private struct ExportPillLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var hSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize && hSize == .compact {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
            } else {
                Text("Export")
                    .font(MT.Font.headline)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
            }
        }
        .foregroundStyle(MT.Palette.onIris)
        .background(MT.Palette.iris, in: Capsule())
        .contentShape(Capsule())
    }
}

/// Adds or removes a keyframe for the selected item at the playhead.
private struct KeyframeButton: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var playback: PlaybackController

    var body: some View {
        let available = model.selectedPlacement != nil && model.localTime != nil
        let on = model.keyframeAtPlayhead
        return Button {
            model.toggleKeyframe()
        } label: {
            Image(systemName: on ? "diamond.fill" : "diamond")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(on ? MT.Palette.champagne : MT.Palette.pearl)
                .frame(width: 44, height: 44)
                .background(MT.Palette.deep.opacity(0.7), in: Circle())
                .overlay(Circle().strokeBorder(on ? MT.Palette.champagne.opacity(0.6) : MT.Palette.line, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .opacity(available ? 1 : 0.35)
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(on ? "Remove keyframe" : "Add keyframe"))
        .accessibilityHint(Text(available ? "At the playhead, for the selected item." : "Select a clip or overlay under the playhead first."))
    }
}

/// Close, time, play, keyframe, undo, redo and Export in one row (iPhone landscape).
private struct ShortEditorBar: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var playback: PlaybackController
    let close: () -> Void

    var body: some View {
        HStack(spacing: MT.Space.s) {
            MTIconButton(symbol: "xmark", label: "Close", disabled: model.isWorking, action: close)
                .accessibilityHint(Text("Saves the project and returns to your projects."))
            Text("\(TimeMath.format(playback.currentTime)) / \(TimeMath.format(playback.duration))")
                .font(MT.Font.readout)
                .foregroundStyle(MT.Palette.pearl)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityLabel(Text("Time"))
                .accessibilityValue(Text("\(TimeMath.spoken(playback.currentTime)) of \(TimeMath.spoken(playback.duration))"))
            Spacer(minLength: MT.Space.s)
            MTIconButton(symbol: "backward.frame.fill", label: "Previous frame") { playback.step(by: -1) }
                .editorShortcut(EditorShortcut.previousFrame, model)
            Button {
                playback.toggle()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(MT.Palette.ink)
                    .frame(width: 44, height: 44)
                    .background(MT.Palette.pearl, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .editorShortcut(EditorShortcut.playPause, model)
            .accessibilityLabel(Text(playback.isPlaying ? "Pause" : "Play"))
            MTIconButton(symbol: "forward.frame.fill", label: "Next frame") { playback.step(by: 1) }
                .editorShortcut(EditorShortcut.nextFrame, model)
            Spacer(minLength: MT.Space.s)
            KeyframeButton(model: model, playback: model.playback)
            MTIconButton(symbol: "arrow.uturn.backward", label: "Undo", disabled: !model.canUndo) { model.undo() }
                .editorShortcut(EditorShortcut.undo, model)
                .accessibilityHint(Text(model.undoLabel ?? ""))
            MTIconButton(symbol: "arrow.uturn.forward", label: "Redo", disabled: !model.canRedo) { model.redo() }
                .editorShortcut(EditorShortcut.redo, model)
                .accessibilityHint(Text(model.redoLabel ?? ""))
            Button {
                playback.pause()
                model.showExport = true
            } label: {
                ExportPillLabel()
            }
            .buttonStyle(.plain)
            .editorShortcut(EditorShortcut.export, model)
            .disabled(!model.canExport)
            .opacity(model.canExport ? 1 : 0.4)
            .accessibilityLabel(Text("Export"))
        }
        .padding(.horizontal, MT.Space.m)
        .padding(.vertical, 4)
    }
}

/// Horizontal tool bar (iPhone portrait).
private struct ToolStrip: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        HStack(spacing: 0) {
            if let sel = model.selection {
                Button {
                    model.selection = nil
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "chevron.backward").font(.system(size: 17, weight: .semibold)).frame(height: 24)
                        Text("Back").font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(MT.Palette.mist)
                    .frame(width: 56, height: 58)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Deselect \(model.describe(sel))"))
                Rectangle().fill(MT.Palette.line).frame(width: 1, height: 36)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(model.tools) { tool in
                        ToolButton(tool: tool)
                            .editorShortcut(EditorShortcut.forTool(tool.id), model)
                    }
                }
                .padding(.horizontal, MT.Space.s)
            }
        }
        .padding(.vertical, 6)
        .background(MT.Palette.ink)
        .overlay(alignment: .top) { MTHairline() }
    }
}

struct ToolButton: View {
    let tool: EditorTool
    /// Inspector tiles (iPad and landscape): bigger icon on a raised tile.
    var large: Bool = false
    /// Height of an inspector tile (lower in iPhone landscape).
    var tileHeight: CGFloat = 80

    var body: some View {
        Button(action: tool.action) {
            VStack(spacing: large && tileHeight >= 80 ? 8 : 5) {
                Image(systemName: tool.symbol)
                    .font(.system(size: large && tileHeight >= 80 ? 23 : 19, weight: .regular))
                    .frame(height: large && tileHeight >= 80 ? 28 : 24)
                Text(tool.title)
                    .font((large ? Font.caption : Font.caption2).weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(tool.active ? MT.Palette.iris : MT.Palette.pearl)
            .frame(maxWidth: large ? .infinity : 70)
            .frame(width: large ? nil : 70, height: large ? tileHeight : 58)
            .background(tool.active ? MT.Palette.iris.opacity(0.14) : (large ? MT.Palette.raised.opacity(0.7) : Color.clear),
                        in: RoundedRectangle(cornerRadius: large ? 14 : 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!tool.enabled)
        .opacity(tool.enabled ? 1 : 0.35)
        .hoverEffect(.highlight)
        .accessibilityLabel(Text(tool.title))
        .accessibilityAddTraits(tool.active ? .isSelected : [])
    }
}

// MARK: - Panels host

private struct PanelHeader: View {
    let title: String
    let done: () -> Void

    var body: some View {
        HStack {
            Text(title).mtTitle(18).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: done) {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(MT.Palette.onIris)
                    .frame(width: 36, height: 36)
                    .background(MT.Palette.iris, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityLabel(Text("Done"))
        }
        .padding(.leading, MT.Space.m)
        .padding(.trailing, MT.Space.s)
        .padding(.top, 6)
    }
}

private struct PanelDrawer: View {
    @ObservedObject var model: EditorModel
    let panel: ToolPanel

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(MT.Palette.lineStrong).frame(width: 36, height: 4).padding(.top, 6).accessibilityHidden(true)
            PanelHeader(title: panel.title) { model.closePanel() }
            ToolPanelHost(model: model, panel: panel)
        }
        .background(
            UnevenRoundedRectangle(topLeadingRadius: MT.Radius.panel, topTrailingRadius: MT.Radius.panel, style: .continuous)
                .fill(MT.Palette.deep)
                .ignoresSafeArea(edges: .bottom)
        )
    }
}

private struct InspectorColumn: View {
    @ObservedObject var model: EditorModel
    /// iPhone landscape: the column is short, so the tiles are lower and the hint line is left out (twice as many
    /// tools fit without scrolling).
    var compact: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            if let panel = model.panel {
                PanelHeader(title: panel.title) { model.closePanel() }
                ToolPanelHost(model: model, panel: panel)
            } else {
                toolGrid
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(MT.Palette.deep)
    }

    private var toolGrid: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.selection.map { model.describe($0) } ?? "Tools")
                        .mtTitle(18)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    if !compact {
                        Text(model.selection == nil ? "Select something on the timeline to edit it." : "Choose a tool.")
                            .font(MT.Font.caption)
                            .foregroundStyle(MT.Palette.mist)
                    }
                }
                Spacer()
                if let sel = model.selection {
                    Button("Deselect") { model.selection = nil }
                        .font(MT.Font.callout.weight(.semibold))
                        .foregroundStyle(MT.Palette.iris)
                        .frame(minHeight: 44)
                        .accessibilityLabel(Text("Deselect \(model.describe(sel))"))
                }
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.top, MT.Space.s)
            ScrollView {
                // Not lazy: a tile below the fold still has to answer its keyboard shortcut (Delete, Duplicate).
                let tools = model.tools
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(Array(stride(from: 0, to: tools.count, by: 3)), id: \.self) { start in
                        GridRow {
                            ForEach(start..<start + 3, id: \.self) { index in
                                if index < tools.count {
                                    ToolButton(tool: tools[index], large: true, tileHeight: compact ? 60 : 80)
                                        .editorShortcut(EditorShortcut.forTool(tools[index].id), model)
                                        .id(tools[index].id)
                                } else {
                                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                                }
                            }
                        }
                    }
                }
                .padding(MT.Space.s)
            }
        }
    }
}

/// Keyboard shortcuts sit on the visible control that does the same thing. They are off while text is being typed and
/// while the export sheet is up.
private enum EditorShortcut {
    static let playPause = KeyboardShortcut(.space, modifiers: [])
    static let undo = KeyboardShortcut("z", modifiers: .command)
    static let redo = KeyboardShortcut("z", modifiers: [.command, .shift])
    static let previousFrame = KeyboardShortcut(.leftArrow, modifiers: [])
    static let nextFrame = KeyboardShortcut(.rightArrow, modifiers: [])
    static let export = KeyboardShortcut("e", modifiers: .command)

    static func forTool(_ id: String) -> KeyboardShortcut? {
        switch id {
        case "split": return KeyboardShortcut("b", modifiers: .command)
        case "duplicate": return KeyboardShortcut("d", modifiers: .command)
        case "delete": return KeyboardShortcut(.delete, modifiers: [])
        default: return nil
        }
    }
}

private extension View {
    @MainActor func editorShortcut(_ shortcut: KeyboardShortcut?, _ model: EditorModel) -> some View {
        keyboardShortcut(model.isEditingText || model.showExport ? nil : shortcut)
    }
}

extension View {
    /// iPad: a page-sized sheet, so every export setting and the Export button fit without scrolling (the default form
    /// sheet left Format below the fold on a 13-inch iPad). iPhone sheets are unchanged.
    @ViewBuilder func exportSheetSizing() -> some View {
        if #available(iOS 18.0, *) {
            presentationSizing(.page)
        } else {
            self
        }
    }
}
