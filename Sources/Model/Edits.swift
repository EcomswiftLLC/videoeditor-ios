import Foundation

/// Every edit the editor makes, as plain mutations of `Project`. Each returns false (and changes nothing) when it
/// cannot apply, so the caller does not record an undo step for it.
extension Project {
    static let defaultPhotoDuration = 3.0
    static let defaultTextDuration = 3.0

    // MARK: Lookup

    func mainIndex(of id: UUID) -> Int? { mainTrack.firstIndex { $0.id == id } }
    func overlayIndex(of id: UUID) -> Int? { overlays.firstIndex { $0.id == id } }
    func audioIndex(of id: UUID) -> Int? { audio.firstIndex { $0.id == id } }

    func contains(_ selection: Selection) -> Bool {
        switch selection {
        case .main(let id): return mainIndex(of: id) != nil
        case .overlay(let id): return overlayIndex(of: id) != nil
        case .audio(let id): return audioIndex(of: id) != nil
        }
    }

    /// Start and end on the timeline of a selected item.
    func range(of selection: Selection) -> (start: Double, end: Double)? {
        switch selection {
        case .main(let id):
            guard let slot = Timeline.slot(for: id, in: mainTrack) else { return nil }
            return (slot.start, slot.end)
        case .overlay(let id):
            guard let i = overlayIndex(of: id) else { return nil }
            return (overlays[i].start, overlays[i].end)
        case .audio(let id):
            guard let i = audioIndex(of: id) else { return nil }
            return (audio[i].start, audio[i].end)
        }
    }

    func mediaDuration(_ id: UUID) -> Double { asset(id)?.duration ?? 0 }

    /// A new clip for a media file: the whole video, or a photo for the default length.
    func makeClip(for asset: MediaAsset) -> Clip {
        if asset.kind == .photo {
            return Clip(mediaID: asset.id, sourceDuration: Project.defaultPhotoDuration, isPhoto: true)
        }
        return Clip(mediaID: asset.id, sourceDuration: TimeMath.quantize(max(asset.duration, TimeMath.minimumDuration)))
    }

    // MARK: Main track

    /// Inserts clips after the clip under `time` (or at the end), and returns the index of the first one.
    @discardableResult
    mutating func insertMain(_ clips: [Clip], at time: Double) -> Int {
        let index: Int
        if let i = Timeline.mainIndex(at: time, in: mainTrack) {
            let slot = Timeline.mainLayout(mainTrack)[i]
            index = time - slot.start < slot.duration / 2 ? i : i + 1
        } else {
            index = mainTrack.count
        }
        mainTrack.insert(contentsOf: clips, at: index)
        return index
    }

    mutating func appendMain(_ clips: [Clip]) {
        mainTrack.append(contentsOf: clips)
    }

    /// Splits the main clip under `time`. Returns the id of the new right-hand clip.
    @discardableResult
    mutating func splitMain(at time: Double) -> UUID? {
        guard let i = Timeline.mainIndex(at: time, in: mainTrack) else { return nil }
        let slot = Timeline.mainLayout(mainTrack)[i]
        guard let parts = mainTrack[i].split(atTimelineOffset: time - slot.start) else { return nil }
        mainTrack[i] = parts.0
        mainTrack.insert(parts.1, at: i + 1)
        return parts.1.id
    }

    mutating func deleteMain(_ id: UUID) -> Bool {
        guard let i = mainIndex(of: id) else { return false }
        mainTrack.remove(at: i)
        if i == 0, !mainTrack.isEmpty { mainTrack[0].transitionIn = nil }
        return true
    }

    @discardableResult
    mutating func duplicateMain(_ id: UUID) -> UUID? {
        guard let i = mainIndex(of: id) else { return nil }
        var copy = mainTrack[i]
        copy.id = UUID()
        copy.transitionIn = nil
        mainTrack.insert(copy, at: i + 1)
        return copy.id
    }

