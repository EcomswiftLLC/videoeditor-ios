import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// Media for the main track, or a picture-in-picture overlay, from Photos or Files.
struct AddMediaPanel: View {
    @ObservedObject var model: EditorModel
    let target: EditorModel.ImportTarget

    @State private var items: [PhotosPickerItem] = []
    @State private var showFiles = false

    private var isOverlay: Bool {
        if case .overlay = target { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            PanelNote(text: isOverlay
                      ? "The video or photo appears over your edit at the playhead. Drag it on the preview to place it, pinch to resize."
                      : "Clips go in at the playhead. Montara copies them into this project, so your originals stay untouched.")
            PhotosPicker(selection: $items, maxSelectionCount: isOverlay ? 1 : nil, matching: .any(of: [.videos, .images])) {
                Label("Choose from Photos", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(.mtPrimaryWide)
            Button {
                showFiles = true
            } label: {
                Label("Choose from Files", systemImage: "folder")
            }
            .buttonStyle(.mtSecondaryWide)
        }
        .onChange(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            model.importPicker(picked, to: target)
            items = []
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .image], allowsMultipleSelection: !isOverlay) { result in
            if case .success(let urls) = result { model.importFiles(urls, to: target) }
        }
    }
}

/// Music and sounds from Files, and voiceover recording.
struct AddAudioPanel: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var recorder: VoiceoverRecorder

    @State private var showFiles = false
    @State private var role: AudioRole = .music

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.l) {
            PanelSection(title: "From Files") {
                HStack(spacing: MT.Space.s) {
                    MTChip(title: "Music", systemImage: "music.note", selected: role == .music) { role = .music }
                    MTChip(title: "Sound effect", systemImage: "speaker.wave.2", selected: role == .sound) { role = .sound }
                }
                Button {
                    showFiles = true
                } label: {
                    Label(role == .music ? "Add music from Files" : "Add a sound from Files", systemImage: "folder")
                }
                .buttonStyle(.mtSecondaryWide)
                PanelNote(text: "Use audio you own or have the rights to. It is added at the playhead.")
            }
            PanelSection(title: "Voiceover") {
                voiceover
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.importFiles(urls, to: .audio(role)) }
        }
    }

    @ViewBuilder private var voiceover: some View {
        if let n = model.countdown {
            HStack {
                Text("Recording starts in \(n)").font(MT.Font.headline).foregroundStyle(MT.Palette.champagne)
                Spacer()
                Button("Cancel") { model.cancelCountdown() }.buttonStyle(.mtQuiet)
            }
        } else if recorder.isRecording {
            VStack(alignment: .leading, spacing: MT.Space.s) {
                HStack(spacing: MT.Space.s) {
                    Circle().fill(MT.Palette.record).frame(width: 10, height: 10).accessibilityHidden(true)
                    Text(TimeMath.format(recorder.elapsed)).font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
                        .accessibilityLabel(Text("Recorded \(TimeMath.spoken(recorder.elapsed))"))
                    LevelMeter(level: Double(recorder.level)).frame(height: 8)
                }
                Button {
                    model.stopVoiceover()
                } label: {
                    Label("Stop recording", systemImage: "stop.fill")
                }
                .buttonStyle(.mtPrimaryWide)
            }
        } else {
            VStack(alignment: .leading, spacing: MT.Space.s) {
                Button {
                    model.startVoiceover()
                } label: {
                    Label("Record voiceover", systemImage: "mic.fill")
                }
                .buttonStyle(.mtPrimaryWide)
                PanelNote(text: "Recording starts at the playhead after a 3-second countdown. The preview plays without sound while you speak. Recordings stay in this project on your device.")
            }
        }
    }
}

/// Original text styles to start from.
struct AddTextPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            PanelNote(text: "Pick a style. The text goes in at the playhead, then you can change the words and every detail.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: MT.Space.s)], spacing: MT.Space.s) {
                ForEach(TextPreset.all) { preset in
                    Button {
                        model.addText(preset)
                    } label: {
                        TextPresetTile(preset: preset)
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityLabel(Text("Add \(preset.name) text"))
                }
            }
        }
    }
}

struct TextPresetTile: View {
    let preset: TextPreset
    var selected: Bool = false

