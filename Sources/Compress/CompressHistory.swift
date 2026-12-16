import Foundation

struct CompressHistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var name: String
    var originalBytes: Int64
    var outputBytes: Int64
}

/// The last compressions and the running total of space saved. Kept on the device only.
final class CompressHistory: ObservableObject {
    static let shared = CompressHistory()
    static let keptEntries = 30
    private static let entriesKey = "mt.compress.history"
    private static let totalKey = "mt.compress.totalSaved"

    private let defaults: UserDefaults
    @Published private(set) var entries: [CompressHistoryEntry] = []
    @Published private(set) var totalSavedBytes: Int64 = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.entriesKey),
           let decoded = try? JSONDecoder().decode([CompressHistoryEntry].self, from: data) {
            entries = decoded
        }
        totalSavedBytes = Int64(defaults.double(forKey: Self.totalKey))
    }

    func record(_ result: CompressionResult) {
        let entry = CompressHistoryEntry(date: Date(), name: result.sourceName,
                                         originalBytes: result.originalBytes, outputBytes: result.outputBytes)
        entries.insert(entry, at: 0)
        if entries.count > Self.keptEntries { entries = Array(entries.prefix(Self.keptEntries)) }
        totalSavedBytes += result.savedBytes
        persist()
    }

    func reset() {
        entries = []
        totalSavedBytes = 0
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.entriesKey) }
        defaults.set(Double(totalSavedBytes), forKey: Self.totalKey)
    }
}
