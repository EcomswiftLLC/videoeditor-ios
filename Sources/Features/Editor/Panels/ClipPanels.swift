import SwiftUI
import UniformTypeIdentifiers
import CoreImage

// MARK: - Speed

struct SpeedPanel: View {
    @ObservedObject var model: EditorModel

    private var clip: Clip? { model.selectedClip }

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.l) {
            if let clip {
                PanelSection(title: "Constant speed") {
                    ValueSlider(title: "Speed", value: rateBinding, range: -2...2,
                                format: { String(format: "%.2g×", pow(2, $0)) }, onEnd: model.endContinuousEdit)
                    HStack(spacing: MT.Space.s) {
                        ForEach([0.5, 1.0, 2.0, 3.0], id: \.self) { r in
                            MTChip(title: String(format: "%.2g×", r), selected: clip.speed.curve == nil && abs(clip.speed.rate - r) < 0.01) {
                                model.editClip("Speed") { $0.setSpeed(rate: r) }
                            }
                        }
                    }
                }
                PanelSection(title: "Speed curves") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                        ForEach(SpeedCurve.presets) { curve in
                            CurveTile(curve: curve, selected: clip.speed.curve?.id == curve.id) {
                                model.editClip("Speed curve") { c in
                                    if c.speed.curve?.id == curve.id {
                                        c.setSpeed(rate: 1)
                                    } else {
                                        c.setSpeed(rate: 1, curve: curve)
                                    }
                                }
                            }
                        }
                    }
                    PanelNote(text: "A curve speeds up and slows down within the clip. Splitting or trimming turns it into one average speed.")
                }
                PanelToggle(title: "Keep voice pitch", isOn: Binding(get: { clip.speed.preservesPitch },
                                                                    set: { v in model.editClip("Keep pitch") { $0.speed.preservesPitch = v } }))
                PanelNote(text: "Clip length now \(TimeMath.spoken(clip.timelineDuration)).")
            }
        }
    }

    private var rateBinding: Binding<Double> {
        Binding(get: { log2(max(SpeedSetting.minRate, clip?.speed.rate ?? 1)) },
                set: { v in
                    let rate = (pow(2, v) * 20).rounded() / 20
                    model.editClip("Speed", coalesce: "speed") { $0.setSpeed(rate: rate) }
                })
    }
}

private struct CurveTile: View {
    let curve: SpeedCurve
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Canvas { ctx, size in
                    var path = Path()
                    let n = curve.rates.count
                    for (i, r) in curve.rates.enumerated() {
                        let x = size.width * CGFloat(i) / CGFloat(max(1, n - 1))
                        let y = size.height * (1 - CGFloat((log2(r) + 2) / 4))
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    ctx.stroke(path, with: .color(selected ? MT.Palette.onIris : MT.Palette.champagne), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                .frame(height: 26)
                Text(curve.title).font(MT.Font.caption).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? MT.Palette.onIris : MT.Palette.pearl)
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 70)
            .background(selected ? MT.Palette.iris : MT.Palette.raised, in: RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(curve.title) speed curve"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Volume and fades

struct VolumePanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            if let a = model.selectedAudio {
                ValueSlider(title: "Volume", value: Binding(get: { min(1, a.volume) }, set: { v in model.editAudio("Volume", coalesce: "volume") { $0.volume = v } }),
                            range: 0...1, onEnd: model.endContinuousEdit)
                PanelToggle(title: "Mute", isOn: Binding(get: { a.muted }, set: { v in model.editAudio(v ? "Mute" : "Unmute") { $0.muted = v } }))
                fades(duration: a.duration, fadeIn: a.fadeIn, fadeOut: a.fadeOut,
                      setIn: { v in model.editAudio("Fade in", coalesce: "fadein") { $0.fadeIn = v } },
                      setOut: { v in model.editAudio("Fade out", coalesce: "fadeout") { $0.fadeOut = v } })
            } else if let c = model.selectedClip {
                ValueSlider(title: "Volume", value: Binding(get: { min(1, c.audio.volume) }, set: { v in model.editClip("Volume", coalesce: "volume") { $0.audio.volume = v } }),
                            range: 0...1, onEnd: model.endContinuousEdit)
                PanelToggle(title: "Mute", isOn: Binding(get: { c.audio.muted }, set: { v in model.editClip(v ? "Mute" : "Unmute") { $0.audio.muted = v } }))
                fades(duration: c.timelineDuration, fadeIn: c.audio.fadeIn, fadeOut: c.audio.fadeOut,
                      setIn: { v in model.editClip("Fade in", coalesce: "fadein") { $0.audio.fadeIn = v } },
                      setOut: { v in model.editClip("Fade out", coalesce: "fadeout") { $0.audio.fadeOut = v } })
            }
        }
    }

