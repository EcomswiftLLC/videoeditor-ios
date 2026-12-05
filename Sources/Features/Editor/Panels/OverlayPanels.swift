import SwiftUI

// MARK: - Animation (entrance / exit and keyframes)

struct AnimationPanel: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var playback: PlaybackController

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.l) {
            if let item = model.selectedOverlay {
                motionSection(item)
            }
            keyframeSection
        }
    }

    @ViewBuilder
    private func motionSection(_ item: OverlayItem) -> some View {
        let presets = MotionPreset.allCases.filter { !$0.textOnly || item.text != nil }
        PanelSection(title: "Entrance") {
            MTChipFlow {
                ForEach(presets) { m in
                    MTChip(title: m.title, selected: item.animationIn == m) { model.editOverlay("Entrance") { $0.animationIn = m } }
                }
            }
        }
        PanelSection(title: "Exit") {
            MTChipFlow {
                ForEach(presets.filter { !$0.textOnly }) { m in
                    MTChip(title: m.title, selected: item.animationOut == m) { model.editOverlay("Exit") { $0.animationOut = m } }
                }
            }
        }
        ValueSlider(title: "Animation length",
                    value: Binding(get: { item.animationDuration },
                                   set: { v in model.editOverlay("Animation length", coalesce: "animlen") { $0.animationDuration = (v * 10).rounded() / 10 } }),
                    range: 0.2...2, format: ValueSlider.seconds, onEnd: model.endContinuousEdit)
    }

    @ViewBuilder
    private var keyframeSection: some View {
        let placement = model.selectedPlacement
        let local = model.localTime
        let count = placement?.keyframes.count ?? 0
        PanelSection(title: count == 0 ? "Keyframes" : "Keyframes (\(count))") {
            if let placement, let local {
                let tr = placement.transform(at: local)
                PanelNote(text: count == 0
                          ? "Position, size, rotation and opacity. Add a keyframe, move the playhead, then change them to animate. Positions are percent of the frame, 50 % is the center."
                          : "Changes you make now set a keyframe at the playhead.")
                PanelActionButton(title: model.keyframeAtPlayhead ? "Remove keyframe at playhead" : "Add keyframe at playhead",
                                  symbol: model.keyframeAtPlayhead ? "diamond.fill" : "diamond") { model.toggleKeyframe() }
                ValueSlider(title: "Horizontal position", value: transformBinding(\.x, label: "Horizontal position", local: local, current: tr.x), range: -0.5...1.5,
                            format: { "\(Int(($0 * 100).rounded())) %" }, onEnd: model.endContinuousEdit)
                ValueSlider(title: "Vertical position", value: transformBinding(\.y, label: "Vertical position", local: local, current: tr.y), range: -0.5...1.5,
                            format: { "\(Int(($0 * 100).rounded())) %" }, onEnd: model.endContinuousEdit)
                ValueSlider(title: "Opacity", value: transformBinding(\.opacity, label: "Opacity", local: local, current: tr.opacity), range: 0...1,
                            onEnd: model.endContinuousEdit)
                ValueSlider(title: "Size", value: transformBinding(\.scale, label: "Size", local: local, current: tr.scale), range: 0.1...3,
                            onEnd: model.endContinuousEdit)
                ValueSlider(title: "Rotation", value: transformBinding(\.rotation, label: "Rotation", local: local, current: tr.rotation), range: -180...180,
                            format: { "\(Int($0.rounded()))°" }, onEnd: model.endContinuousEdit)
                if count >= 2 {
                    PanelSection(title: "Easing from this keyframe") {
                        MTChipFlow {
                            ForEach(Easing.allCases) { e in
                                MTChip(title: e.title, selected: currentEasing(placement, local) == e) { model.setEasingAtPlayhead(e) }
                            }
                        }
                    }
                }
                if count > 0 {
                    PanelActionButton(title: "Clear all keyframes", symbol: "trash", role: .destructive) { model.clearKeyframes() }
                }
            } else if model.selection != nil && model.selectedAudio == nil {
                PanelNote(text: "Move the playhead over the selected item to add keyframes.")
            } else {
                PanelNote(text: "Select a clip, text, sticker or overlay to animate it.")
            }
        }
    }

    private func currentEasing(_ p: Placement, _ local: Double) -> Easing? {
        p.keyframes.last(where: { $0.time <= local + TimeMath.epsilon })?.easing
    }

    private func transformBinding(_ key: WritableKeyPath<Transform2D, Double>, label: String, local: Double, current: Double) -> Binding<Double> {
        Binding(get: { current },
                set: { v in model.editPlacement(label, coalesce: label) { $0.edit(at: local) { $0[keyPath: key] = v } } })
    }
}

