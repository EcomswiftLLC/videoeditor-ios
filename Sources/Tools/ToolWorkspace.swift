import Foundation

/// Temporary files of the Compress and Convert tools: copies of the chosen files and the finished results, until the
/// person saves or shares them. Cleared when a tool is closed and again at the next launch.
enum ToolWorkspace {
    static var root: URL { make(FileManager.default.temporaryDirectory.appendingPathComponent("Tools", isDirectory: true)) }
    static var importsFolder: URL { make(root.appendingPathComponent("Imports", isDirectory: true)) }
    static var exportsFolder: URL { make(root.appendingPathComponent("Results", isDirectory: true)) }
    /// Files handed over by another app ("Open in Montara"), kept apart so closing a tool cannot delete them first.
    static var inboxFolder: URL { make(FileManager.default.temporaryDirectory.appendingPathComponent("ToolInbox", isDirectory: true)) }

    private static func make(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A fresh place inside `folder` with a safe, readable file name, so two files may share a name.
    static func slot(fileName: String, in folder: URL) -> URL {
        let own = make(folder.appendingPathComponent(UUID().uuidString, isDirectory: true))
        return own.appendingPathComponent(safeName(fileName))
    }

    static func importSlot(fileName: String) -> URL { slot(fileName: fileName, in: importsFolder) }
    static func newOutputURL(fileName: String) -> URL { slot(fileName: fileName, in: exportsFolder) }

    static func safeName(_ fileName: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = fileName.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "File" : String(cleaned.suffix(120))
    }

    /// Removes the tools' copies and results. Originals in Photos and Files are never touched.
    static func clear() {
        try? FileManager.default.removeItem(at: root)
    }

    /// At launch nothing from an earlier session is being saved or shared any more.
    static func clearAtLaunch() {
        clear()
        try? FileManager.default.removeItem(at: inboxFolder)
    }

    /// Space the tools' temporary files take now.
    static func usedBytes() -> Int64 {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in files {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}

/// Free space checks shared by the two tools.
enum ToolDisk {
    static func available(at url: URL = FileManager.default.temporaryDirectory) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? Int64.max
    }

    static func ensure(bytes: Int64, at url: URL) throws {
        if available(at: url) < bytes { throw CompressError.diskFull }
    }

    /// Throws `.diskFull` when the expected output (plus a safety margin) cannot fit.
    static func ensure(estimatedBytes: Int64?) throws {
        if available() < (estimatedBytes ?? 0) + 150 * 1024 * 1024 { throw ConversionError.diskFull }
    }
}

enum ToolFormat {
    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, value))
    }

    static func megabytes(_ bytes: Int64) -> Double { Double(bytes) / 1_000_000 }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
