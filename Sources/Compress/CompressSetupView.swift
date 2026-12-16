import SwiftUI
import UIKit

/// Choose where the videos are going, or set a size or quality, then compress.
struct CompressSetupView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var model: CompressModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var showAdvanced = false
    @State private var targetText = ""
    @FocusState private var targetFocused: Bool
    @State private var targetMode = false

    private var items: [CompressItem] { model.items }
    private var settings: CompressionSettings { model.settings }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MT.Space.l) {
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: MT.Space.l) {
                        VStack(alignment: .leading, spacing: MT.Space.l) {
                            clips
                            presets
                            estimateCard
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                        VStack(alignment: .leading, spacing: MT.Space.l) {
                            modeSection
                            advancedSection
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                } else {
                    clips
                    presets
                    modeSection
                    estimateCard
                    advancedSection
                }
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.vertical, MT.Space.m)
            .readableWidth(sizeClass == .regular ? 1040 : MT.Layout.readable)
        }
        .scrollDismissesKeyboard(.interactively)
        .toolScreen()
        .navigationTitle("Compress settings")
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .onAppear { syncModeFromSettings() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { targetFocused = false }
            }
        }
    }

    // MARK: Videos

    @ViewBuilder
    private var clips: some View {
        if items.count == 1, let item = items.first {
            singleClip(item)
        } else {
            VStack(alignment: .leading, spacing: MT.Space.s) {
                MTSectionTitle(text: "\(items.count) videos")
                VStack(spacing: 0) {
                    MTHairline()
                    ForEach(items) { item in
                        clipRow(item)
                        MTHairline()
                    }
                }
            }
        }
    }

    private func singleClip(_ item: CompressItem) -> some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            GeometryReader { proxy in
                ToolThumbnail(image: item.thumbnail, width: proxy.size.width, height: 200)
            }
            .frame(height: 200)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.info.displayName).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                        .toolFileName()
                    Text(facts(item.info))
                        .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                MTIconButton(symbol: "xmark", label: "Remove \(item.info.displayName)") { model.remove(item.id) }
            }
        }
        .toolCard()
    }

    private func clipRow(_ item: CompressItem) -> some View {
        HStack(spacing: MT.Space.m) {
            ToolThumbnail(image: item.thumbnail)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.info.displayName).font(MT.Font.label).foregroundStyle(MT.Palette.pearl)
                    .toolFileName()
                Text(facts(item.info)).font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            MTIconButton(symbol: "xmark", label: "Remove \(item.info.displayName)") { model.remove(item.id) }
        }
        .padding(.vertical, MT.Space.s)
    }

    private func facts(_ info: CompressSource) -> String {
        var parts = [ToolFormat.bytes(info.fileSize), ToolFormat.duration(info.duration),
                     "\(info.shortLabel) \(Int(info.fps.rounded())) fps", CompressProbe.codecLabel(info.codecName)]
        if info.isHDR { parts.append("HDR") }
        return parts.joined(separator: ", ")
    }

    // MARK: Presets

    private var presets: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: "Where is it going?")
            MTChipFlow {
                ForEach(CompressPresets.all) { preset in
                    MTChip(title: preset.title, systemImage: preset.symbol, selected: settings.presetID == preset.id) {
                        model.applyPreset(preset)
                        syncModeFromSettings()
                    }
                    .accessibilityHint(Text(preset.subtitle))
                    .accessibilityIdentifier("preset-\(preset.id)")
                }
            }
            if let preset = CompressPresets.preset(id: settings.presetID) {
                PanelNote(text: "\(preset.title): \(preset.subtitle).")
            }
        }
    }

    // MARK: Target size or quality

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: "How small")
            Picker("How small", selection: Binding(get: { targetMode }, set: { setMode(target: $0) })) {
                Text("Target size").tag(true)
                Text("Quality").tag(false)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("modePicker")

            Group {
                if targetMode { targetControls } else { qualityControls }
            }
            .toolCard()
        }
    }

    /// The smallest video sets the floor of the slider, the biggest source its ceiling (in MB).
    private var targetRange: ClosedRange<Double> {
        let audio = settings.audio.bitrate ?? 0
        var lows: [Double] = []
        var highs: [Double] = []
        for item in items {
            let range = SizeEstimator.targetRange(duration: item.info.duration, sourceBytes: item.info.fileSize,
                                                  audioBitrate: item.info.hasAudio ? audio : 0)
            lows.append(ToolFormat.megabytes(range.lowerBound))
            highs.append(ToolFormat.megabytes(range.upperBound))
        }
        let low = max(0.2, lows.min() ?? 0.5)
        let high = max(low * 1.5, highs.max() ?? 100)
        return low...high
    }

    private var currentTargetMB: Double {
        if case .targetSize(let bytes) = settings.mode { return ToolFormat.megabytes(bytes) }
        return targetRange.upperBound * 0.3
    }

    private var targetControls: some View {
        let range = targetRange
        let mb = currentTargetMB.clamped(range.lowerBound, range.upperBound)
        return VStack(alignment: .leading, spacing: MT.Space.s) {
            HStack(alignment: .firstTextBaseline) {
                Text(items.count > 1 ? "Size of each video" : "Final size")
                    .font(MT.Font.label).foregroundStyle(MT.Palette.mist)
                Spacer(minLength: 8)
                TextField("MB", text: $targetText)
                    .keyboardType(.decimalPad)
                    .focused($targetFocused)
                    .multilineTextAlignment(.trailing)
                    .font(.system(.title2, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(MT.Palette.pearl)
                    .frame(maxWidth: 120, minHeight: 44)
                    .padding(.horizontal, MT.Space.s)
                    .background(MT.Palette.raised, in: RoundedRectangle(cornerRadius: MT.Radius.chip, style: .continuous))
                    .onChangeCompat(of: targetText) { _, text in
                        if targetFocused, let value = Double(text.replacingOccurrences(of: ",", with: ".")), value > 0 {
                            setTarget(mb: value)
                        }
                    }
                    .accessibilityLabel(Text("Target size in megabytes"))
                    .accessibilityIdentifier("targetField")
                Text("MB").font(MT.Font.headline).foregroundStyle(MT.Palette.mist)
            }
            Slider(value: Binding(
                get: { position(of: mb, in: range) },
                set: { point in
                    let picked = value(at: point, in: range)
                    setTarget(mb: picked)
                    targetText = formatMB(picked)
                }
            ), in: 0...1)
            .tint(MT.Palette.iris)
            .frame(minHeight: 44)
            .accessibilityLabel(Text("Target size"))
            .accessibilityValue(Text("\(formatMB(mb)) megabytes"))
            .accessibilityIdentifier("targetSlider")
            HStack {
                Text("\(formatMB(range.lowerBound)) MB")
                Spacer()
                Text("\(formatMB(range.upperBound)) MB")
            }
            .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
        }
    }

    private var qualityControls: some View {
        var quality = 0.55
        if case .quality(let value) = settings.mode { quality = value }
        return VStack(alignment: .leading, spacing: MT.Space.s) {
            HStack {
                Text("Quality").font(MT.Font.label).foregroundStyle(MT.Palette.mist)
                Spacer()
                Text(Self.qualityLabel(quality)).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
            }
            .accessibilityHidden(true)
            Slider(value: Binding(get: { quality }, set: {
                model.settings.mode = .quality($0)
                model.settings.presetID = nil
            }), in: 0...1)
            .tint(MT.Palette.iris)
            .frame(minHeight: 44)
            .accessibilityLabel(Text("Quality"))
            .accessibilityValue(Text(Self.qualityLabel(quality)))
            .accessibilityIdentifier("qualitySlider")
            HStack {
                Text("Smaller file")
                Spacer()
                Text("Sharper picture")
            }
            .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
        }
    }

    // MARK: Estimate

    private var batchSettings: CompressionSettings {
        var copy = settings
        if items.count != 1 { copy.trimStart = nil; copy.trimEnd = nil }
        return copy
    }

    private var estimate: (original: Int64, now: Int64, tooSmall: Bool, already: Bool) {
        var original: Int64 = 0
        var now: Int64 = 0
        var tooSmall = false
        var already = false
        for item in items {
            let resolved = SettingsResolver.resolve(info: item.info, settings: batchSettings)
            original += item.info.fileSize
            now += min(resolved.estimatedBytes, item.info.fileSize)
            tooSmall = tooSmall || resolved.targetTooSmall
            already = already || resolved.alreadySmaller
        }
        return (original, now, tooSmall, already)
    }

    private var estimateSummary: String {
        let e = estimate
        return "Estimated result: about \(ToolFormat.bytes(e.now)), \(SizeEstimator.savedPercent(original: e.original, now: e.now))\u{00A0}% smaller"
    }

    private var estimateCard: some View {
        let e = estimate
        let saved = SizeEstimator.savedPercent(original: e.original, now: e.now)
        return VStack(alignment: .leading, spacing: MT.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(items.count > 1 ? "Estimated total" : "Estimated size")
                        .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                    Text("About \(ToolFormat.bytes(e.now))")
                        .mtTitle(26)
                        .accessibilityIdentifier("estimateText")
                }
                Spacer()
                Text("\(saved)\u{00A0}% smaller").font(MT.Font.readout).foregroundStyle(MT.Palette.success)
            }
            CompressSizeBars(before: e.original, after: e.now, afterLabel: "Estimated")
            if e.tooSmall {
                note("That is very small, so the picture will look soft. Lower the resolution to keep it sharper.", symbol: "exclamationmark.triangle")
            } else if e.already && saved < 10 {
                note("This video is already compact. Pick a smaller size or a lower resolution to save more.", symbol: "info.circle")
            }
        }
        .toolCard()
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label {
            Text(text).font(MT.Font.caption).foregroundStyle(MT.Palette.mist).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(MT.Palette.warning)
        }
    }

    // MARK: Advanced

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { showAdvanced.toggle() }
            } label: {
                HStack {
                    MTSectionTitle(text: "Advanced")
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .semibold))
                        .rotationEffect(.degrees(showAdvanced ? 180 : 0))
                        .foregroundStyle(MT.Palette.mist)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Advanced options"))
            .accessibilityValue(Text(showAdvanced ? "Expanded" : "Collapsed"))
            .accessibilityIdentifier("advancedToggle")

            if showAdvanced {
                VStack(alignment: .leading, spacing: MT.Space.m) {
                    ToolChoices(title: "Resolution", options: ResolutionChoice.allCases.map { ($0, $0.title) },
                                selected: ResolutionChoice.match(settings.maxLongSide)) { choice in
                        model.settings.maxLongSide = choice.longSide
                        model.settings.presetID = nil
                    }
                    ToolChoices(title: "Frame rate", options: FPSChoice.allCases.map { ($0, $0.title) }, selected: settings.fps) {
                        model.settings.fps = $0
                        model.settings.presetID = nil
                    }
                    ToolChoices(title: "Video format", options: CompressCodec.allCases.map { ($0, $0.title) }, selected: settings.codec) {
                        model.settings.codec = $0
                        model.settings.presetID = nil
                    }
                    PanelNote(text: settings.codec == .h264 ? "H.264 plays everywhere." : "HEVC makes smaller files. Very old devices may not play it.")
                    ToolChoices(title: "Sound", options: AudioChoice.allCases.map { ($0, $0.title) }, selected: settings.audio) {
                        model.settings.audio = $0
                        model.settings.presetID = nil
                    }
                    PanelToggle(title: "Remove location and camera details", isOn: Binding(
                        get: { settings.stripMetadata }, set: { model.settings.stripMetadata = $0 }))
                    if items.count == 1, let info = items.first?.info, info.duration > 2 {
                        CompressTrimControls(duration: info.duration)
                    }
                    if items.contains(where: { $0.info.isHDR && $0.info.route == .native }) {
                        PanelNote(text: "HDR video is converted to standard colors so it looks right everywhere.")
                    }
                    if items.contains(where: { $0.info.isHDR && $0.info.route == .ffmpeg }) {
                        PanelNote(text: "HDR in this file format can't be converted, so colors may look flat on some screens.")
                    }
                }
                .toolCard()
            }
        }
    }

    // MARK: Compress button

    private var bottomBar: some View {
        VStack(spacing: 0) {
            MTHairline()
            // At accessibility text sizes the line would crowd the screen; the estimate card above says the same.
            if !typeSize.isAccessibilitySize {
                // The estimate card can be below the fold, so the result also stays next to the button.
                Text(estimateSummary)
                    .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, MT.Space.m)
                    .padding(.top, MT.Space.s)
                    .readableWidth(MT.Layout.narrow)
            }
            Button {
                targetFocused = false
                model.start()
            } label: {
                Text(items.count == 1 ? "Compress video" : "Compress \(items.count) videos")
            }
            .buttonStyle(.mtPrimaryWide)
            .disabled(items.isEmpty)
            .accessibilityIdentifier("compressButton")
            .padding(.horizontal, MT.Space.m)
            .padding(.vertical, MT.Space.s)
            .readableWidth(MT.Layout.narrow)
        }
        .background(MT.Palette.ink)
    }

    // MARK: Helpers

    private func setMode(target: Bool) {
        targetMode = target
        model.settings.presetID = nil
        if target {
            let range = targetRange
            let mb = (ToolFormat.megabytes(items.map { $0.info.fileSize }.max() ?? 0) * 0.3).clamped(range.lowerBound, range.upperBound)
            setTarget(mb: mb)
            targetText = formatMB(mb)
        } else {
            model.settings.mode = .quality(0.55)
        }
    }

    private func setTarget(mb: Double) {
        model.settings.mode = .targetSize(bytes: Int64(mb * 1_000_000))
        model.settings.presetID = nil
    }

    private func syncModeFromSettings() {
        if case .targetSize(let bytes) = settings.mode {
            targetMode = true
            targetText = formatMB(ToolFormat.megabytes(bytes))
        } else {
            targetMode = false
        }
    }

    private func position(of mb: Double, in range: ClosedRange<Double>) -> Double {
        guard range.upperBound > range.lowerBound, mb > 0 else { return 0 }
        return (log(mb / range.lowerBound) / log(range.upperBound / range.lowerBound)).clamped(0, 1)
    }

    private func value(at point: Double, in range: ClosedRange<Double>) -> Double {
        range.lowerBound * pow(range.upperBound / range.lowerBound, point.clamped(0, 1))
    }

    private func formatMB(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }

    static func qualityLabel(_ quality: Double) -> String {
        switch quality {
        case ..<0.2: return "Smallest"
        case ..<0.45: return "Small"
        case ..<0.7: return "Balanced"
        case ..<0.9: return "High"
        default: return "Best"
        }
    }
}