// MARK: - Opacity and blend

struct BlendPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.l) {
            if let item = model.selectedOverlay {
                let local = model.localTime ?? 0
                ValueSlider(title: "Opacity",
                            value: Binding(get: { item.placement.transform(at: local).opacity },
                                           set: { v in model.editPlacement("Opacity", coalesce: "opacity") { $0.edit(at: local) { $0.opacity = v } } }),
                            range: 0...1, onEnd: model.endContinuousEdit)
                PanelSection(title: "Blend mode") {
                    MTChipFlow {
                        ForEach(BlendMode.allCases) { mode in
                            MTChip(title: mode.title, selected: item.placement.blend == mode) {
                                model.editPlacement("Blend mode") { $0.blend = mode }
                            }
                        }
                    }
                }
                PanelSection(title: "Layer \(item.lane + 1)") {
                    HStack(spacing: MT.Space.s) {
                        PanelActionButton(title: "Bring forward", symbol: "square.2.layers.3d.top.filled") { model.moveLane(by: 1) }
                        PanelActionButton(title: "Send back", symbol: "square.2.layers.3d.bottom.filled", enabled: item.lane > 0) { model.moveLane(by: -1) }
                    }
                }
            }
        }
    }
}

// MARK: - Beats

struct BeatsPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            if let a = model.selectedAudio {
                PanelNote(text: a.beats.isEmpty
                          ? "Beat markers show on the timeline in champagne. Trims and moves snap to them."
                          : "\(a.timelineBeats.count) beat markers on this clip. Trims and moves snap to them.")
                PanelActionButton(title: "Add a beat at the playhead", symbol: "plus.circle") { model.addBeatAtPlayhead() }
                PanelActionButton(title: "Detect beats", symbol: symbolCompat("waveform.badge.magnifyingglass", else: "waveform.and.magnifyingglass")) { model.detectBeats() }
                PanelActionButton(title: "Clear beats", symbol: "trash", role: .destructive, enabled: !a.beats.isEmpty) {
                    model.editAudio("Clear beats") { $0.beats = [] }
                }
            }
        }
    }
}

// MARK: - Text

struct TextStylePanel: View {
    @ObservedObject var model: EditorModel
    @FocusState private var editing: Bool

