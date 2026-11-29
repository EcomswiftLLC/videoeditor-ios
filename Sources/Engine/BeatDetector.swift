import Foundation

/// "Detect beats": places markers at loudness peaks (onsets in the energy flux of the waveform). It finds
/// where the sound gets suddenly louder, which matches drum hits and strong beats in most music; it is not a
/// tempo tracker.
enum BeatDetector {
    /// Onset times in seconds from the start of the peaks array.
    /// - Parameters:
    ///   - minSpacing: markers are at least this far apart (seconds).
    ///   - sensitivity: 0 (only the strongest hits) ... 1 (more markers).
    static func detect(peaks: [Float], peaksPerSecond: Double, minSpacing: Double = 0.3, sensitivity: Double = 0.5) -> [Double] {
        let n = peaks.count
        guard n >= 4, peaksPerSecond > 0 else { return [] }
        let env = peaks.map { Double($0) }
        let maxEnv = env.max() ?? 0
        guard maxEnv > 0.01 else { return [] }
        // Positive change in loudness from one bucket to the next.
        var flux = [Double](repeating: 0, count: n)
        for i in 1..<n { flux[i] = max(0, env[i] - env[i - 1]) }
        let window = max(2, Int(peaksPerSecond * 0.5))
        let k = 1.6 - sensitivity.clamped(0, 1) * 1.1
        let floor = maxEnv * (0.12 - 0.08 * sensitivity.clamped(0, 1))
        let spacing = max(1, Int((minSpacing * peaksPerSecond).rounded()))
        // Running sums for a centred mean and deviation of the flux.
        var prefix = [Double](repeating: 0, count: n + 1)
        var prefixSq = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { prefix[i + 1] = prefix[i] + flux[i]; prefixSq[i + 1] = prefixSq[i] + flux[i] * flux[i] }
        var beats: [Int] = []
        for i in 1..<n {
            let lo = max(0, i - window), hi = min(n, i + window + 1)
            let count = Double(hi - lo)
            let mean = (prefix[hi] - prefix[lo]) / count
            let variance = max(0, (prefixSq[hi] - prefixSq[lo]) / count - mean * mean)
            let threshold = mean + k * variance.squareRoot()
            let isPeak = flux[i] > threshold && flux[i] >= flux[i - 1] && (i + 1 >= n || flux[i] >= flux[i + 1])
            guard isPeak, env[i] > floor, flux[i] > maxEnv * 0.05 else { continue }
            if let last = beats.last, i - last < spacing {
                if flux[i] > flux[last] { beats[beats.count - 1] = i }
                continue
            }
            beats.append(i)
        }
        // A bucket covers [i, i + 1) / peaksPerSecond: its start is where the sound got louder.
        return beats.map { TimeMath.quantize(Double($0) / peaksPerSecond) }
    }

    /// Beat times (source seconds) for an audio or video file.
    static func detectBeats(in url: URL, cache: WaveformCache = .shared, minSpacing: Double = 0.3, sensitivity: Double = 0.5) async throws -> [Double] {
        let w = try await cache.waveform(for: url)
        return detect(peaks: w.peaks, peaksPerSecond: w.peaksPerSecond, minSpacing: minSpacing, sensitivity: sensitivity)
    }
}
