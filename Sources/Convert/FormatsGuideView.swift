import SwiftUI

/// What Compress and Convert open, what Convert creates, and what neither can do. Written to be honest and scannable.
struct FormatsGuideView: View {
    /// True when shown in a sheet, which needs its own Done button.
    var isSheet = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MT.Space.xl) {
                MTHeader(title: "Formats guide", subtitle: "What Montara opens and creates, and which one to pick.")

                section("Opens these files") {
                    ForEach(InputFormats.groups) { group in
                        VStack(alignment: .leading, spacing: MT.Space.s) {
                            Text(group.title).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                            Text(group.extensions.map { $0.uppercased() }.joined(separator: ", "))
                                .font(MT.Font.callout).foregroundStyle(MT.Palette.mist)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .toolCard()
                        .accessibilityElement(children: .combine)
                    }
                    PanelNote(text: "Compress opens video files and saves each result as an MP4, in H.264 or HEVC.")
                }

                ForEach(FormatCategory.allCases, id: \.self) { category in
                    section("Convert creates \(category.title.lowercased()) files") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: MT.Space.s)], spacing: MT.Space.s) {
                            ForEach(OutputFormat.formats(in: category)) { format in
                                card(format)
                            }
                        }
                    }
                }

                section("Which should I pick?") {
                    tip("Not sure", "MP4 with H.264. It plays almost everywhere: phones, TVs, browsers and editors.")
                    tip("Smallest size", "MP4 with HEVC, or WebM with VP9. Both need a fairly recent device to play.")
                    tip("Fastest", "If a file already holds H.264 and AAC, Montara only re-wraps it. That takes seconds and loses no quality.")
                    tip("Editing", "MOV with ProRes. Files are large, but editors love them.")
                    tip("Older devices", "AVI, WMV, MPG or 3GP, with a lower size such as 480p.")
                    tip("Sound only", "MP3 plays almost everywhere. M4A is smaller at the same quality. FLAC and WAV keep everything.")
                }

                section("What Montara can't do") {
                    tip("Protected files", "Films and shows with copy protection (DRM) can't be changed by any app. Files you recorded or own work fine.")
                    tip("Locked files", "Files that need a password can't be opened.")
                    tip("Subtitles and extra sound tracks", "Convert keeps the picture and the first sound track. Subtitle tracks are not copied.")
                    tip("Rare codecs", "A few unusual codecs may not open. Montara tells you when that happens.")
                }
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.vertical, MT.Space.m)
            .readableWidth(900)
        }
        .toolScreen()
        .navigationTitle("Formats")
        .toolbar {
            if isSheet {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.foregroundStyle(MT.Palette.iris)
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: MT.Space.m) {
            MTSectionTitle(text: title)
            content()
        }
    }

    private func card(_ format: OutputFormat) -> some View {
        let video = format.videoCodecs.map { $0.displayName }.joined(separator: ", ")
        let audio = format.audioCodecs.map { $0.displayName }.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: MT.Space.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(format.displayName).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                Text(".\(format.fileExtension)").font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
            }
            Text(format.summary).font(MT.Font.callout).foregroundStyle(MT.Palette.pearl)
                .fixedSize(horizontal: false, vertical: true)
            if !video.isEmpty { PanelNote(text: "Video: \(video)") }
            if !audio.isEmpty { PanelNote(text: "Audio: \(audio)") }
        }
        .toolCard()
        .accessibilityElement(children: .combine)
    }

    private func tip(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
            Text(text).font(MT.Font.callout).foregroundStyle(MT.Palette.mist).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