    private var style: TextStyle { model.textPanelStyle }

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.l) {
            if let text = model.selectedOverlay?.text {
                TextField("Text", text: Binding(get: { text.text },
                                                set: { v in model.editText("Edit text", coalesce: "text") { $0.text = v } }),
                          axis: .vertical)
                    .lineLimit(1...4)
                    .font(MT.Font.body)
                    .foregroundStyle(MT.Palette.pearl)
                    .padding(12)
                    .background(MT.Palette.raised, in: RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
                    .focused($editing)
                    .accessibilityLabel(Text("Text"))
                if model.selectedOverlay?.isCaption == true {
                    PanelToggle(title: "Style applies to all captions", isOn: $model.applyStyleToAllCaptions)
                }
            } else {
                PanelNote(text: "These settings style every caption.")
            }
            stylesRow
            FontPicker(selected: style.fontID) { id in model.editTextStyle("Font") { $0.fontID = id } }
            ValueSlider(title: "Size", value: binding(\.size, "Text size"), range: 0.02...0.2,
                        format: { "\(Int(($0 * 1000).rounded()) / 10) %" }, onEnd: model.endContinuousEdit)
            PanelSection(title: "Color") {
                SwatchRow(selected: style.color, allowsOpacity: true, title: "Text color") { c in model.editTextStyle("Text color") { $0.color = c } }
            }
            alignmentRow
            backgroundSection
            PanelSection(title: "Outline") {
                ValueSlider(title: "Outline width", value: binding(\.strokeWidth, "Outline"), range: 0...12,
                            format: { String(format: "%.0f", $0) }, onEnd: model.endContinuousEdit)
                if style.strokeWidth > 0 {
                    SwatchRow(selected: style.strokeColor, title: "Outline color") { c in model.editTextStyle("Outline color") { $0.strokeColor = c } }
                }
            }
            PanelSection(title: "Spacing") {
                ValueSlider(title: "Letter spacing", value: binding(\.tracking, "Letter spacing"), range: -0.05...0.4,
                            format: { String(format: "%+.2f", $0) }, onEnd: model.endContinuousEdit)
                ValueSlider(title: "Line spacing", value: binding(\.lineSpacing, "Line spacing"), range: 0.8...2,
                            format: { String(format: "%.1f×", $0) }, onEnd: model.endContinuousEdit)
            }
            PanelToggle(title: "Shadow", isOn: Binding(get: { style.shadow }, set: { v in model.editTextStyle("Shadow") { $0.shadow = v } }))
            PanelToggle(title: "Capital letters", isOn: Binding(get: { style.uppercase }, set: { v in model.editTextStyle("Capital letters") { $0.uppercase = v } }))
        }
        .onChangeCompat(of: editing) { _, focused in model.isEditingText = focused }
        .onDisappear { model.isEditingText = false }
    }

    private func binding(_ key: WritableKeyPath<TextStyle, Double>, _ label: String) -> Binding<Double> {
        Binding(get: { style[keyPath: key] },
                set: { v in model.editTextStyle(label, coalesce: label) { $0[keyPath: key] = v } })
    }

    private var stylesRow: some View {
        PanelSection(title: "Styles") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: MT.Space.s) {
                    ForEach(TextPreset.all) { preset in
                        Button {
                            model.editTextStyle("Text style") { $0 = preset.style }
                        } label: {
                            TextPresetTile(preset: preset, selected: style == preset.style)
                                .frame(width: 132)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("\(preset.name) style"))
                    }
                }
            }
        }
    }

    private var alignmentRow: some View {
        PanelSection(title: "Alignment") {
            HStack(spacing: MT.Space.s) {
                alignButton(.leading, "text.alignleft", "Align left")
                alignButton(.center, "text.aligncenter", "Center")
                alignButton(.trailing, "text.alignright", "Align right")
            }
        }
    }

    private func alignButton(_ a: TextAlignmentOption, _ symbol: String, _ label: String) -> some View {
        MTIconButton(symbol: symbol, label: label, tint: style.alignment == a ? MT.Palette.iris : MT.Palette.pearl) {
            model.editTextStyle("Alignment") { $0.alignment = a }
        }
        .accessibilityAddTraits(style.alignment == a ? .isSelected : [])
    }

    private var backgroundSection: some View {
        PanelSection(title: "Background") {
            HStack(spacing: MT.Space.s) {
                ForEach(TextBackground.allCases, id: \.self) { b in
                    MTChip(title: b.title, selected: style.background == b) { model.editTextStyle("Text background") { $0.background = b } }
                }
            }
            if style.background != .none {
                SwatchRow(selected: style.backgroundColor, allowsOpacity: true, title: "Background color") { c in
                    model.editTextStyle("Background color") { $0.backgroundColor = c }
                }
            }
        }
    }
}

/// Every font Montara offers, each name drawn in its own font.
struct FontPicker: View {
    let selected: String
    let onPick: (String) -> Void

    var body: some View {
        PanelSection(title: "Font") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FontCatalog.all) { entry in
                        let isOn = entry.id == selected
                        Button {
                            onPick(entry.id)
                        } label: {
                            VStack(spacing: 2) {
                                Text("Aa").font(Font(FontCatalog.font(entry.id, size: 22) as CTFont))
                                Text(entry.displayName).font(MT.Font.caption).lineLimit(1)
                            }
                            .foregroundStyle(isOn ? MT.Palette.onIris : MT.Palette.pearl)
                            .frame(minWidth: 72, minHeight: 64)
                            .padding(.horizontal, 6)
                            .background(isOn ? MT.Palette.iris : MT.Palette.raised, in: RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("\(entry.displayName) font"))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
        }
    }
}