/// Original size against the new size, as two bars.
struct CompressSizeBars: View {
    let before: Int64
    let after: Int64
    var afterLabel: String = "Compressed"

    var body: some View {
        let ratio = before > 0 ? max(0.02, min(1, Double(after) / Double(before))) : 1
        VStack(alignment: .leading, spacing: MT.Space.s) {
            bar("Original", value: ToolFormat.bytes(before), fraction: 1, color: MT.Palette.faint)
            bar(afterLabel, value: ToolFormat.bytes(after), fraction: ratio, color: MT.Palette.iris)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Original \(ToolFormat.bytes(before)), \(afterLabel.lowercased()) \(ToolFormat.bytes(after))"))
    }

    private func bar(_ label: String, value: String, fraction: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: MT.Space.xs) {
            HStack {
                Text(label).font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                Spacer()
                Text(value).font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(MT.Palette.raised)
                    Capsule().fill(color).frame(width: max(8, proxy.size.width * fraction))
                }
            }
            .frame(height: 8)
        }
    }
}

/// Start and end of the part to keep. Only offered when exactly one video is chosen.
struct CompressTrimControls: View {
    @EnvironmentObject private var model: CompressModel
    let duration: Double

    private var start: Double { model.settings.trimStart ?? 0 }
    private var end: Double { model.settings.trimEnd ?? duration }

