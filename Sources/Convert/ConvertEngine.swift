import Foundation

/// One conversion, ready to run: a source, a spec, the plan that was chosen for it and where the result goes.
struct ConvertJob {
    let id: UUID
    let source: URL
    let probe: ConvertProbe
    let spec: ConvertSpec
    let plan: ConversionPlan
    let output: URL
}

struct ConvertProgress: Equatable {
    /// 0...1 of the output duration written so far.
    var fraction: Double
    /// Encoding speed relative to real time, when known (2.0 means twice as fast as playback).
    var speed: Double?
}

/// An engine turns a `ConvertJob` into a file. Both engines (Apple's frameworks and FFmpeg) conform, so the queue never
/// cares which one runs. Cancel by cancelling the Swift task that calls `run`.
protocol ConvertEngine: AnyObject {
    var kind: EngineKind { get }
    func probe(url: URL) async throws -> ConvertProbe
    func run(_ job: ConvertJob, progress: @escaping @Sendable (ConvertProgress) -> Void) async throws
}

/// Thread-safe cancel flag used by the pumps that copy sample buffers on background queues.
final class ConvertCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    func cancel() {
        lock.lock(); value = true; lock.unlock()
    }
}