    var body: some View {
        let style = preset.style
        let shown = style.uppercase ? preset.name.uppercased() : preset.name
        VStack(spacing: 0) {
            Text(shown)
                .font(Font(FontCatalog.font(style.fontID, size: 17) as CTFont))
                .tracking(CGFloat(style.tracking) * 17)
                .foregroundStyle(style.color.color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(background(style))
                .shadow(color: style.shadow ? .black.opacity(0.6) : .clear, radius: 2, y: 1)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .padding(.horizontal, 6)
        .background(
            LinearGradient(colors: [Color(hex: 0x2B2E4A), Color(hex: 0x1A1C2E)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous)
            .strokeBorder(selected ? MT.Palette.iris : MT.Palette.line, lineWidth: selected ? 2 : 1))
    }

    @ViewBuilder private func background(_ style: TextStyle) -> some View {
        switch style.background {
        case .none: Color.clear
        case .box: RoundedRectangle(cornerRadius: 3).fill(style.backgroundColor.color)
        case .pill: Capsule().fill(style.backgroundColor.color)
        case .underline:
            VStack { Spacer(); Rectangle().fill(style.backgroundColor.color).frame(height: 3) }
        }
    }
}

/// Add a sticker, or change the selected one's shape and colours.
struct StickerPanel: View {
    @ObservedObject var model: EditorModel
    @State private var color: RGBA = RGBA(hex: 0xF4D9A8)
    @State private var secondary: RGBA = .white

    private var current: StickerContent? { model.selectedOverlay?.sticker }

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            if current == nil {
                PanelNote(text: "Shapes and stickers drawn by Montara. Tap one to add it at the playhead.")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)], spacing: 6) {
                ForEach(StickerShape.allCases) { shape in
                    let isOn = current?.shape == shape
                    Button {
                        if current != nil {
                            model.editOverlay("Sticker shape") { item in
                                if case .sticker(var s) = item.content { s.shape = shape; item.content = .sticker(s) }
                            }
                        } else {
                            model.addSticker(shape, color: color, secondary: secondary)
                        }
                    } label: {
                        StickerThumb(sticker: StickerContent(shape: shape, color: current?.color ?? color, secondaryColor: current?.secondaryColor ?? secondary), side: 36)
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(isOn ? MT.Palette.iris.opacity(0.2) : MT.Palette.raised,
                                        in: RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous)
                                .strokeBorder(isOn ? MT.Palette.iris : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(shape.title))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            PanelSection(title: "Main colour") {
                SwatchRow(selected: current?.color ?? color) { picked in
                    if current != nil {
                        model.editOverlay("Sticker colour") { item in
                            if case .sticker(var s) = item.content { s.color = picked; item.content = .sticker(s) }
                        }
                    } else {
                        color = picked
                    }
                }
            }
            PanelSection(title: "Second colour") {
                SwatchRow(selected: current?.secondaryColor ?? secondary, title: "Second colour") { picked in
                    if current != nil {
                        model.editOverlay("Sticker colour") { item in
                            if case .sticker(var s) = item.content { s.secondaryColor = picked; item.content = .sticker(s) }
                        }
                    } else {
                        secondary = picked
                    }
                }
            }
        }
    }
}

/// Auto captions (on-device speech recognition only) and manual captions with one shared style.
struct CaptionsPanel: View {
    @ObservedObject var model: EditorModel
    @State private var availability: CaptionAvailability?

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.l) {
            PanelSection(title: "Auto captions") {
                switch availability {
                case .available?, .needsPermission?:
                    PanelNote(text: "Montara listens to your project's sound on this device and adds timed captions. The audio is never uploaded.")
                    Button {
                        model.generateCaptions()
                    } label: {
                        Label(model.project.captionCount > 0 ? "Make captions again" : "Generate captions", systemImage: "captions.bubble")
                    }
                    .buttonStyle(.mtPrimaryWide)
                    .disabled(model.project.mainTrack.isEmpty && model.project.audio.isEmpty)
                    if model.project.captionCount > 0 {
                        PanelNote(text: "Making captions again replaces the current ones.")
                    }
                case .some(let other):
                    PanelNote(text: other.message ?? "Auto captions are not available on this device.")
                case nil:
                    ProgressView().tint(MT.Palette.iris)
                }
            }
            PanelSection(title: model.project.captionCount == 1 ? "1 caption" : "\(model.project.captionCount) captions") {
                PanelActionButton(title: "Add a caption at the playhead", symbol: "plus.bubble") { model.addCaption() }
                if model.project.captionCount > 0 {
                    PanelActionButton(title: "Style all captions", symbol: "textformat") {
                        model.select(nil, panel: .textStyle)
                    }
                    PanelActionButton(title: "Remove all captions", symbol: "trash", role: .destructive) { model.removeAllCaptions() }
                }
            }
        }
        .onAppear { availability = CaptionGenerator.currentAvailability() }
    }
}

/// Canvas ratio and the background around footage that does not fill it.
struct CanvasPanel: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.l) {
            PanelSection(title: "Ratio") {
                VStack(spacing: 6) {
                    ForEach(AspectRatio.allCases) { aspect in
                        AspectRow(aspect: aspect, selected: model.project.canvas.aspect == aspect) { model.setAspect(aspect) }
                    }
                }
            }
            PanelSection(title: "Background") {
                MTChip(title: "Blurred footage", systemImage: "drop", selected: model.project.canvas.background.isBlur) {
                    model.setBackground(.blur)
                }
                SwatchRow(selected: backgroundColor, title: "Background colour") { model.setBackground(.color($0)) }
                PanelNote(text: "Shows where a clip does not fill the frame, for example a wide video in a tall frame.")
            }
        }
    }

    private var backgroundColor: RGBA {
        if case .color(let c) = model.project.canvas.background { return c }
        return RGBA(r: -1, g: -1, b: -1)
    }
}

struct AspectRow: View {
    let aspect: AspectRatio
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: MT.Space.m) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(selected ? MT.Palette.iris : MT.Palette.mist, lineWidth: 1.5)
                    .aspectRatio(CGFloat(aspect.ratio), contentMode: .fit)
                    .frame(width: 30, height: 30)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(aspect.title).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                    Text(aspect.useHint).font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(MT.Palette.iris)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .background(selected ? MT.Palette.iris.opacity(0.12) : MT.Palette.raised,
                        in: RoundedRectangle(cornerRadius: MT.Radius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
    }
}