    mutating func moveMain(from source: Int, to destination: Int) -> Bool {
        guard mainTrack.indices.contains(source) else { return false }
        let target = destination.clamped(0, mainTrack.count - 1)
        guard target != source else { return false }
        let clip = mainTrack.remove(at: source)
        mainTrack.insert(clip, at: target)
        if !mainTrack.isEmpty { mainTrack[0].transitionIn = nil }
        return true
    }

    mutating func trimMain(_ id: UUID, startDelta: Double, endDelta: Double) -> Bool {
        guard let i = mainIndex(of: id) else { return false }
        let before = mainTrack[i]
        let mediaID = before.reversed ? (before.reversedMediaID ?? before.mediaID) : before.mediaID
        let trimmed = before.trimmed(startDelta: startDelta, endDelta: endDelta, mediaDuration: mediaDuration(mediaID))
        guard trimmed != before else { return false }
        mainTrack[i] = trimmed
        return true
    }

    mutating func updateMain(_ id: UUID, _ change: (inout Clip) -> Void) -> Bool {
        guard let i = mainIndex(of: id) else { return false }
        var clip = mainTrack[i]
        change(&clip)
        guard clip != mainTrack[i] else { return false }
        mainTrack[i] = clip
        if i == 0 { mainTrack[0].transitionIn = nil }
        return true
    }

    /// Splits at `time` (when inside a clip) and puts a still photo clip there. `frame` is the photo asset of the
    /// frame at `time`, made by the engine; it must already be in `media`.
    @discardableResult
    mutating func insertFreezeFrame(_ frame: MediaAsset, at time: Double, duration: Double = 3) -> UUID? {
        guard let i = Timeline.mainIndex(at: time, in: mainTrack) else { return nil }
        let source = mainTrack[i]
        var still = Clip(mediaID: frame.id, sourceDuration: TimeMath.quantize(duration), isPhoto: true)
        still.visual = source.visual
        let slot = Timeline.mainLayout(mainTrack)[i]
        still.placement.base = source.placement.transform(at: time - slot.start)
        if splitMain(at: time) != nil {
            mainTrack.insert(still, at: i + 1)
        } else {
            let index = time - slot.start < slot.duration / 2 ? i : i + 1
            mainTrack.insert(still, at: index)
        }
        return still.id
    }

    /// Moves a video clip's sound to its own audio clip (only for normal-speed, forward clips) and mutes the clip.
    @discardableResult
    mutating func detachAudio(_ id: UUID) -> UUID? {
        guard let i = mainIndex(of: id), let slot = Timeline.slot(for: id, in: mainTrack) else { return nil }
        let clip = mainTrack[i]
        guard !clip.isPhoto, !clip.reversed, clip.speed.isNormal, !clip.audio.muted,
              asset(clip.mediaID)?.hasAudio == true else { return nil }
        let occupied = audio.map { (lane: $0.lane, start: $0.start, end: $0.end) }
        let lane = Timeline.freeLane(start: slot.start, duration: slot.duration, occupied: occupied)
        var a = AudioClip(mediaID: clip.mediaID, role: .extracted, lane: lane, start: slot.start,
                          sourceStart: clip.sourceStart, sourceDuration: clip.sourceDuration)
        a.volume = clip.audio.volume
        a.fadeIn = clip.audio.fadeIn
        a.fadeOut = clip.audio.fadeOut
        a.keyframes = clip.audio.keyframes
        audio.append(a)
        mainTrack[i].audio.muted = true
        return a.id
    }

    // MARK: Overlays

    private var overlayOccupancy: [(lane: Int, start: Double, end: Double)] {
        overlays.map { (lane: $0.lane, start: $0.start, end: $0.end) }
    }