    var body: some View {
        VStack(alignment: .leading, spacing: MT.Space.xs) {
            HStack {
                Text("Trim").font(MT.Font.label).foregroundStyle(MT.Palette.mist)
                Spacer()
                Text("\(ToolFormat.duration(start)) to \(ToolFormat.duration(end))").font(MT.Font.readout).foregroundStyle(MT.Palette.pearl)
            }
            Slider(value: Binding(get: { start }, set: { value in
                model.settings.trimStart = min(value, end - 0.5)
                if model.settings.trimEnd == nil { model.settings.trimEnd = duration }
            }), in: 0...duration)
            .tint(MT.Palette.champagne)
            .frame(minHeight: 44)
            .accessibilityLabel(Text("Trim start"))
            .accessibilityValue(Text(ToolFormat.duration(start)))
            Slider(value: Binding(get: { end }, set: { value in
                model.settings.trimEnd = max(value, start + 0.5)
                if model.settings.trimStart == nil { model.settings.trimStart = 0 }
            }), in: 0...duration)
            .tint(MT.Palette.champagne)
            .frame(minHeight: 44)
            .accessibilityLabel(Text("Trim end"))
            .accessibilityValue(Text(ToolFormat.duration(end)))
            if model.settings.trimStart != nil || model.settings.trimEnd != nil {
                Button("Reset trim") {
                    model.settings.trimStart = nil
                    model.settings.trimEnd = nil
                }
                .font(MT.Font.label)
                .foregroundStyle(MT.Palette.iris)
                .frame(minHeight: 44)
            }
        }
    }
}
