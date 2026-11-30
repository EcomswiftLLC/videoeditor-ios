import Foundation

/// Where a main-track clip sits on the timeline.
struct MainSlot: Equatable {
    let index: Int
    let clipID: UUID
    let start: Double
    let duration: Double
    /// Seconds this clip overlaps the clip before it (its effective transition length; 0 when none).
    let overlapIn: Double
    var end: Double { start + duration }
}

/// What is selected in the editor.
enum Selection: Equatable, Hashable {
    case main(UUID)
    case overlay(UUID)
    case audio(UUID)

    var id: UUID {
        switch self {
        case .main(let id), .overlay(let id), .audio(let id): return id
        }
    }
}

/// Timeline maths. Pure functions over the model, shared by the composition builder, the UI and the tests.
enum Timeline {
    /// A transition can use at most half of each neighbouring clip, so two transitions never overlap.
    static func effectiveTransition(previous: Clip, current: Clip) -> Double {
        guard let t = current.transitionIn else { return 0 }
        let limit = min(previous.timelineDuration, current.timelineDuration) / 2
        let d = min(t.duration.clamped(Transition.minDuration, Transition.maxDuration), limit)
        // Rounded down to the time grid, so clip i and clip i + 2 can never overlap by one tick.
        let q = (d * Double(TimeMath.timescale) + 1e-9).rounded(.down) / Double(TimeMath.timescale)
        return q >= Transition.minDuration - 1e-9 ? q : 0
    }

    static func mainLayout(_ clips: [Clip]) -> [MainSlot] {
        var slots: [MainSlot] = []
        var cursor = 0.0
        for (i, clip) in clips.enumerated() {
            let duration = TimeMath.quantize(clip.timelineDuration)
            let overlap = i == 0 ? 0 : effectiveTransition(previous: clips[i - 1], current: clip)
            let start = TimeMath.quantize(max(0, cursor - overlap))
            slots.append(MainSlot(index: i, clipID: clip.id, start: start, duration: duration, overlapIn: overlap))
            cursor = start + duration
        }
        return slots
    }

    static func mainDuration(_ clips: [Clip]) -> Double {
        mainLayout(clips).last?.end ?? 0
    }

    static func duration(of project: Project) -> Double {
        let main = mainDuration(project.mainTrack)
        let overlays = project.overlays.map(\.end).max() ?? 0
        let audio = project.audio.map(\.end).max() ?? 0
        return max(main, overlays, audio)
    }

    /// Index of the main clip showing at `time`. In a transition the incoming clip wins. Nil past the end.
    static func mainIndex(at time: Double, in clips: [Clip]) -> Int? {
        let slots = mainLayout(clips)
        for slot in slots.reversed() where time >= slot.start - TimeMath.epsilon && time < slot.end - TimeMath.epsilon {
            return slot.index
        }
        if let last = slots.last, abs(time - last.end) <= TimeMath.epsilon { return last.index }
        return nil
    }

    static func slot(for clipID: UUID, in clips: [Clip]) -> MainSlot? {
        mainLayout(clips).first { $0.clipID == clipID }
    }

    /// Lowest lane where `[start, start + duration)` overlaps nothing.
    static func freeLane(start: Double, duration: Double, occupied: [(lane: Int, start: Double, end: Double)], excluding: Int? = nil) -> Int {
        let end = start + duration
        var lane = 0
        while occupied.contains(where: { $0.lane == lane && $0.start < end - TimeMath.epsilon && $0.end > start + TimeMath.epsilon }) {
            lane += 1
        }
        return lane
    }

    /// Every edge and marker an edit can snap to: clip edges, item edges, beat markers and the playhead.
    static func snapPoints(in project: Project, playhead: Double?, excluding id: UUID?) -> [Double] {
        var points: [Double] = [0]
        for slot in mainLayout(project.mainTrack) where slot.clipID != id { points += [slot.start, slot.end] }
        for o in project.overlays where o.id != id { points += [o.start, o.end] }
        for a in project.audio where a.id != id { points += [a.start, a.end] + a.timelineBeats }
        if let playhead { points.append(playhead) }
        return Array(Set(points.map(TimeMath.quantize))).sorted()
    }

    /// The nearest point within `tolerance`, or the value itself.
    static func snap(_ value: Double, to points: [Double], tolerance: Double) -> (value: Double, snapped: Bool) {
        guard let nearest = points.min(by: { abs($0 - value) < abs($1 - value) }), abs(nearest - value) <= tolerance else {
            return (value, false)
        }
        return (nearest, true)
    }
}

// MARK: - Clip source maths

extension Clip {
    /// Source seconds consumed after `timelineOffset` seconds of playback (handles speed curves).
    func sourceOffset(forTimelineOffset timelineOffset: Double) -> Double {
        if isPhoto { return timelineOffset.clamped(0, sourceDuration) }
        var remaining = max(0, timelineOffset)
        var consumed = 0.0
        for segment in speed.segments(forSource: sourceDuration) {
            let segTimeline = segment.length / segment.rate
            if remaining <= segTimeline {
                return min(sourceDuration, consumed + remaining * segment.rate)
            }
            remaining -= segTimeline
            consumed += segment.length
        }
        return sourceDuration
    }

    /// The range to read from `playbackMediaID`. For a reversed clip the range is mirrored inside the reversed copy.
    func playbackSourceRange(mediaDuration: Double) -> (start: Double, duration: Double) {
        guard reversed, reversedMediaID != nil, !isPhoto else { return (sourceStart, sourceDuration) }
        let mirroredStart = max(0, mediaDuration - (sourceStart + sourceDuration))
        return (mirroredStart, sourceDuration)
    }