    @discardableResult
    mutating func addOverlay(_ content: OverlayContent, at time: Double, duration: Double, isCaption: Bool = false) -> UUID {
        let start = TimeMath.quantize(max(0, time))
        let length = TimeMath.quantize(max(TimeMath.minimumDuration, duration))
        var item = OverlayItem(start: start, duration: length, content: content)
        item.isCaption = isCaption
        item.syncDuration()
        item.lane = Timeline.freeLane(start: start, duration: item.duration, occupied: overlayOccupancy)
        if case .media = content {
            // Picture in picture starts at half size, a little above centre.
            item.placement.base = Transform2D(x: 0.5, y: 0.42, scale: 0.5)
        } else if isCaption {
            item.placement.base = Transform2D(x: 0.5, y: 0.8)
        } else if case .text = content {
            item.animationIn = .rise
            item.animationOut = .fade
        } else if case .sticker = content {
            item.placement.base = Transform2D(x: 0.5, y: 0.5, scale: 0.25)
            item.animationIn = .pop
        }
        overlays.append(item)
        return item.id
    }

    @discardableResult
    mutating func splitOverlay(_ id: UUID, at time: Double) -> UUID? {
        guard let i = overlayIndex(of: id) else { return nil }
        let item = overlays[i]
        let offset = TimeMath.quantize(time - item.start)
        guard offset >= TimeMath.minimumDuration, item.duration - offset >= TimeMath.minimumDuration else { return nil }
        var left = item, right = item
        right.id = UUID()
        if case .media(let clip) = item.content {
            guard let parts = clip.split(atTimelineOffset: offset) else { return nil }
            left.content = .media(parts.0)
            right.content = .media(parts.1)
        }
        left.duration = offset
        right.start = item.start + offset
        right.duration = item.duration - offset
        left.syncDuration()
        right.syncDuration()
        left.animationOut = .none
        right.animationIn = .none
        left.placement.clampKeyframes(to: offset)
        if !item.placement.keyframes.isEmpty {
            left.placement.setKeyframe(at: offset, value: item.placement.transform(at: offset), easing: .linear)
        }
        right.placement.shiftKeyframes(by: offset)
        overlays[i] = left
        overlays.insert(right, at: i + 1)
        return right.id
    }

    mutating func deleteOverlay(_ id: UUID) -> Bool {
        guard let i = overlayIndex(of: id) else { return false }
        overlays.remove(at: i)
        return true
    }

    @discardableResult
    mutating func duplicateOverlay(_ id: UUID) -> UUID? {
        guard let i = overlayIndex(of: id) else { return nil }
        var copy = overlays[i]
        copy.id = UUID()
        copy.isCaption = false
        if case .media(var clip) = copy.content {
            clip.id = UUID()
            copy.content = .media(clip)
        }
        copy.start = overlays[i].end
        copy.lane = Timeline.freeLane(start: copy.start, duration: copy.duration, occupied: overlayOccupancy)
        overlays.append(copy)
        return copy.id
    }

    /// Moves an overlay in time and to another lane. If the lane is taken at the new time, the next free lane is used.
    mutating func moveOverlay(_ id: UUID, start: Double, lane: Int) -> Bool {
        guard let i = overlayIndex(of: id) else { return false }
        var item = overlays[i]
        item.start = TimeMath.quantize(max(0, start))
        let others = overlays.enumerated().filter { $0.offset != i }.map { (lane: $0.element.lane, start: $0.element.start, end: $0.element.end) }
        let wanted = max(0, lane)
        let clash = others.contains { $0.lane == wanted && $0.start < item.end - TimeMath.epsilon && $0.end > item.start + TimeMath.epsilon }
        if clash {
            var l = wanted
            while others.contains(where: { $0.lane == l && $0.start < item.end - TimeMath.epsilon && $0.end > item.start + TimeMath.epsilon }) { l += 1 }
            item.lane = l
        } else {
            item.lane = wanted
        }
        guard item != overlays[i] else { return false }
        overlays[i] = item
        return true
    }