    @ViewBuilder
    private func fades(duration: Double, fadeIn: Double, fadeOut: Double, setIn: @escaping (Double) -> Void, setOut: @escaping (Double) -> Void) -> some View {
        let maxFade = max(0.1, min(5, duration / 2))
        ValueSlider(title: "Fade in", value: Binding(get: { min(fadeIn, maxFade) }, set: { setIn(($0 * 10).rounded() / 10) }),
                    range: 0...maxFade, format: ValueSlider.seconds, onEnd: model.endContinuousEdit)
        ValueSlider(title: "Fade out", value: Binding(get: { min(fadeOut, maxFade) }, set: { setOut(($0 * 10).rounded() / 10) }),
                    range: 0...maxFade, format: ValueSlider.seconds, onEnd: model.endContinuousEdit)
    }
}

// MARK: - Reverse

struct ReversePanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            if let c = model.selectedClip {
                PanelNote(text: c.reversedMediaID == nil
                          ? "Montara makes a reversed copy of the clip's video and sound on this device. Long clips take a little while."
                          : "The reversed copy is ready, so switching direction is instant.")
                Button {
                    model.reverseSelectedClip()
                } label: {
                    Label(c.reversed ? "Play forwards" : "Reverse clip", systemImage: c.reversed ? "play.fill" : "backward.fill")
                }
                .buttonStyle(.mtPrimaryWide)
                .disabled(model.busy != nil)
            }
        }
    }
}

// MARK: - Adjust

struct AdjustPanel: View {
    @ObservedObject var model: EditorModel

    private struct Row {
        let title: String
        let key: WritableKeyPath<Adjustments, Double>
        let range: ClosedRange<Double>
    }

    private let rows: [Row] = [
        Row(title: "Exposure", key: \.exposure, range: -2...2),
        Row(title: "Contrast", key: \.contrast, range: -1...1),
        Row(title: "Saturation", key: \.saturation, range: -1...1),
        Row(title: "Temperature", key: \.temperature, range: -1...1),
        Row(title: "Tint", key: \.tint, range: -1...1),
        Row(title: "Highlights", key: \.highlights, range: -1...1),
        Row(title: "Shadows", key: \.shadows, range: -1...1),
        Row(title: "Vignette", key: \.vignette, range: 0...1),
        Row(title: "Sharpness", key: \.sharpness, range: 0...1),
        Row(title: "Fade", key: \.fade, range: 0...1),
        Row(title: "Grain", key: \.grain, range: 0...1),
    ]

    private static func stops(_ v: Double) -> String { String(format: "%+.1f", v) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let c = model.selectedClip {
                ForEach(rows, id: \.title) { row in
                    ValueSlider(title: row.title,
                                value: Binding(get: { c.visual.adjustments[keyPath: row.key] },
                                               set: { v in model.editClip(row.title, coalesce: "adjust-\(row.title)") { $0.visual.adjustments[keyPath: row.key] = v } }),
                                range: row.range,
                                format: row.title == "Exposure" ? Self.stops : ValueSlider.signedPercent,
                                onEnd: model.endContinuousEdit)
                }
                PanelActionButton(title: "Reset adjustments", symbol: "arrow.counterclockwise", enabled: !c.visual.adjustments.isNeutral) {
                    model.editClip("Reset adjustments") { $0.visual.adjustments = Adjustments() }
                }
                .padding(.top, MT.Space.s)
            }
        }
    }
}

// MARK: - Looks

/// Looks for the selected clip, or for every clip when nothing is selected. Tiles show the clip's own frame.
struct LooksPanel: View {
    @ObservedObject var model: EditorModel
    let allClips: Bool

    @State private var previews: [String: CGImage] = [:]

