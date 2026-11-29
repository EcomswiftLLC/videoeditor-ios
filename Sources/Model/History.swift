import Foundation

/// Undo and redo for the whole project. Projects are small value types (media lives in files), so each step keeps a
/// full copy: simple, exact, and nothing can drift between "do" and "undo".
struct EditHistory {
    struct Step {
        let project: Project
        let label: String
    }

    static let limit = 200

    private(set) var past: [Step] = []
    private(set) var future: [Step] = []
    /// Label and time of the last recorded step, so a continuous gesture (dragging a slider) becomes one step.
    private var lastCoalesceKey: String?
    private var lastRecordedAt: Date = .distantPast

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var undoLabel: String? { past.last?.label }
    var redoLabel: String? { future.last?.label }

    /// Records `before` as the state to return to. With a `coalesceKey`, repeated changes within `window` seconds
    /// under the same key collapse into the first one.
    mutating func record(_ before: Project, label: String, coalesceKey: String? = nil, now: Date = Date(), window: TimeInterval = 1.0) {
        if let key = coalesceKey, key == lastCoalesceKey, now.timeIntervalSince(lastRecordedAt) < window, !past.isEmpty {
            lastRecordedAt = now
            future.removeAll()
            return
        }
        past.append(Step(project: before, label: label))
        if past.count > Self.limit { past.removeFirst(past.count - Self.limit) }
        future.removeAll()
        lastCoalesceKey = coalesceKey
        lastRecordedAt = now
    }

    /// Returns the project to show after undoing, given the current one.
    mutating func undo(current: Project) -> Project? {
        guard let step = past.popLast() else { return nil }
        future.append(Step(project: current, label: step.label))
        lastCoalesceKey = nil
        return step.project
    }

    mutating func redo(current: Project) -> Project? {
        guard let step = future.popLast() else { return nil }
        past.append(Step(project: current, label: step.label))
        lastCoalesceKey = nil
        return step.project
    }

    /// Ends any coalescing, so the next change is its own step.
    mutating func breakCoalescing() { lastCoalesceKey = nil }

    mutating func clear() {
        past.removeAll()
        future.removeAll()
        lastCoalesceKey = nil
    }
}
