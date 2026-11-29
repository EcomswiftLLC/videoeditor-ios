import SwiftUI
import StoreKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openURL) private var openURL
    @ObservedObject private var ads = AdsManager.shared

    private let mailURL = URL(string: "mailto:support@ecomswiftllc.com")!

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: MT.Space.l) {
                    MTHeader(title: "Settings", subtitle: "Montara is free, with ads. Your projects are edited and stored on this device. Montara never uploads them.")
                        .padding(.top, MT.Space.s)

                    section("Privacy") {
                        if ads.privacyOptionsRequired {
                            row("Ad privacy choices", symbol: "hand.raised") { ads.presentPrivacyOptions() }
                            MTHairline()
                        }
                        link("Privacy policy", symbol: "lock", url: AppInfo.privacyURL)
                        Text("Ads are shown by Google AdMob. Your videos, photos and projects are never shared with them.")
                            .font(MT.Font.caption)
                            .foregroundStyle(MT.Palette.mist)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, MT.Space.s)
                    }

                    section("Help") {
                        link("Support", symbol: "questionmark.circle", url: AppInfo.supportURL)
                        MTHairline()
                        link("Email support@ecomswiftllc.com", symbol: "envelope", url: mailURL)
                        MTHairline()
                        row("Rate this app", symbol: "star") { rate() }
                    }

                    section("About") {
                        NavigationLink {
                            LicensesView()
                        } label: {
                            MTRow(title: "Open-source and font licences", symbol: "doc.text")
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
    }

    /// Opens the App Store review page once the app has an App Store id, otherwise Apple's rating prompt.
    private func rate() {
        if let url = AppInfo.writeReviewURL() {
            openURL(url)
        } else {
            requestReview()
        }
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
        Button(action: action) { MTRow(title: title, symbol: symbol, value: value) }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
    }

    private func link(_ title: String, symbol: String, url: URL) -> some View {
        Link(destination: url) { MTRow(title: title, symbol: symbol, external: true) }
            .accessibilityHint(Text(url.scheme == "mailto" ? "Opens Mail" : "Opens in Safari"))
            .hoverEffect(.highlight)
    }
}

/// Licences: bundled fonts (SIL Open Font License), the Google Mobile Ads and UMP SDKs, and sample footage credits.
struct LicensesView: View {
    private let fonts = FontCatalog.bundled
    private let credits = LicensesView.sampleCredits()
    private let oflText = LicensesView.bundledText(["OFL", "OFL-1.1", "LICENSE-OFL"])

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MT.Space.l) {
                MTHeader(title: "Licences", subtitle: "Montara is built with these fonts, libraries and sample clips. Thank you to their authors.", size: 28)
                    .padding(.top, MT.Space.s)
                if !fonts.isEmpty {
                    card(title: "Fonts") {
                        ForEach(fonts) { font in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(font.family).font(Font(FontCatalog.font(font.id, size: 17) as CTFont)).foregroundStyle(MT.Palette.pearl)
                                Text(font.licence.isEmpty ? "SIL Open Font License 1.1" : font.licence)
                                    .font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Text("These fonts are used under the SIL Open Font License, Version 1.1. They may be used, studied, modified and redistributed freely, as long as they are not sold by themselves.")
                            .font(MT.Font.caption).foregroundStyle(MT.Palette.mist).fixedSize(horizontal: false, vertical: true)
                        if let oflText {
                            DisclosureGroup("Full licence text") {
                                Text(oflText).font(MT.Font.caption).foregroundStyle(MT.Palette.mist)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            .tint(MT.Palette.iris)
                        }
                    }
                }
                card(title: "Google Mobile Ads SDK") {
                    Text("Shows the ads that keep Montara free. Copyright Google LLC. Used under the Google Mobile Ads SDK terms.")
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

    private func card<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: MT.Space.s) {
            MTSectionTitle(text: title)
            content()
        }
        .padding(MT.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .mtCard(radius: MT.Radius.tile)
    }

    /// Lines of Samples/credits.md (headings and list markers removed), when the build has it.
    static func sampleCredits(bundle: Bundle = .main) -> [String] {
        let url = SampleProject.url(for: "credits.md", bundle: bundle) ?? SampleProject.url(for: "credits.txt", bundle: bundle)
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { line in
                var l = line
                while l.hasPrefix("#") || l.hasPrefix("-") || l.hasPrefix("*") { l = String(l.dropFirst()).trimmingCharacters(in: .whitespaces) }
                return l.replacingOccurrences(of: "**", with: "")
            }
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
