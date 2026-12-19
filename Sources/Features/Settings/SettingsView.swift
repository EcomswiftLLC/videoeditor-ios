import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var ads = AdsManager.shared
    @ObservedObject private var history = CompressHistory.shared
    @State private var temporaryBytes: Int64 = 0

    private let mailURL = URL(string: "mailto:support@ecomswiftllc.com")!

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MT.Space.l) {
                    MTHeader(title: "Settings", subtitle: "Videos are edited, compressed and converted on this device. Montara never uploads them.")
                        .padding(.top, MT.Space.s)

                    section("Privacy") {
                        // The same row in every region: a button where Google requires the choices to be reachable, a
                        // plain line saying so everywhere else.
                        switch ads.privacyOptions {
                        case .required:
                            row("Ad privacy choices", symbol: "hand.raised") { ads.presentPrivacyOptions() }
                        case .notRequired:
                            MTRow(title: "Ad privacy choices", symbol: "hand.raised", value: "Not required in your region", showsChevron: false)
                                .accessibilityElement(children: .combine)
                        case .unknown:
                            MTRow(title: "Ad privacy choices", symbol: "hand.raised", value: "Not available right now", showsChevron: false)
                                .accessibilityElement(children: .combine)
                        }
                        MTHairline()
                        link("Privacy policy", symbol: "lock", url: AppInfo.privacyURL)
                        Text("The only ad is a banner on the Home screen, shown by Google AdMob. Your videos, photos, files and projects are never shared with them. Exporting, compressing, converting, saving and sharing never show an ad.")
                            .font(MT.Font.caption)
                            .foregroundStyle(MT.Palette.mist)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, MT.Space.s)
                    }

                    section("Storage") {
                        row("Clear temporary files", symbol: "trash", value: temporaryBytes == 0 ? "Empty" : ToolFormat.bytes(temporaryBytes)) {
                            ToolWorkspace.clear()
                            temporaryBytes = ToolWorkspace.usedBytes()
                        }
                        .accessibilityHint(Text("Removes copies and results left by Compress and Convert. Your originals and projects stay."))
                        MTHairline()
                        row("Clear compression history", symbol: "clock.arrow.circlepath",
                            value: history.entries.isEmpty ? "Empty" : "\(history.entries.count)") {
                            history.reset()
                        }
                        .disabled(history.entries.isEmpty && history.totalSavedBytes == 0)
                    }

                    section("Help") {
                        link("Support", symbol: "questionmark.circle", url: AppInfo.supportURL)
                        MTHairline()
                        link("Email support@ecomswiftllc.com", symbol: "envelope", url: mailURL)
                        MTHairline()
                        ReportAdButton { MTRow(title: AdReport.title, symbol: "exclamationmark.bubble", external: true) }
                            .buttonStyle(.plain)
                            .hoverEffect(.highlight)
                    }

                    section("About") {
                        NavigationLink {
                            LicensesView()
                        } label: {
                            MTRow(title: "Open-source and font licenses", symbol: "doc.text")
                        }
                        .buttonStyle(.plain)
                        MTHairline()
                        link("Terms of use", symbol: "doc.plaintext", url: AppInfo.termsURL)
                        MTHairline()
                        MTRow(title: "Version", symbol: "info.circle", value: "\(AppInfo.version) (\(AppInfo.build))", showsChevron: false)
                            .accessibilityElement(children: .combine)
                    }

                    Text("Montara is made by Ecom Swift LLC.")
                        .font(MT.Font.caption)
                        .foregroundStyle(MT.Palette.mist)
                }
                .padding(.horizontal, MT.Space.m)
                .padding(.bottom, MT.Space.xl)
                .readableWidth()
            }
            .mtScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.foregroundStyle(MT.Palette.iris)
                }
            }
        }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .onAppear { temporaryBytes = ToolWorkspace.usedBytes() }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: title)
            VStack(spacing: 0) {
                MTHairline()
                content()
                MTHairline()
            }
        }
    }

    private func row(_ title: String, symbol: String, value: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) { MTRow(title: title, symbol: symbol, value: value, showsChevron: false) }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
    }

    private func link(_ title: String, symbol: String, url: URL) -> some View {
        Link(destination: url) { MTRow(title: title, symbol: symbol, external: true) }
            .accessibilityHint(Text(url.scheme == "mailto" ? "Opens Mail" : "Opens in Safari"))
            .hoverEffect(.highlight)
    }
}