    private var clip: Clip? { allClips ? model.project.mainTrack.first : model.selectedClip }
    private var currentLook: String? { allClips ? model.project.mainTrack.first?.visual.lookID : model.selectedClip?.visual.lookID }

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            if allClips {
                PanelNote(text: "Applies the look to every clip on the main track. Select a clip to give it its own look.")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                lookTile(id: nil, title: "None")
                ForEach(Look.all) { look in
                    lookTile(id: look.id, title: look.title)
                }
            }
            if !allClips, let c = model.selectedClip, c.visual.lookID != nil {
                ValueSlider(title: "Intensity",
                            value: Binding(get: { c.visual.lookIntensity }, set: { v in model.editClip("Look intensity", coalesce: "look") { $0.visual.lookIntensity = v } }),
                            range: 0...1, onEnd: model.endContinuousEdit)
            }
        }
        .task(id: clip?.mediaID) { await loadPreviews() }
    }

    private func lookTile(id: String?, title: String) -> some View {
        let selected = currentLook == id
        return Button {
            if allClips {
                model.applyLookToAll(id)
            } else {
                model.editClip("Look") { c in
                    c.visual.lookID = id
                    c.visual.lookIntensity = 1
                }
            }
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    MT.Palette.raised
                    if let image = previews[id ?? "none"] {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    }
                }
                .frame(height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? MT.Palette.iris : .clear, lineWidth: 2))
                Text(title).font(MT.Font.caption).foregroundStyle(selected ? MT.Palette.iris : MT.Palette.pearl).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(id == nil ? "No look" : "\(title) look"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func loadPreviews() async {
        guard let clip, let asset = model.project.asset(clip.mediaID) else { return }
        let url = model.store.mediaURL(for: asset, in: model.project.id)
        let time = clip.sourceStart + min(0.5, clip.sourceDuration / 2)
        guard let base = await ThumbnailCache.shared.thumbnail(for: url, isPhoto: clip.isPhoto, time: time, height: 180) else { return }
        let rendered = await Task.detached(priority: .userInitiated) { () -> [String: CGImage] in
            var out: [String: CGImage] = [:]
            let input = CIImage(cgImage: base)
            let renderer = FrameRenderer.shared
            if let none = renderer.context.createCGImage(input, from: input.extent) { out["none"] = none }
            for look in Look.all {
                var visual = VisualSettings()
                visual.lookID = look.id
                let output = renderer.applyColor(input, visual: visual, lutURL: nil, time: 0, preview: true).cropped(to: input.extent)
                if let cg = renderer.context.createCGImage(output, from: input.extent) { out[look.id] = cg }
            }
            return out
        }.value
        previews = rendered
    }
}

// MARK: - LUT

struct LUTPanel: View {
    @ObservedObject var model: EditorModel
    @State private var showImporter = false
    @State private var importing = false

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            PanelNote(text: "Import a colour lookup table (.cube) from Files. It is copied into this project.")
            Button {
                showImporter = true
            } label: {
                if importing {
                    HStack(spacing: MT.Space.s) {
                        ProgressView().tint(MT.Palette.pearl)
                        Text("Importing the LUT")
                    }
                } else {
                    Label("Import .cube file", systemImage: "square.and.arrow.down")
                }
            }
            .buttonStyle(.mtSecondaryWide)
            .disabled(importing)
            if let c = model.selectedClip {
                if !model.project.luts.isEmpty {
                    MTChipFlow {
                        MTChip(title: "None", selected: c.visual.lutID == nil) { model.editClip("LUT") { $0.visual.lutID = nil } }
                        ForEach(model.project.luts) { lut in
                            MTChip(title: lut.displayName, selected: c.visual.lutID == lut.id) {
                                model.editClip("LUT") { $0.visual.lutID = lut.id; $0.visual.lutIntensity = 1 }
                            }
                        }
                    }
                }
                if c.visual.lutID != nil {
                    ValueSlider(title: "Intensity",
                                value: Binding(get: { c.visual.lutIntensity }, set: { v in model.editClip("LUT intensity", coalesce: "lut") { $0.visual.lutIntensity = v } }),
                                range: 0...1, onEnd: model.endContinuousEdit)
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data, .data], allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            importLUT(url)
        }
    }

    private func importLUT(_ url: URL) {
        importing = true
        let projectID = model.project.id, store = model.store
        Task {
            defer { importing = false }
            do {
                // Parsing and copying run off the main thread.
                let lut = try await LUTLoader.importLUTAsync(from: url, into: projectID, store: store)
                let hasClip = model.selectedClip != nil
                model.edit("Import LUT") { p in
                    p.luts.append(lut)
                    return true
                }
                if hasClip { model.editClip("LUT") { $0.visual.lutID = lut.id; $0.visual.lutIntensity = 1 } }
            } catch {
                model.show(MTEngineError.describe(error))
            }
        }
    }
}

// MARK: - Chroma key

