import Foundation

extension Placement {
    /// The transform at `time` seconds from the item's start. Before the first keyframe the first value holds, after
    /// the last keyframe the last value holds; between two keyframes the earlier keyframe's easing is used.
    func transform(at time: Double) -> Transform2D {
        guard !keyframes.isEmpty else { return base }
        let frames = keyframes.sorted { $0.time < $1.time }
        if time <= frames[0].time { return frames[0].value }
        guard let last = frames.last else { return base }
        if time >= last.time { return last.value }
        for i in 0..<(frames.count - 1) {
            let a = frames[i], b = frames[i + 1]
            if time >= a.time && time <= b.time {
                let span = b.time - a.time
                guard span > TimeMath.epsilon else { return b.value }
                let t = a.easing.apply((time - a.time) / span)
                return a.value.interpolated(to: b.value, t)
            }
        }
        return last.value
    }

    /// Adds a keyframe at `time` with `value`, or replaces the one already within half a frame of it.
    /// The first keyframe added to an item without keyframes also keeps the current look at time 0, so adding one
    /// keyframe in the middle of a clip does not make the start jump.
    mutating func setKeyframe(at time: Double, value: Transform2D, easing: Easing = .easeInOut) {
        let t = TimeMath.quantize(max(0, time))
        if keyframes.isEmpty && t > TimeMath.epsilon {
            keyframes.append(TransformKeyframe(time: 0, value: base, easing: easing))
        }
        if let i = keyframes.firstIndex(where: { abs($0.time - t) < TimeMath.epsilon }) {
            keyframes[i].value = value
        } else {
            keyframes.append(TransformKeyframe(time: t, value: value, easing: easing))
        }
        keyframes.sort { $0.time < $1.time }
    }

    mutating func removeKeyframe(near time: Double) {
        keyframes.removeAll { abs($0.time - time) < TimeMath.epsilon }
        if keyframes.count == 1 {
            base = keyframes[0].value
            keyframes.removeAll()
        }
    }

    func keyframe(near time: Double, tolerance: Double = TimeMath.epsilon) -> TransformKeyframe? {
        keyframes.first { abs($0.time - time) <= tolerance }
    }

    /// Edits the value at `time`: updates the keyframe there, adds one when keyframes are in use, or changes `base`.
    mutating func edit(at time: Double, _ change: (inout Transform2D) -> Void) {
        if keyframes.isEmpty {
            change(&base)
        } else {
            var value = transform(at: time)
            change(&value)
            setKeyframe(at: time, value: value)
        }
    }

    /// Keeps keyframes inside 0...duration (after a trim or speed change); drops ones that fall outside.
    mutating func clampKeyframes(to duration: Double) {
        keyframes = keyframes.filter { $0.time <= duration + TimeMath.epsilon }
        if keyframes.count == 1 {
            base = keyframes[0].value
            keyframes.removeAll()
        }
    }

    /// Shifts keyframe times (used when the start of an item is trimmed).
    mutating func shiftKeyframes(by delta: Double) {
        guard !keyframes.isEmpty else { return }
        let atZero = transform(at: delta)
        keyframes = keyframes.map { var k = $0; k.time -= delta; return k }.filter { $0.time >= -TimeMath.epsilon }
        if keyframes.first.map({ $0.time > TimeMath.epsilon }) ?? true {
            keyframes.insert(TransformKeyframe(time: 0, value: atZero), at: 0)
        }
        if keyframes.count == 1 {
            base = keyframes[0].value
            keyframes.removeAll()
        }
    }
}

enum VolumeEnvelope {
    /// Volume multiplier at `time` (seconds from the clip start) for a clip of `duration` seconds:
    /// base volume x fade in x fade out. Muted clips return 0.
    static func level(at time: Double, duration: Double, volume: Double, muted: Bool, fadeIn: Double, fadeOut: Double) -> Double {
        if muted { return 0 }
        var level = volume.clamped(0, 1)
        if fadeIn > TimeMath.epsilon && time < fadeIn {
            level *= (time / fadeIn).clamped(0, 1)
        }
        if fadeOut > TimeMath.epsilon && time > duration - fadeOut {
            level *= ((duration - time) / fadeOut).clamped(0, 1)
        }
        return level
    }

    /// Sample times for building an audio mix ramp: the ends and a point every `step` seconds inside the fades.
    static func sampleTimes(duration: Double, fadeIn: Double, fadeOut: Double, step: Double = 0.1) -> [Double] {
        var times: Set<Double> = [0, duration]
        func addRange(_ a: Double, _ b: Double) {
            guard b > a else { return }
            var t = a
            while t < b { times.insert(TimeMath.quantize(t)); t += step }
            times.insert(TimeMath.quantize(b))
        }
        if fadeIn > 0 { addRange(0, min(fadeIn, duration)) }
        if fadeOut > 0 { addRange(max(0, duration - fadeOut), duration) }
        return times.filter { $0 >= 0 && $0 <= duration }.sorted()
    }
}