/// Licenses: FFmpeg and its libraries (LGPL), bundled fonts (SIL Open Font License), the Google Mobile Ads and UMP SDKs,
/// and sample footage credits.
struct LicensesView: View {
    private let fonts = FontCatalog.bundled
    private let credits = LicensesView.sampleCredits()
    private let oflText = LicensesView.bundledText(["OFL", "OFL-1.1", "LICENSE-OFL"])

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MT.Space.l) {
                MTHeader(title: "Licenses", subtitle: "Montara is built with these libraries, fonts and sample clips. Thank you to their authors.", size: 28)
                    .padding(.top, MT.Space.s)
                ffmpegCard
                if !fonts.isEmpty {
                    card(title: "Fonts") {
                        ForEach(fonts) { font in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(font.family).font(Font(FontCatalog.font(font.id, size: 17) as CTFont)).foregroundStyle(MT.Palette.pearl)
                                Text(font.license.isEmpty ? "SIL Open Font License 1.1" : font.license)
                                    .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Text("These fonts are used under the SIL Open Font License, Version 1.1. They may be used, studied, modified and redistributed freely, as long as they are not sold by themselves.")
                            .font(MT.Font.caption).foregroundStyle(MT.Palette.mist).fixedSize(horizontal: false, vertical: true)
                        if let oflText {
                            DisclosureGroup("Full license text") {
                                Text(oflText).font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            .tint(MT.Palette.iris)
                        }
                    }
                }
                card(title: "Google Mobile Ads SDK") {
                    Text("Shows the banner ad on the Home screen. Copyright Google LLC. Used under the Google Mobile Ads SDK terms.")
                        .font(MT.Font.callout).foregroundStyle(MT.Palette.pearl).fixedSize(horizontal: false, vertical: true)
                    Link("developers.google.com/admob/terms", destination: URL(string: "https://developers.google.com/admob/terms")!)
                        .font(MT.Font.caption).foregroundStyle(MT.Palette.iris)
                }
                card(title: "Google User Messaging Platform SDK") {
                    Text("Asks for ad privacy consent where the law requires it. Copyright Google LLC. Used under the Google APIs terms of service.")
                        .font(MT.Font.callout).foregroundStyle(MT.Palette.pearl).fixedSize(horizontal: false, vertical: true)
                    Link("developers.google.com/terms", destination: URL(string: "https://developers.google.com/terms")!)
                        .font(MT.Font.caption).foregroundStyle(MT.Palette.iris)
                }
                if !credits.isEmpty {
                    card(title: "Sample footage") {
                        ForEach(Array(credits.enumerated()), id: \.offset) { _, line in
                            Text(line).font(MT.Font.caption).foregroundStyle(MT.Palette.mist).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Text("Montara, the Montara mark, the looks, stickers and text styles are by Ecom Swift LLC.")
                    .font(MT.Font.caption).foregroundStyle(MT.Palette.mist).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, MT.Space.m)
            .padding(.bottom, MT.Space.xl)
            .readableWidth()
        }
        .mtScreen()
        .navigationBarTitleDisplayMode(.inline)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    /// The notices the LGPL asks for: what is used, the license texts, where the source is, how it can be replaced and
    /// the written offer. website/legal/open-source-licenses.md says the same on the web.
    private var ffmpegCard: some View {
        card(title: "FFmpeg") {
            para("Compress and Convert use FFmpeg 7.1.1, licensed under the GNU Lesser General Public License, version 2.1 or later, to open and write formats iOS cannot. It is a separate dynamic framework (FFmpegLGPL) built without GPL or non-free parts, and no upstream source is changed. FFmpeg is a trademark of Fabrice Bellard, originator of the FFmpeg project. Montara is not affiliated with or endorsed by it.")
            para("The same framework holds libvpx 1.14.1, libopus 1.5.2, libvorbis 1.3.7, libtheora 1.1.1, libogg 1.3.5, libwebp 1.4.0 (BSD licenses), dav1d 1.5.0 (BSD 2-Clause) and LAME 3.100 (GNU Library General Public License, version 2 or later).")
            para("You may get the complete source of these libraries, replace them with your own build and reverse engineer the app as far as needed to debug your changes. The versions, download addresses and build scripts are public:")
            Link("Source and build scripts on GitHub", destination: URL(string: "https://github.com/EcomswiftLLC/ffmpeg-ios-lgpl")!)
                .font(MT.Font.label).foregroundStyle(MT.Palette.iris).frame(minHeight: 44)
            para("Written offer: for three years after you received a copy of Montara, write to support@ecomswiftllc.com and we will send you the complete corresponding source of these libraries, at no more than the cost of providing it.")
            Text("Use your own build of the framework").font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, MT.Space.s)
            para("The framework is a separate file, so you can rebuild it and relink the app with your version. On a Mac with Xcode and XcodeGen:")
            ForEach(Array(Self.relinkSteps.enumerated()), id: \.offset) { index, step in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(index + 1). \(step.text)")
                        .font(MT.Font.callout).foregroundStyle(MT.Palette.pearl)
                        .fixedSize(horizontal: false, vertical: true)
                    if let command = step.command {
                        Text(command)
                            .font(.system(.footnote, design: .monospaced)).foregroundStyle(MT.Palette.pearl)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(MT.Space.s)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(MT.Palette.ink.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
            para("The app checks which encoders the framework has and offers only those formats, so a build with fewer encoders offers fewer formats. If a step does not work for you, write to support@ecomswiftllc.com.")
            NavigationLink {
                LicenseTextsView()
            } label: {
                MTRow(title: "Full license texts", symbol: "doc.plaintext")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("licenseTexts")
        }
    }

    /// How to rebuild the FFmpeg framework and relink Montara with it. website/legal/open-source-licenses.md says the same on the web.
    static let relinkSteps: [(text: String, command: String?)] = [
        ("Get the build scripts and check out the tag of the release this version of Montara uses (v7.1.1-3).",
         "git clone https://github.com/EcomswiftLLC/ffmpeg-ios-lgpl\ncd ffmpeg-ios-lgpl\ngit checkout v7.1.1-3"),
        ("Change the upstream sources or the configure options in scripts/build.sh if you want to, then build both slices. Each writes build/out/<sdk>/FFmpegLGPL.framework and an include folder.",
         "scripts/build.sh iphoneos\nscripts/build.sh iphonesimulator"),
        ("Combine them into one xcframework.",
         "xcodebuild -create-xcframework \\\n  -framework build/out/iphoneos/FFmpegLGPL.framework \\\n  -framework build/out/iphonesimulator/FFmpegLGPL.framework \\\n  -output FFmpegLGPL.xcframework"),
        ("Get the app project. Put your FFmpegLGPL.xcframework in its Vendor folder and the headers (build/out/iphoneos/include) in Vendor/include, instead of running tools/fetch_ffmpeg.sh.",
         "git clone https://github.com/EcomswiftLLC/videoeditor-ios"),
        ("Generate the project, open Montara.xcodeproj and build with your own signing team. The framework is linked dynamically and embedded in the app, so nothing else has to change.",
         "xcodegen generate")
    ]

    private func para(_ text: String) -> some View {
        Text(text).font(MT.Font.callout).foregroundStyle(MT.Palette.pearl).fixedSize(horizontal: false, vertical: true)
    }

    private func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: title)
            content()
        }
        .padding(MT.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mtCard(radius: MT.Radius.tile)
    }

    /// The lines of Samples/credits.txt, written for this screen.
    static func sampleCredits(bundle: Bundle = .main) -> [String] {
        guard let url = SampleProject.url(for: "credits.txt", bundle: bundle),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func bundledText(_ names: [String], bundle: Bundle = .main) -> String? {
        for name in names {
            for ext in ["txt", "md"] {
                if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: "Fonts") ?? bundle.url(forResource: name, withExtension: ext),
                   let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty {
                    return text
                }
            }
        }
        return nil
    }
}

/// The license files of FFmpeg and every library built into its framework, unchanged, shipped inside the app.
struct LicenseTextsView: View {
    /// Resource name in the bundle (without ".txt") and the heading shown above the text.
    static let files: [(name: String, title: String)] = [
        ("ffmpeg-7.1.1-LICENSE.md", "FFmpeg: LICENSE.md"),
        ("ffmpeg-7.1.1-COPYING.LGPLv2.1", "FFmpeg: GNU Lesser General Public License 2.1"),
        ("lame-3.100-COPYING", "LAME: GNU Library General Public License 2"),
        ("lame-3.100-LICENSE", "LAME: LICENSE"),
        ("lame-3.100-libmp3lame-lame.c-header", "LAME: copyright notice"),
        ("libvpx-1.14.1-LICENSE", "libvpx: LICENSE"),
        ("libvpx-1.14.1-PATENTS", "libvpx: PATENTS"),
        ("opus-1.5.2-COPYING", "Opus: COPYING"),
        ("libvorbis-1.3.7-COPYING", "libvorbis: COPYING"),
        ("libtheora-1.1.1-COPYING", "libtheora: COPYING"),
        ("libtheora-1.1.1-LICENSE", "libtheora: LICENSE"),
        ("libogg-1.3.5-COPYING", "libogg: COPYING"),
        ("libwebp-1.4.0-COPYING", "libwebp: COPYING"),
        ("libwebp-1.4.0-PATENTS", "libwebp: PATENTS"),
        ("dav1d-1.5.0-COPYING", "dav1d: COPYING")
    ]

    static func text(of name: String, bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: name, withExtension: "txt") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: MT.Space.m) {
                ForEach(Self.files, id: \.name) { file in
                    DisclosureGroup {
                        LicenseBody(name: file.name)
                    } label: {
                        Text(file.title).font(MT.Font.headline).foregroundStyle(MT.Palette.pearl)
                            .multilineTextAlignment(.leading)
                            .frame(minHeight: 44)
                    }
                    .tint(MT.Palette.iris)
                    MTHairline()
                }
            }
            .padding(MT.Space.m)
            .readableWidth()
        }
        .mtScreen()
        .navigationTitle("License texts")
        .navigationBarTitleDisplayMode(.inline)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}

/// One license text, read when it is opened. Split into paragraphs so long texts lay out quickly.
private struct LicenseBody: View {
    let name: String

    var body: some View {
        let paragraphs = (LicenseTextsView.text(of: name) ?? "").components(separatedBy: "\n\n")
        LazyVStack(alignment: .leading, spacing: MT.Space.s) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(MT.Font.caption)
                    .foregroundStyle(MT.Palette.mist)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
