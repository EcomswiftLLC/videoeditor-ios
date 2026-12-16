import SwiftUI

enum ConvertScreen: Hashable {
    case setup
    case progress
    case guide
}

/// Files another app handed to Montara ("Open in Montara"), waiting to be added to the Convert tool.
@MainActor
final class IncomingFiles: ObservableObject {
    static let shared = IncomingFiles()
    @Published private(set) var urls: [URL] = []

    /// Copies the file at once: access to it may end as soon as this call returns.
    @discardableResult
    func receive(_ url: URL) -> Bool {
        guard url.isFileURL, let copy = try? ToolImport.copy(url, into: ToolWorkspace.inboxFolder) else { return false }
        // iOS leaves its own copy in Documents/Inbox; it is not needed once ours exists.
        if url.deletingLastPathComponent().lastPathComponent == "Inbox" { try? FileManager.default.removeItem(at: url) }
        urls.append(copy)
        return true
    }

    func take() -> [URL] {
        let taken = urls
        urls = []
        return taken
    }
}

/// The Convert tool, opened from Home or by opening a media file with Montara: choose files, pick a format, convert,
/// save or share.
struct ConvertToolView: View {
    @StateObject private var queue: ConversionQueue
    @ObservedObject private var incoming = IncomingFiles.shared
    @State private var path: [ConvertScreen]
    private let close: () -> Void

    init(close: @escaping () -> Void) {
        _queue = StateObject(wrappedValue: ConversionQueue())
        _path = State(initialValue: [])
        self.close = close
    }

    #if DEBUG
    /// Screenshot runs only: opens the tool on a queue that already holds files or results.
    init(seeded: ConversionQueue, path: [ConvertScreen]) {
        _queue = StateObject(wrappedValue: seeded)
        _path = State(initialValue: path)
        close = {}
    }
    #endif

    var body: some View {
        NavigationStack(path: $path) {
            ConvertStartView(path: $path, close: {
                queue.removeAll()
                close()
            })
            .navigationDestination(for: ConvertScreen.self) { screen in
                switch screen {
                case .setup:
                    ConvertSetupView(onOpenGuide: { path.append(.guide) },
                                     onConvert: { if path.last != .progress { path.append(.progress) } })
                case .progress:
                    ConvertProgressView(onDone: {
                        queue.removeAll()
                        path.removeAll()
                    })
                case .guide:
                    FormatsGuideView()
                }
            }
        }
        .environmentObject(queue)
        .preferredColorScheme(.dark)
        .tint(MT.Palette.iris)
        .onAppear { addIncoming() }
        .onChangeCompat(of: incoming.urls) { addIncoming() }
        .onChangeCompat(of: path) { old, new in
            // Coming back from the results: the same files are ready for another format.
            if old.contains(.progress) && !new.contains(.progress) { queue.resetResults() }
            addIncoming()
        }
    }

    /// Files from other apps join the list once no conversion or unsaved result is on screen.
    private func addIncoming() {
        guard !incoming.urls.isEmpty, !queue.isRunning, !path.contains(.progress) else { return }
        for url in incoming.take() {
            queue.addLocal(url: url, displayName: url.lastPathComponent)
        }
        if !path.contains(.setup) { path = [.setup] }
    }
}