struct ChromaPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            if let c = model.selectedClip {
                PanelToggle(title: "Remove a background colour", isOn: Binding(get: { c.visual.chromaKey != nil },
                                                                               set: { v in model.editClip("Chroma key") { $0.visual.chromaKey = v ? ChromaKey() : nil } }))
                if let key = c.visual.chromaKey {
                    PanelSection(title: "Key colour") {
                        HStack(spacing: MT.Space.s) {
                            MTChip(title: "Green", selected: key.color.sameColour(.chromaGreen)) { updateKey { $0.color = .chromaGreen } }
                            MTChip(title: "Blue", selected: key.color.sameColour(.chromaBlue)) { updateKey { $0.color = .chromaBlue } }
                            ColorPicker("Custom key colour", selection: Binding(get: { key.color.color }, set: { v in updateKey { $0.color = RGBA(v) } }), supportsOpacity: false)
                                .labelsHidden()
                                .frame(width: 44, height: 44)
                        }
                    }
                    ValueSlider(title: "Strength", value: binding(key, \.threshold, "Key strength"), range: 0...1, onEnd: model.endContinuousEdit)
                    ValueSlider(title: "Edge softness", value: binding(key, \.smoothness, "Edge softness"), range: 0...1, onEnd: model.endContinuousEdit)
                    ValueSlider(title: "Spill removal", value: binding(key, \.spill, "Spill removal"), range: 0...1, onEnd: model.endContinuousEdit)
                    PanelNote(text: "Works best on evenly lit green or blue backgrounds. Put the keyed clip over another clip as an overlay.")
                }
            }
        }
    }

    private func updateKey(_ change: (inout ChromaKey) -> Void) {
        model.editClip("Key colour") { c in
            if var k = c.visual.chromaKey {
                change(&k)
                c.visual.chromaKey = k
            }
        }
    }

    private func binding(_ key: ChromaKey, _ path: WritableKeyPath<ChromaKey, Double>, _ label: String) -> Binding<Double> {
        Binding(get: { key[keyPath: path] },
                set: { v in
                    model.editClip(label, coalesce: label) { c in
                        if var k = c.visual.chromaKey {
                            k[keyPath: path] = v
                            c.visual.chromaKey = k
                        }
                    }
                })
    }
}

// MARK: - Transition

struct TransitionPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            if let index = model.selectedMainIndex, index > 0 {
                let clip = model.project.mainTrack[index]
                PanelNote(text: "Between clip \(index) and clip \(index + 1).")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                    PanelTile(title: "None", symbol: "minus", selected: clip.transitionIn == nil) {
                        model.setTransition(nil, clipID: clip.id)
                    }
                    ForEach(TransitionKind.allCases) { kind in
                        PanelTile(title: kind.title, symbol: kind.symbol, selected: clip.transitionIn?.kind == kind) {
                            model.setTransition(kind, clipID: clip.id)
                        }
                    }
                }
                if let t = clip.transitionIn {
                    ValueSlider(title: "Length",
                                value: Binding(get: { t.duration },
                                               set: { v in
                                                   model.edit("Transition length", coalesce: "transition-\(clip.id)") { p in
                                                       p.updateMain(clip.id) { $0.transitionIn?.duration = (v * 10).rounded() / 10 }
                                                   }
                                               }),
                                range: Transition.minDuration...Transition.maxDuration, format: ValueSlider.seconds, onEnd: model.endContinuousEdit)
                    PanelNote(text: "A transition uses at most half of each clip next to it.")
                    PanelActionButton(title: "Use this transition between every clip", symbol: "square.stack") {
                        model.applyTransitionToAll(from: clip.id)
                    }
                }
            } else {
                PanelNote(text: "Select the second clip or a later one to add a transition before it, or tap a square between two clips on the timeline.")
            }
        }
    }
}

// MARK: - Reorder

struct ReorderPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        List {
            Section {
                ForEach(Array(model.project.mainTrack.enumerated()), id: \.element.id) { index, clip in
                    ReorderRow(index: index, clip: clip, asset: model.project.asset(clip.mediaID), url: url(for: clip))
                        .listRowBackground(MT.Palette.raised)
                        .accessibilityAction(named: Text("Move earlier")) { model.moveMain(from: index, to: index - 1) }
                        .accessibilityAction(named: Text("Move later")) { model.moveMain(from: index, to: index + 1) }
                }
                .onMove { from, to in
                    guard let source = from.first else { return }
                    model.moveMain(from: source, to: to > source ? to - 1 : to)
                }
            } footer: {
                Text("Drag the handles to change the order of the clips.")
                    .font(MT.Font.caption)
                    .foregroundStyle(MT.Palette.mist)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
    }

    private func url(for clip: Clip) -> URL? {
        model.project.asset(clip.mediaID).map { model.store.mediaURL(for: $0, in: model.project.id) }
    }
}

private struct ReorderRow: View {
    let index: Int
    let clip: Clip
    let asset: MediaAsset?
    let url: URL?

    var body: some View {
        HStack(spacing: MT.Space.m) {
            if let url {
                Filmstrip(url: url, isPhoto: clip.isPhoto, times: [clip.sourceStart + min(0.3, clip.sourceDuration / 2)], thumbWidth: 64, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Clip \(index + 1)").font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                Text(TimeMath.format(clip.timelineDuration)).font(MT.Font.caption.monospacedDigit()).foregroundStyle(MT.Palette.mist)
            }
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Clip \(index + 1), \(TimeMath.spoken(clip.timelineDuration))"))
    }
}