    /// Splits at `timelineOffset` from the clip's start. Returns nil when either part would be shorter than the minimum.
    /// A speed curve cannot be cut in two, so both parts keep the curve's average speed instead.
    func split(atTimelineOffset offset: Double) -> (Clip, Clip)? {
        let total = timelineDuration
        let o = TimeMath.quantize(offset)
        guard o >= TimeMath.minimumDuration, total - o >= TimeMath.minimumDuration else { return nil }
        var base = self
        if base.speed.curve != nil {
            let average = sourceDuration / max(total, TimeMath.epsilon)
            base.speed.curve = nil
            base.speed.rate = average.clamped(SpeedSetting.minRate, SpeedSetting.maxRate)
        }
        let src = base.sourceOffset(forTimelineOffset: o)
        var left = base, right = base
        right.id = UUID()
        if isPhoto {
            left.sourceDuration = o
            right.sourceDuration = total - o
        } else if reversed {
            // Playback runs from the source end backwards: the first part shows the later source.
            left.sourceStart = sourceStart + sourceDuration - src
            left.sourceDuration = src
            right.sourceStart = sourceStart
            right.sourceDuration = sourceDuration - src
        } else {
            left.sourceDuration = src
            right.sourceStart = sourceStart + src
            right.sourceDuration = sourceDuration - src
        }
        left.audio.fadeOut = 0
        right.audio.fadeIn = 0
        right.transitionIn = nil
        left.placement.clampKeyframes(to: o)
        if !placement.keyframes.isEmpty {
            left.placement.setKeyframe(at: o, value: placement.transform(at: o), easing: .linear)
        }
        right.placement.shiftKeyframes(by: o)
        left.audio.keyframes = audio.keyframes.filter { $0.time <= o }
        right.audio.keyframes = audio.keyframes.filter { $0.time >= o }.map { var k = $0; k.time -= o; return k }
        return (left, right)
    }

    /// Trims by timeline seconds at either edge (positive start delta shortens from the left, positive end delta
    /// lengthens to the right). Keeps the source inside the media and the clip at least the minimum length.
    func trimmed(startDelta: Double, endDelta: Double, mediaDuration: Double) -> Clip {
        var c = self
        if speed.curve != nil {
            let average = sourceDuration / max(timelineDuration, TimeMath.epsilon)
            c.speed.curve = nil
            c.speed.rate = average.clamped(SpeedSetting.minRate, SpeedSetting.maxRate)
        }
        let rate = isPhoto ? 1 : c.speed.rate
        if isPhoto {
            let newDuration = (sourceDuration - startDelta + endDelta).clamped(TimeMath.minimumDuration, 3600)
            c.sourceDuration = TimeMath.quantize(newDuration)
            if startDelta != 0 { c.placement.shiftKeyframes(by: sourceDuration - newDuration + endDelta) }
            c.placement.clampKeyframes(to: c.sourceDuration)
            return c
        }
        let minSource = TimeMath.minimumDuration * rate
        // Work in "visible" source order (reversed clips show the source end first).
        var visibleStart = reversed ? mediaDuration - (sourceStart + sourceDuration) : sourceStart
        var visibleDuration = sourceDuration
        let maxEnd = mediaDuration
        let startSource = (startDelta * rate)
        let newStart = (visibleStart + startSource).clamped(0, visibleStart + visibleDuration - minSource)
        visibleDuration -= (newStart - visibleStart)
        let appliedStartTimeline = (newStart - visibleStart) / rate
        visibleStart = newStart
        let newEnd = (visibleStart + visibleDuration + endDelta * rate).clamped(visibleStart + minSource, maxEnd)
        visibleDuration = newEnd - visibleStart
        c.sourceDuration = TimeMath.quantize(visibleDuration)
        c.sourceStart = TimeMath.quantize(reversed ? mediaDuration - (visibleStart + visibleDuration) : visibleStart)
        if abs(appliedStartTimeline) > TimeMath.epsilon {
            c.placement.shiftKeyframes(by: appliedStartTimeline)
            c.audio.keyframes = c.audio.keyframes.map { var k = $0; k.time -= appliedStartTimeline; return k }.filter { $0.time >= 0 }
        }
        c.placement.clampKeyframes(to: c.timelineDuration)
        c.audio.keyframes = c.audio.keyframes.filter { $0.time <= c.timelineDuration + TimeMath.epsilon }
        return c
    }

    /// Sets a constant speed and rescales keyframe times so animations keep their place in the footage.
    mutating func setSpeed(rate: Double, curve: SpeedCurve? = nil) {
        let oldDuration = timelineDuration
        speed.rate = rate.clamped(SpeedSetting.minRate, SpeedSetting.maxRate)
        speed.curve = curve
        // Never faster than the shortest clip the timeline allows (a 0.2 s clip at 4x would last 0.05 s: too short to
        // select, trim or cut cleanly). Short clips get the fastest constant speed that still fits.
        if !isPhoto, timelineDuration < TimeMath.minimumDuration - 1e-9 {
            speed.curve = nil
            speed.rate = min(speed.rate, sourceDuration / TimeMath.minimumDuration).clamped(SpeedSetting.minRate, SpeedSetting.maxRate)
        }
        let newDuration = timelineDuration
        guard oldDuration > TimeMath.epsilon else { return }
        let factor = newDuration / oldDuration
        placement.keyframes = placement.keyframes.map { var k = $0; k.time = TimeMath.quantize(k.time * factor); return k }
        audio.keyframes = audio.keyframes.map { var k = $0; k.time = TimeMath.quantize(k.time * factor); return k }
        audio.fadeIn = min(audio.fadeIn, newDuration / 2)
        audio.fadeOut = min(audio.fadeOut, newDuration / 2)
    }
}
