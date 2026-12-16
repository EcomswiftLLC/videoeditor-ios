import Foundation
import SwiftUI
import UIKit

struct CompressItem: Identifiable, Equatable {
    var info: CompressSource
    var thumbnail: UIImage? = nil
    var id: UUID { info.id }
    static func == (l: CompressItem, r: CompressItem) -> Bool { l.info == r.info }
}

enum CompressState: Equatable {
    case waiting
    case running(fraction: Double, pass: Int)
    case done(CompressionResult)
    case failed(String)
    case cancelled
}

struct CompressQueueItem: Identifiable, Equatable {
    var item: CompressItem
    var state: CompressState = .waiting
    var id: UUID { item.id }
}

enum CompressScreen: Hashable {
    case setup
    case run
}

@MainActor
final class CompressModel: ObservableObject {
    static let maxItems = 20

    @Published var items: [CompressItem] = []
    @Published var settings = CompressionSettings()
    @Published var jobs: [CompressQueueItem] = []
    @Published var path: [CompressScreen] = []
    @Published var isLoading = false
    @Published var loadMessage: String?
    @Published var isRunning = false

    private var runTask: Task<Void, Never>?
    /// The single video the current trim was made for. A trim never carries over to another video.
    private var trimOwner: UUID?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    var results: [CompressionResult] {
        jobs.compactMap { if case .done(let r) = $0.state { return r } else { return nil } }
    }
    var failures: [(CompressQueueItem, String)] {
        jobs.compactMap { if case .failed(let m) = $0.state { return ($0, m) } else { return nil } }
    }
    var totalOriginal: Int64 { results.reduce(0) { $0 + $1.originalBytes } }
    var totalOutput: Int64 { results.reduce(0) { $0 + $1.outputBytes } }

    // MARK: adding files

    func add(urls: [URL]) async {
        guard !urls.isEmpty else { return }
        isLoading = true
        loadMessage = nil
        var problems: [String] = []
        for url in urls {
            if items.count >= Self.maxItems {
                problems.append("You can add up to \(Self.maxItems) videos at once.")
                break
            }
            do {
                let info = try await CompressProbe.load(url: url)
                var item = CompressItem(info: info)
                item.thumbnail = await CompressThumbnailer.image(for: info, at: min(1, info.duration / 2), maxDimension: 480)
                items.append(item)
            } catch {
                let reason = CompressError.map(error).errorDescription ?? "Couldn't open it."
                problems.append("\(url.lastPathComponent): \(reason)")
            }
        }
        isLoading = false
        loadMessage = problems.isEmpty ? nil : problems.joined(separator: "\n")
        if !items.isEmpty, path.isEmpty { path = [.setup] }
        syncSettingsToItems()
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        if items.isEmpty { path = [] }
        syncSettingsToItems()
    }

    /// A trim belongs to one video. It is kept only while that same video is the only one in the list, so it is
    /// cleared when a second video is added, when the video is removed or replaced, and when the list starts over.
    /// A preset and the other settings stay as the person left them.
    private func syncSettingsToItems() {
        let single = items.count == 1 ? items[0].id : nil
        if single == nil || single != trimOwner {
            clearTrim()
        }
        trimOwner = single
    }

    private func clearTrim() {
        settings.trimStart = nil
        settings.trimEnd = nil
    }

    func applyPreset(_ preset: CompressionPreset) {
        settings = preset.apply(to: settings)
    }

    // MARK: running

    func start() {
        guard !items.isEmpty, !isRunning else { return }
        var s = settings
        if items.count > 1 { s.trimStart = nil; s.trimEnd = nil }
        jobs = items.map { CompressQueueItem(item: $0) }
        isRunning = true
        path.append(.run)
        UIApplication.shared.isIdleTimerDisabled = true
        beginBackground()
        let outDir = ToolWorkspace.exportsFolder
        runTask = Task { [weak self] in
            guard let self else { return }
            for index in self.jobs.indices {
                if Task.isCancelled {
                    self.markRemainingCancelled(from: index)
                    break
                }
                let job = self.jobs[index]
                self.jobs[index].state = .running(fraction: 0, pass: 1)
                do {
                    let result = try await CompressionRunner.run(info: job.item.info, settings: s, outputDirectory: outDir) { update in
                        Task { @MainActor [weak self] in
                            guard let self, index < self.jobs.count else { return }
                            if case .running = self.jobs[index].state {
                                self.jobs[index].state = .running(fraction: update.fraction, pass: update.pass)
                            }
                        }
                    }
                    self.jobs[index].state = .done(result)
                    CompressHistory.shared.record(result)
                } catch {
                    let mapped = CompressError.map(error)
                    if mapped == .cancelled || Task.isCancelled {
                        self.jobs[index].state = .cancelled
                        self.markRemainingCancelled(from: index + 1)
                        break
                    }
                    self.jobs[index].state = .failed(mapped.errorDescription ?? "Failed.")
                }
            }
            self.isRunning = false
            UIApplication.shared.isIdleTimerDisabled = false
            self.endBackground()
        }
    }

    private func markRemainingCancelled(from start: Int) {
        guard start < jobs.count else { return }
        for i in start..<jobs.count where jobs[i].state == .waiting { jobs[i].state = .cancelled }
    }

    func cancel() {
        runTask?.cancel()
    }

    #if DEBUG
    /// Waits for a running batch (used by tests and debug screens).
    func waitUntilFinished() async {
        await runTask?.value
    }
    #endif

    /// Back to the start. Temporary files are removed; saved videos in Photos or Files are untouched.
    func finish() {
        runTask?.cancel()
        jobs = []
        items = []
        path = []
        isRunning = false
        clearTrim()
        trimOwner = nil
        ToolWorkspace.clear()
    }

    func backToSetup() {
        if !isRunning { path = [.setup]; jobs = [] }
    }

    private func beginBackground() {
        endBackground()
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Montara compress") { [weak self] in
            Task { @MainActor in self?.endBackground() }
        }
    }

    private func endBackground() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
}