    mutating func trimOverlay(_ id: UUID, startDelta: Double, endDelta: Double) -> Bool {
        guard let i = overlayIndex(of: id) else { return false }
        var item = overlays[i]
        if case .media(let clip) = item.content {
            let mediaID = clip.reversed ? (clip.reversedMediaID ?? clip.mediaID) : clip.mediaID
            let trimmed = clip.trimmed(startDelta: startDelta, endDelta: endDelta, mediaDuration: mediaDuration(mediaID))
            let applied = clip.timelineDuration - trimmed.timelineDuration + endDelta
            let shift = (startDelta == 0) ? 0 : applied
            item.content = .media(trimmed)
            item.start = TimeMath.quantize(max(0, item.start + shift))
            item.syncDuration()
            if shift != 0 { item.placement.shiftKeyframes(by: shift) }
        } else {
            let newStart = (item.start + startDelta).clamped(0, item.end - TimeMath.minimumDuration)
            let newEnd = max(newStart + TimeMath.minimumDuration, item.end + endDelta)
            let shift = newStart - item.start
            item.start = TimeMath.quantize(newStart)
            item.duration = TimeMath.quantize(newEnd - newStart)
            if abs(shift) > TimeMath.epsilon { item.placement.shiftKeyframes(by: shift) }
        }
        item.placement.clampKeyframes(to: item.duration)
        guard item != overlays[i] else { return false }
        overlays[i] = item
        return true
    }

    mutating func updateOverlay(_ id: UUID, _ change: (inout OverlayItem) -> Void) -> Bool {
        guard let i = overlayIndex(of: id) else { return false }
        var item = overlays[i]
        change(&item)
        item.syncDuration()
        guard item != overlays[i] else { return false }
        overlays[i] = item
        return true
    }

    // MARK: Captions

    /// Replaces all auto captions with new ones (text, start, end in timeline seconds).
    mutating func replaceCaptions(_ lines: [(text: String, start: Double, end: Double)]) {
        overlays.removeAll { $0.isCaption }
        for line in lines where line.end - line.start >= TimeMath.minimumDuration {
            let content = OverlayContent.text(TextContent(text: line.text, style: captionStyle))
            addOverlay(content, at: line.start, duration: line.end - line.start, isCaption: true)
        }
    }

    mutating func applyCaptionStyle(_ style: TextStyle) {
        captionStyle = style
        for i in overlays.indices where overlays[i].isCaption {
            if case .text(var text) = overlays[i].content {
                text.style = style
                overlays[i].content = .text(text)
            }
        }
    }

    var captionCount: Int { overlays.filter(\.isCaption).count }

    // MARK: Audio

    @discardableResult
    mutating func addAudio(_ asset: MediaAsset, role: AudioRole, at time: Double, maxDuration: Double? = nil) -> UUID {
        var length = max(TimeMath.minimumDuration, asset.duration)
        if let maxDuration { length = min(length, max(TimeMath.minimumDuration, maxDuration)) }
        let start = TimeMath.quantize(max(0, time))
        let occupied = audio.map { (lane: $0.lane, start: $0.start, end: $0.end) }
        let lane = Timeline.freeLane(start: start, duration: length, occupied: occupied)
        let clip = AudioClip(mediaID: asset.id, role: role, lane: lane, start: start, sourceStart: 0, sourceDuration: TimeMath.quantize(length))
        audio.append(clip)
        return clip.id
    }

    @discardableResult
    mutating func splitAudio(_ id: UUID, at time: Double) -> UUID? {
        guard let i = audioIndex(of: id) else { return nil }
        let a = audio[i]
        let offset = TimeMath.quantize(time - a.start)
        guard offset >= TimeMath.minimumDuration, a.duration - offset >= TimeMath.minimumDuration else { return nil }
        var left = a, right = a
        right.id = UUID()
        left.sourceDuration = offset
        left.fadeOut = 0
        right.start = a.start + offset
        right.sourceStart = a.sourceStart + offset
        right.sourceDuration = a.sourceDuration - offset
        right.fadeIn = 0
        left.keyframes = a.keyframes.filter { $0.time <= offset }
        right.keyframes = a.keyframes.filter { $0.time >= offset }.map { var k = $0; k.time -= offset; return k }
        audio[i] = left
        audio.insert(right, at: i + 1)
        return right.id
    }

