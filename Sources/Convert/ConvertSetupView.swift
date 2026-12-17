import SwiftUI
import UIKit

/// One chosen file: thumbnail, facts, what will happen to it, and why it can't be converted when it can't.
struct ConvertFileRow: View {
    @ObservedObject var item: ConversionItem
    var onRemove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: MT.Space.m) {
            ToolThumbnail(image: item.thumbnail, symbol: item.probe?.isAudioOnly == true ? "waveform" : "film")
            VStack(alignment: .leading, spacing: MT.Space.xs) {
                Text(item.displayName)
                    .font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                    .toolFileName()
                if !facts.isEmpty {
                    Text(facts)
                        .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                        .fixedSize(horizontal: false, vertical: true)
                }
                status
            }
            Spacer(minLength: 0)
            MTIconButton(symbol: "xmark", label: "Remove \(item.displayName)", action: onRemove)
        }
        .toolCard(padding: 12)
        .accessibilityElement(children: .contain)
    }

    private var facts: String {
        guard let probe = item.probe else {
            if case .failed = item.state { return "" }
            return "Reading file…"
        }
        var parts: [String] = []
        let ext = (item.displayName as NSString).pathExtension.uppercased()
        if !ext.isEmpty { parts.append(ext) }
        if let video = probe.video {
            let size = video.displaySize
            if size.width > 0 { parts.append("\(size.width) × \(size.height)") }
            parts.append(video.codec?.displayName ?? video.codecName.uppercased())
        } else if let audio = probe.primaryAudio {
            parts.append(audio.codec?.displayName ?? audio.codecName.uppercased())
        }
        if probe.duration > 0 { parts.append(ToolFormat.duration(probe.duration)) }
        if probe.fileSize > 0 { parts.append(ToolFormat.bytes(probe.fileSize)) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var status: some View {
        if case .failed(let error) = item.state {
            problem(error)
        } else if let error = item.planError {
            problem(error)
        } else if let plan = item.plan {
            VStack(alignment: .leading, spacing: 2) {
                Label(plan.badge, systemImage: plan.kind == .remux ? "bolt.fill" : "gearshape.2")
                    .font(MT.Font.label)
                    .foregroundStyle(MT.Palette.iris)
                if item.probe?.nativeReadable == false && item.probe?.isAudioOnly == false {
                    Text("This file won't play in Photos or Files on \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone") until you convert it.")
                        .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(plan.notes, id: \.self) { note in
                    Text(note).font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if item.state == .probing {
            ProgressView().controlSize(.small).tint(MT.Palette.mist)
        }
    }

    private func problem(_ error: ConversionError) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(error.title).font(MT.Font.label).foregroundStyle(MT.Palette.danger)
            Text(error.message).font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Format, presets, quality and the advanced options, then Convert.
struct ConvertSetupView: View {
    @EnvironmentObject private var queue: ConversionQueue
    @Environment(\.dismiss) private var dismiss
    var onOpenGuide: () -> Void = {}
    /// Opens the progress screen. The tool's stack pushes it: a second kind of navigation destination freezes iOS 16.
    var onConvert: () -> Void = {}

    @State private var category: FormatCategory = .video
    @State private var advancedOpen = false
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Tile width that follows the text size.
    @ScaledMetric(relativeTo: .body) private var tileWidth: CGFloat = 150
    /// True while the progress screen is on top.
    @State private var converting = false

    var body: some View {
        GeometryReader { geo in
            if geo.size.width >= 900 && !typeSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: MT.Space.l) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: MT.Space.l) {
                            files
                            summary
                            convertButton
                        }
                        .padding(MT.Space.m)
                    }
                    .frame(width: 380)
                    ScrollView { options.padding(MT.Space.m) }
                }
                .padding(.horizontal, MT.Space.m)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: MT.Space.xl) {
                        files
                        options
                    }
                    .padding(MT.Space.m)
                    .readableWidth()
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            }
        }
        .toolScreen()
        .navigationTitle("Convert settings")
        .onChangeCompat(of: queue.spec) { queue.refreshPlans() }
        .onChangeCompat(of: queue.items.count) { _, count in
            if count == 0 && !converting { dismiss() }
        }
        .onAppear {
            category = queue.spec.format.category
            converting = false
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: queue.items.count == 1 ? "Your file" : "Your files (\(queue.items.count))")
            ForEach(queue.items) { item in
                ConvertFileRow(item: item) { queue.remove(item) }
            }
            if queue.items.isEmpty {
                PanelNote(text: "No files yet. Go back and choose some.")
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: MT.Space.xl) {
            formatSection
            presetsSection
            qualitySection
            advancedSection
        }
    }

    // MARK: Format

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            HStack {
                MTSectionTitle(text: "Convert to")
                Spacer()
                Button("Formats guide", action: onOpenGuide)
                    .font(MT.Font.label).foregroundStyle(MT.Palette.iris).frame(minHeight: 44)
            }
            MTChipFlow {
                ForEach(FormatCategory.allCases, id: \.self) { item in
                    MTChip(title: item.title, selected: category == item) {
                        category = item
                        if queue.spec.format.category != item, let first = OutputFormat.formats(in: item).first {
                            select(first)
                        }
                    }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(tileWidth, 320)), spacing: MT.Space.s)], spacing: MT.Space.s) {
                ForEach(OutputFormat.formats(in: category)) { format in
                    ToolTile(title: format.displayName, detail: format.summary, selected: queue.spec.format == format,
                             identifier: "format-\(format.rawValue)") { select(format) }
                }
            }
        }
    }

    private func select(_ format: OutputFormat) {
        var spec = queue.spec
        spec.format = format
        spec.videoCodec = nil
        spec.audioCodec = nil
        spec.audioBitrateKbps = nil
        queue.spec = spec
        category = format.category
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: "Quick presets")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: MT.Space.s) {
                    ForEach(ConversionPreset.all) { preset in
                        ToolTile(title: preset.title, detail: preset.subtitle, symbol: preset.symbol,
                                 selected: isActive(preset), identifier: "convertPreset-\(preset.id)") {
                            var spec = preset.spec
                            spec.trim = queue.spec.trim
                            queue.spec = spec
                            category = spec.format.category
                        }
                        .frame(width: min(tileWidth * 1.12, 300))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func isActive(_ preset: ConversionPreset) -> Bool {
        var spec = queue.spec
        spec.trim = nil
        var other = preset.spec
        other.trim = nil
        return spec == other
    }

    // MARK: Quality

    @ViewBuilder
    private var qualitySection: some View {
        let spec = queue.spec
        VStack(alignment: .leading, spacing: MT.Space.m) {
            MTSectionTitle(text: spec.format.category == .image ? "Animation" : "Quality")
            switch spec.format.category {
            case .video:
                ToolChoices(title: "Size", options: ConvertResolution.standardChoices.map { ($0, $0.title) }, selection: $queue.spec.resolution)
                ToolChoices(title: "Quality", options: QualityLevel.allCases.map { ($0, $0.title) }, selection: $queue.spec.quality)
                codecMenus
            case .audio:
                codecMenus
                audioBitrates
                ToolChoices(title: "Sample rate", options: [(nil as Int?, "Original"), (44100, "44.1 kHz"), (48000, "48 kHz")],
                            selection: $queue.spec.audioSampleRate)
            case .image:
                imageOptions
            }
        }
    }

    @ViewBuilder
    private var codecMenus: some View {
        let spec = queue.spec
        VStack(alignment: .leading, spacing: MT.Space.s) {
            if spec.format.category == .video && spec.format.videoCodecs.count > 1 {
                menuRow(title: "Video codec", current: spec.resolvedVideoCodec?.displayName ?? "Auto") {
                    Button("Auto (recommended)") { queue.spec.videoCodec = nil }
                    ForEach(spec.format.videoCodecs, id: \.self) { codec in
                        Button(codec.displayName) { queue.spec.videoCodec = codec }
                    }
                }
            }
            if spec.format.audioCodecs.count > 1 {
                menuRow(title: "Audio codec", current: spec.resolvedAudioCodec?.displayName ?? "Auto") {
                    Button("Auto (recommended)") { queue.spec.audioCodec = nil }
                    ForEach(spec.format.audioCodecs, id: \.self) { codec in
                        Button(codec.displayName) { queue.spec.audioCodec = codec }
                    }
                }
            }
        }
    }

    private func menuRow<Content: View>(title: String, current: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(title).font(MT.Font.body).foregroundStyle(MT.Palette.pearl)
            Spacer()
            Menu {
                content()
            } label: {
                HStack(spacing: 6) {
                    Text(current).font(MT.Font.callout)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(MT.Palette.iris)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("\(title), \(current)"))
        }
        .padding(.horizontal, MT.Space.m)
        .frame(minHeight: 52)
        .mtCard(radius: MT.Radius.control)
    }

    @ViewBuilder
    private var audioBitrates: some View {
        if let codec = queue.spec.resolvedAudioCodec, !codec.bitrateChoices.isEmpty {
            ToolChoices(title: "Audio quality",
                        options: [(nil as Int?, "Auto")] + codec.bitrateChoices.map { ($0 as Int?, "\($0) kbps") },
                        selection: $queue.spec.audioBitrateKbps)
        }
    }

    @ViewBuilder
    private var imageOptions: some View {
        ToolChoices(title: "Width", options: [240, 320, 480, 640, 800].map { ($0, "\($0) px") }, selection: $queue.spec.gif.maxWidth)
        ToolChoices(title: "Frames per second", options: [8, 12, 15, 24].map { (Double($0), "\($0) fps") }, selection: $queue.spec.gif.fps)
        if queue.spec.format == .gif {
            ToolChoices(title: "Colors", options: [64, 128, 256].map { ($0, "\($0)") }, selection: $queue.spec.gif.maxColors)
            PanelToggle(title: "Smooth gradients (dither)", isOn: $queue.spec.gif.dither)
        }
        PanelToggle(title: "Loop forever", isOn: $queue.spec.gif.loops)
    }

    // MARK: Advanced

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { advancedOpen.toggle() }
            } label: {
                HStack {
                    MTSectionTitle(text: "Advanced")
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .rotationEffect(.degrees(advancedOpen ? 180 : 0))
                        .foregroundStyle(MT.Palette.mist)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Advanced options"))
            .accessibilityValue(Text(advancedOpen ? "Expanded" : "Collapsed"))
            .accessibilityIdentifier("advancedToggle")

            if advancedOpen {
                VStack(alignment: .leading, spacing: MT.Space.m) {
                    if queue.spec.format.category == .video {
                        ToolChoices(title: "Frame rate",
                                    options: [(nil as Double?, "Original"), (60, "60"), (30, "30"), (24, "24"), (15, "15")],
                                    selection: $queue.spec.fps)
                        audioBitrates
                        HStack {
                            Text("Rotate").font(MT.Font.body).foregroundStyle(MT.Palette.pearl)
                            Spacer()
                            Button {
                                queue.spec.rotation = queue.spec.rotation.next()
                            } label: {
                                Label(queue.spec.rotation.title, systemImage: "rotate.right")
                                    .font(MT.Font.callout).foregroundStyle(MT.Palette.iris).frame(minHeight: 44)
                            }
                            .accessibilityLabel(Text("Rotate, \(queue.spec.rotation.title)"))
                            .accessibilityHint(Text("Changes the rotation"))
                        }
                        PanelToggle(title: "Flip horizontally", isOn: $queue.spec.flipHorizontal)
                        PanelToggle(title: "Remove sound", isOn: $queue.spec.mute)
                    }
                    // Only where it changes the file: animated pictures never carry these details.
                    if queue.spec.format.category == .video {
                        PanelToggle(title: "Remove location and camera details", isOn: $queue.spec.stripMetadata)
                    } else if [.m4a, .mp3, .flac, .ogg, .opus].contains(queue.spec.format) {
                        PanelToggle(title: "Remove tags and location", isOn: $queue.spec.stripAudioTags)
                    }
                    trim
                }
                .toolCard()
            }
        }
    }

    @ViewBuilder
    private var trim: some View {
        if queue.items.count == 1, let probe = queue.items.first?.probe, probe.duration > 1 {
            let duration = probe.duration
            let lower = queue.spec.trim?.lowerBound ?? 0
            let upper = queue.spec.trim?.upperBound ?? duration
            VStack(alignment: .leading, spacing: MT.Space.xs) {
                HStack {
                    Text("Trim").font(MT.Font.body).foregroundStyle(MT.Palette.pearl)
                    Spacer()
                    Text("\(ToolFormat.duration(lower)) to \(ToolFormat.duration(upper))")
                        .font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
                }
                trimSlider(title: "Start", value: lower, range: 0...max(duration - 0.5, 0.5)) { value in
                    queue.spec.trim = value...max(value + 0.5, min(upper, duration))
                }
                trimSlider(title: "End", value: upper, range: 0.5...duration) { value in
                    queue.spec.trim = min(lower, max(value - 0.5, 0))...value
                }
                if queue.spec.trim != nil {
                    Button("Reset trim") { queue.spec.trim = nil }
                        .font(MT.Font.label).foregroundStyle(MT.Palette.iris).frame(minHeight: 44)
                }
            }
        }
    }

    private func trimSlider(title: String, value: Double, range: ClosedRange<Double>, set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: MT.Space.m) {
            Text(title).font(MT.Font.caption).foregroundStyle(MT.Palette.mist).frame(minWidth: 40, alignment: .leading)
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: set), in: range)
                .tint(MT.Palette.champagne)
                .frame(minHeight: 44)
                .accessibilityLabel(Text("Trim \(title.lowercased())"))
                .accessibilityValue(Text(ToolFormat.duration(value)))
        }
    }

    // MARK: Summary and button

    private var estimateLine: some View {
        let count = queue.convertibleItems.count
        let bytes = queue.estimatedTotalBytes()
        let text: String
        if count > 0 && bytes > 0 {
            text = "Estimated result: about \(ToolFormat.bytes(bytes))"
        } else if queue.anyProbing {
            text = "Reading your files…"
        } else {
            text = " "
        }
        return Text(text)
            .font(MT.Font.caption)
            .foregroundStyle(MT.Palette.mist)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("convertEstimate")
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: MT.Space.xs) {
            Text("Result").font(MT.Font.label).foregroundStyle(MT.Palette.mist)
            Text(queue.spec.format.displayName).mtTitle(28)
            estimateLine
        }
        .toolCard()
    }

    private var convertButton: some View {
        let count = queue.convertibleItems.count
        return Button {
            queue.start()
            converting = true
            onConvert()
        } label: {
            Text(count > 1 ? "Convert \(count) files to \(queue.spec.format.displayName)" : "Convert to \(queue.spec.format.displayName)")
        }
        .buttonStyle(.mtPrimaryWide)
        .disabled(count == 0)
        .accessibilityIdentifier("convertButton")
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            MTHairline()
            VStack(spacing: MT.Space.s) {
                estimateLine
                convertButton
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.vertical, MT.Space.s)
            .readableWidth(MT.Layout.narrow)
        }
        .background(MT.Palette.ink)
    }
}
