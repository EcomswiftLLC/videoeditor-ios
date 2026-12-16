import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// A video chosen in the Photos picker, copied into the app's temporary folder so it can be read at any time.
struct ToolMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            ToolMovie(url: try ToolImport.copy(received.file))
        }
    }
}

/// Getting files into the Compress and Convert tools: copies, drag and drop, and the Photos failure message.
enum ToolImport {
    /// Copies a file (also a security-scoped one) into `folder`, keeping its name.
    static func copy(_ source: URL, into folder: URL = ToolWorkspace.importsFolder, name: String? = nil) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let target = ToolWorkspace.slot(fileName: name ?? source.lastPathComponent, in: folder)
        try FileManager.default.copyItem(at: source, to: target)
        return target
    }

    /// Items dropped on a tool (iPad drag and drop from Files, Photos, Safari and other apps). A dropped file can take a
    /// while to arrive, so `onFile` runs once per item: the copy, or nil when it could not be read.
    @MainActor
    static func handleDrop(_ providers: [NSItemProvider], onFile: @escaping @MainActor (URL?) -> Void) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.item.identifier) {
            accepted = true
            provider.loadFileRepresentation(forTypeIdentifier: UTType.item.identifier) { url, _ in
                // The system deletes the provided file when this closure returns, so copy it first.
                let made = url.flatMap { try? copy($0) }
                Task { @MainActor in onFile(made) }
            }
        }
        return accepted
    }

    /// The message shown when some or all chosen Photos items could not be loaded. Nil when all loaded.
    static func photosFailureMessage(failed: Int, of total: Int) -> String? {
        guard failed > 0, total > 0 else { return nil }
        if failed >= total {
            return total == 1
                ? "The video couldn't be loaded from Photos. If it is in iCloud, wait for it to download and try again."
                : "The videos couldn't be loaded from Photos. If they are in iCloud, wait for them to download and try again."
        }
        return "\(failed) of \(total) videos couldn't be loaded from Photos, so only the others were added. If they are in iCloud, wait for them to download and try again."
    }
}