    mutating func deleteAudio(_ id: UUID) -> Bool {
        guard let i = audioIndex(of: id) else { return false }
        audio.remove(at: i)
        return true
    }

    @discardableResult
    mutating func duplicateAudio(_ id: UUID) -> UUID? {
        guard let i = audioIndex(of: id) else { return nil }
        var copy = audio[i]
        copy.id = UUID()
        copy.start = audio[i].end
        let occupied = audio.map { (lane: $0.lane, start: $0.start, end: $0.end) }
        copy.lane = Timeline.freeLane(start: copy.start, duration: copy.duration, occupied: occupied)
        audio.append(copy)
        return copy.id
    }

    mutating func moveAudio(_ id: UUID, start: Double, lane: Int) -> Bool {
        guard let i = audioIndex(of: id) else { return false }
        var a = audio[i]
        a.start = TimeMath.quantize(max(0, start))
        let others = audio.enumerated().filter { $0.offset != i }.map { $0.element }
        var l = max(0, lane)
        while others.contains(where: { $0.lane == l && $0.start < a.end - TimeMath.epsilon && $0.end > a.start + TimeMath.epsilon }) { l += 1 }
        a.lane = l
        guard a != audio[i] else { return false }
        audio[i] = a
        return true
    }

    mutating func trimAudio(_ id: UUID, startDelta: Double, endDelta: Double) -> Bool {
        guard let i = audioIndex(of: id) else { return false }
        var a = audio[i]
        let media = mediaDuration(a.mediaID)
        // Stay inside the free gap on this lane: never overlap the clip before or after.
        let others = audio.enumerated().filter { $0.offset != i && $0.element.lane == a.lane }.map(\.element)
        let leftLimit = others.filter { $0.start < a.start - TimeMath.epsilon }.map(\.end).max() ?? 0
        let rightLimit = others.filter { $0.start >= a.end - TimeMath.epsilon }.map(\.start).min() ?? .greatestFiniteMagnitude
        let startDelta = max(startDelta, leftLimit - a.start)
        let endDelta = min(endDelta, rightLimit - a.end)
        let newSourceStart = (a.sourceStart + startDelta).clamped(0, a.sourceStart + a.sourceDuration - TimeMath.minimumDuration)
        let applied = newSourceStart - a.sourceStart
        a.start = TimeMath.quantize(max(0, a.start + applied))
        a.sourceStart = TimeMath.quantize(newSourceStart)
        a.sourceDuration -= applied
        let maxDuration = media > 0 ? media - a.sourceStart : a.sourceDuration + max(0, endDelta)
        a.sourceDuration = TimeMath.quantize((a.sourceDuration + endDelta).clamped(TimeMath.minimumDuration, max(TimeMath.minimumDuration, maxDuration)))
        if abs(applied) > TimeMath.epsilon {
            a.keyframes = a.keyframes.map { var k = $0; k.time -= applied; return k }.filter { $0.time >= 0 }
        }
        a.keyframes = a.keyframes.filter { $0.time <= a.sourceDuration + TimeMath.epsilon }
        a.fadeIn = min(a.fadeIn, a.sourceDuration / 2)
        a.fadeOut = min(a.fadeOut, a.sourceDuration / 2)
        guard a != audio[i] else { return false }
        audio[i] = a
        return true
    }

    mutating func updateAudio(_ id: UUID, _ change: (inout AudioClip) -> Void) -> Bool {
        guard let i = audioIndex(of: id) else { return false }
        var a = audio[i]
        change(&a)
        guard a != audio[i] else { return false }
        audio[i] = a
        return true
    }

