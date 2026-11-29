import Foundation
import UIKit
import CoreText

/// One font the text tool offers.
struct FontEntry: Identifiable, Equatable, Decodable {
    let id: String
    let family: String
    /// PostScript name for bundled fonts; empty for system fonts.
    let postScriptName: String
    let displayName: String
    /// File name in the app bundle (bundled fonts only).
    let file: String
    /// Licence name, e.g. "SIL Open Font License 1.1" (bundled fonts) or "Apple system font".
    let licence: String

    var isSystem: Bool { id.hasPrefix("system-") }

    enum CodingKeys: String, CodingKey { case id, family, postScriptName, displayName, file, licence, license }

    init(id: String, family: String, postScriptName: String, displayName: String, file: String, licence: String) {
        self.id = id; self.family = family; self.postScriptName = postScriptName
        self.displayName = displayName; self.file = file; self.licence = licence
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        family = (try? c.decode(String.self, forKey: .family)) ?? ""
        postScriptName = (try? c.decode(String.self, forKey: .postScriptName)) ?? ""
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? family
        file = (try? c.decode(String.self, forKey: .file)) ?? ""
        licence = (try? c.decode(String.self, forKey: .licence)) ?? (try? c.decode(String.self, forKey: .license)) ?? ""
    }
}

/// System fonts plus the bundled open-licence fonts listed in `Sources/Resources/Fonts/fonts.json`
/// (`[{id, family, postScriptName, displayName, file, licence}]`). Thread safe.
enum FontCatalog {
    static let systemFonts: [FontEntry] = [
        FontEntry(id: "system-regular", family: "SF Pro", postScriptName: "", displayName: "Classic", file: "", licence: "Apple system font"),
        FontEntry(id: "system-bold", family: "SF Pro", postScriptName: "", displayName: "Bold", file: "", licence: "Apple system font"),
        FontEntry(id: "system-serif", family: "New York", postScriptName: "", displayName: "Serif", file: "", licence: "Apple system font"),
        FontEntry(id: "system-rounded", family: "SF Pro Rounded", postScriptName: "", displayName: "Rounded", file: "", licence: "Apple system font"),
        FontEntry(id: "system-mono", family: "SF Mono", postScriptName: "", displayName: "Mono", file: "", licence: "Apple system font"),
    ]

    /// Every font, system first, then bundled fonts in manifest order.
    static let all: [FontEntry] = systemFonts + bundled

    /// Bundled fonts from the manifest whose font could actually be loaded.
    static let bundled: [FontEntry] = {
        let entries = loadManifest()
        return entries.filter { entry in
            if UIFont(name: entry.postScriptName, size: 12) != nil { return true }
            return register(entry) && UIFont(name: entry.postScriptName, size: 12) != nil
        }
    }()

    static func entry(_ id: String) -> FontEntry? { all.first { $0.id == id } }

    /// The font for an id at a point size. Unknown ids fall back to the bold system font.
    static func font(_ id: String, size: CGFloat) -> UIFont {
        let s = max(1, size)
        switch id {
        case "system-regular": return .systemFont(ofSize: s, weight: .regular)
        case "system-bold": return .systemFont(ofSize: s, weight: .bold)
        case "system-serif": return designed(.serif, size: s, weight: .semibold)
        case "system-rounded": return designed(.rounded, size: s, weight: .bold)
        case "system-mono": return designed(.monospaced, size: s, weight: .medium)
        default:
            if let e = bundled.first(where: { $0.id == id }), let f = UIFont(name: e.postScriptName, size: s) { return f }
            return .systemFont(ofSize: s, weight: .bold)
        }
    }

    private static func designed(_ design: UIFontDescriptor.SystemDesign, size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let d = base.fontDescriptor.withDesign(design) else { return base }
        return UIFont(descriptor: d, size: size)
    }

    static func manifestURL(bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: "fonts", withExtension: "json", subdirectory: "Fonts")
            ?? bundle.url(forResource: "fonts", withExtension: "json")
    }

    static func loadManifest(bundle: Bundle = .main) -> [FontEntry] {
        guard let url = manifestURL(bundle: bundle), let data = try? Data(contentsOf: url) else { return [] }
        return parseManifest(data)
    }

    /// Accepts a bare array or `{"fonts": [...]}`.
    static func parseManifest(_ data: Data) -> [FontEntry] {
        struct Wrapped: Decodable { let fonts: [FontEntry] }
        if let list = try? JSONDecoder().decode([FontEntry].self, from: data) { return list.filter { !$0.postScriptName.isEmpty } }
        if let w = try? JSONDecoder().decode(Wrapped.self, from: data) { return w.fonts.filter { !$0.postScriptName.isEmpty } }
        return []
    }

    /// Fonts are normally registered by UIAppFonts in Info.plist; this covers a font missing from that list.
    private static func register(_ entry: FontEntry, bundle: Bundle = .main) -> Bool {
        guard !entry.file.isEmpty else { return false }
        let name = (entry.file as NSString).deletingPathExtension
        let ext = (entry.file as NSString).pathExtension
        guard let url = bundle.url(forResource: name, withExtension: ext, subdirectory: "Fonts")
                ?? bundle.url(forResource: name, withExtension: ext) else { return false }
        var error: Unmanaged<CFError>?
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
    }
}