    // MARK: Generic

    mutating func delete(_ selection: Selection) -> Bool {
        switch selection {
        case .main(let id): return deleteMain(id)
        case .overlay(let id): return deleteOverlay(id)
        case .audio(let id): return deleteAudio(id)
        }
    }

    @discardableResult
    mutating func split(_ selection: Selection, at time: Double) -> Selection? {
        switch selection {
        case .main(let id):
            guard let slot = Timeline.slot(for: id, in: mainTrack), time > slot.start, time < slot.end,
                  let i = mainIndex(of: id), let parts = mainTrack[i].split(atTimelineOffset: time - slot.start) else { return nil }
            mainTrack[i] = parts.0
            mainTrack.insert(parts.1, at: i + 1)
            return .main(parts.1.id)
        case .overlay(let id): return splitOverlay(id, at: time).map(Selection.overlay)
        case .audio(let id): return splitAudio(id, at: time).map(Selection.audio)
        }
    }

    @discardableResult
    mutating func duplicate(_ selection: Selection) -> Selection? {
        switch selection {
        case .main(let id): return duplicateMain(id).map(Selection.main)
        case .overlay(let id): return duplicateOverlay(id).map(Selection.overlay)
        case .audio(let id): return duplicateAudio(id).map(Selection.audio)
        }
    }

    /// Repairs anything a crash, an old format or a missing file could leave behind. Run after loading and before
    /// building a composition. Never removes media files, only references that cannot play.
    mutating func normalize() {
        let ids = Set(media.map(\.id))
        mainTrack.removeAll { !ids.contains($0.mediaID) }
        for i in mainTrack.indices {
            if let r = mainTrack[i].reversedMediaID, !ids.contains(r) {
                mainTrack[i].reversedMediaID = nil
                mainTrack[i].reversed = false
            }
            mainTrack[i].sourceDuration = max(TimeMath.minimumDuration, mainTrack[i].sourceDuration)
            mainTrack[i].placement.keyframes.sort { $0.time < $1.time }
        }
        if !mainTrack.isEmpty { mainTrack[0].transitionIn = nil }
        overlays.removeAll { item in
            if case .media(let clip) = item.content { return !ids.contains(clip.mediaID) }
            return false
        }
        for i in overlays.indices {
            overlays[i].syncDuration()
            overlays[i].duration = max(TimeMath.minimumDuration, overlays[i].duration)
            overlays[i].start = max(0, overlays[i].start)
            overlays[i].lane = max(0, overlays[i].lane)
            overlays[i].placement.keyframes.sort { $0.time < $1.time }
        }
        audio.removeAll { !ids.contains($0.mediaID) }
        for i in audio.indices {
            audio[i].sourceDuration = max(TimeMath.minimumDuration, audio[i].sourceDuration)
            audio[i].start = max(0, audio[i].start)
            audio[i].lane = max(0, audio[i].lane)
        }
        let lutIDs = Set(luts.map(\.id))
        for i in mainTrack.indices where mainTrack[i].visual.lutID.map({ !lutIDs.contains($0) }) ?? false {
            mainTrack[i].visual.lutID = nil
        }
    }

    /// Media no clip, overlay or audio clip uses any more (the store deletes these files on save).
    var unusedMediaIDs: Set<UUID> {
        var used = Set<UUID>()
        for c in mainTrack { used.insert(c.mediaID); if let r = c.reversedMediaID { used.insert(r) } }
        for o in overlays { if let c = o.clip { used.insert(c.mediaID); if let r = c.reversedMediaID { used.insert(r) } } }
        for a in audio { used.insert(a.mediaID) }
        return Set(media.map(\.id)).subtracting(used)
    }
}

extension Int {
    func clamped(_ lower: Int, _ upper: Int) -> Int { Swift.min(Swift.max(self, lower), upper) }
}
