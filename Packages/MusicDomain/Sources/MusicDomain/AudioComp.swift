import Foundation

// MARK: - 60 · Takes and comping (architect A1.5; group V)
//
// Non-destructive take groups: every loop pass or punch pass is a take, and the comp is a list of
// tick ranges mapped to takes, flattened into kernel clips with 10 ms equal-power crossfades. Punch-in
// is a comp (old material, the punched pass, old material). Every gesture is one pure change of the
// project, so the app wraps each in one history transaction: one undo per gesture.

/// One recorded pass inside a take group.
public struct TakeRef: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var assetID: UUID
    /// Seconds into the file heard at the group's start (the recording latency already skipped).
    /// Negative when the pass begins after the group's start (a loop recording started inside the
    /// loop, or a punch over a clip that starts earlier than the recording).
    public var offset: Double
    /// 1, 2, 3… as the musician sees them.
    public var number: Int
    public var label: String?
    public var muted: Bool?
    /// 60: the pass's gain in dB (−60…12); nil = 0. A punch keeps the replaced clip's gain on take 1.
    public var gain: Double?
    public init(id: UUID = UUID(), assetID: UUID, offset: Double, number: Int, label: String? = nil, muted: Bool? = nil, gain: Double? = nil) {
        self.id = id; self.assetID = assetID; self.offset = offset; self.number = number; self.label = label; self.muted = muted; self.gain = gain
    }
}

/// A tick range of the comp and the take it plays (nil = silence; a gap between segments is silence too).
public struct CompSegment: Codable, Equatable, Sendable {
    public var start: Int
    public var end: Int
    public var take: UUID?
    public init(start: Int, end: Int, take: UUID?) { self.start = start; self.end = end; self.take = take }
    public var range: Range<Int> { start..<end }
}

public struct TakeGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The recorded range in song ticks (the loop region, or the punch range with its handles).
    public var start: Int
    public var length: Int
    public var takes: [TakeRef]
    public var comp: [CompSegment]
    /// Nil = 10 ms.
    public var crossfadeMs: Double?
    public init(id: UUID = UUID(), start: Int, length: Int, takes: [TakeRef] = [], comp: [CompSegment] = [], crossfadeMs: Double? = nil) {
        self.id = id; self.start = start; self.length = length; self.takes = takes; self.comp = comp; self.crossfadeMs = crossfadeMs
    }

    /// Takes a group keeps (architect A1.1).
    public static let maximumTakes = 32
    public static let defaultCrossfadeMs = 10.0
    /// Comp segments a group keeps: a lane plays at most 128 clips.
    public static let maximumSegments = 128

    public var end: Int { start + length }
    public var range: Range<Int> { start..<end }
    public func take(_ id: UUID?) -> TakeRef? { id.flatMap { id in takes.first { $0.id == id } } }

    /// Ranges inside the song, takes of recordings the song has, comp segments in order without
    /// overlap and inside the group, each naming one of its takes.
    public func validate(songLength: Int, assets: Set<UUID>) throws {
        guard start >= 0, length > 0, start + length <= songLength, takes.count <= Self.maximumTakes,
              Set(takes.map(\.id)).count == takes.count, comp.count <= 4_096 else { throw MusicError.invalidProject }
        for take in takes {
            guard assets.contains(take.assetID), take.offset.isFinite, take.offset >= -AudioAssetRecord.audio2MaximumDuration,
                  take.offset <= AudioAssetRecord.audio2MaximumDuration, take.number > 0, (take.label?.count ?? 0) <= 40 else { throw MusicError.invalidProject }
            if let gain = take.gain { guard gain.isFinite, (-60...12).contains(gain) else { throw MusicError.invalidProject } }
        }
        let ids = Set(takes.map(\.id))
        var end = start
        for segment in comp {
            guard segment.start >= end, segment.end > segment.start, segment.end <= start + length, segment.take.map(ids.contains) ?? true else { throw MusicError.invalidProject }
            end = segment.end
        }
        if let crossfadeMs { guard crossfadeMs.isFinite, (0...100).contains(crossfadeMs) else { throw MusicError.invalidProject } }
    }
}

/// 60 · Comping: the flatten the kernel plays and the gestures of the take lanes (group V).
public enum AudioComp {
    // MARK: Flatten

    /// The group's comp as clips on `lane` (song ticks, before any range cut). Adjacent segments of
    /// one take play as one clip; at a seam between two takes each side reaches half the crossfade
    /// past the boundary and fades over the whole crossfade with an equal-power curve, so the sum
    /// keeps its power. A segment next to silence inside the group fades over the crossfade too; at
    /// the group's own edges nothing fades (the recording simply starts and stops, as a clip does).
    /// Reads stay inside the recording: a pass that starts later or ends earlier is trimmed.
    /// Pure and deterministic, so live playback and every export flatten the same way.
    static func placed(_ group: TakeGroup, lane: Int, assets: [UUID: AudioAssetRecord], bpm: Double) -> [AudioTrackEditing.PlacedClip] {
        let crossfade = (group.crossfadeMs ?? TakeGroup.defaultCrossfadeMs) / 1000
        let half = AudioTrackEditing.exactTicks(seconds: crossfade / 2, bpm: bpm)
        let runs = merged(group)
        var result: [AudioTrackEditing.PlacedClip] = []
        for (index, run) in runs.enumerated() {
            guard let id = run.take, let take = group.take(id), take.muted != true, let record = assets[take.assetID] else { continue }
            let previous = index > 0 ? runs[index - 1] : nil, next = index + 1 < runs.count ? runs[index + 1] : nil
            let seamLeft = previous.map { $0.end == run.start && $0.take != nil } ?? false
            let seamRight = next.map { $0.start == run.end && $0.take != nil } ?? false
            var start = Double(run.start) - (seamLeft ? half : 0)
            var end = Double(run.end) + (seamRight ? half : 0)
            var fadeIn = run.start > group.start ? crossfade : 0, fadeOut = run.end < group.end ? crossfade : 0
            // Inside the recording only.
            let fileStart = take.offset + AudioTrackEditing.exactSeconds(ticks: start - Double(group.start), bpm: bpm)
            if fileStart < 0 {
                start += AudioTrackEditing.exactTicks(seconds: -fileStart, bpm: bpm)
                fadeIn = min(fadeIn, crossfade / 2)
            }
            let fileEnd = take.offset + AudioTrackEditing.exactSeconds(ticks: end - Double(group.start), bpm: bpm)
            if fileEnd > record.duration {
                end -= AudioTrackEditing.exactTicks(seconds: fileEnd - record.duration, bpm: bpm)
                fadeOut = min(fadeOut, crossfade / 2)
            }
            guard end - start >= 1 else { continue }
            let duration = AudioTrackEditing.exactSeconds(ticks: end - start, bpm: bpm)
            fadeIn = min(fadeIn, duration / 2); fadeOut = min(fadeOut, duration / 2)
            let offset = max(0, take.offset + AudioTrackEditing.exactSeconds(ticks: start - Double(group.start), bpm: bpm))
            result.append(AudioTrackEditing.PlacedClip(lane: lane, assetID: take.assetID, start: start, end: end, offset: offset, gain: take.gain ?? 0,
                                                       fadeIn: fadeIn, fadeOut: fadeOut, pan: 0, equalPower: fadeIn > 0 || fadeOut > 0))
        }
        return result
    }

    /// The comp with adjacent segments of the same take joined (the split points stay in the data).
    static func merged(_ group: TakeGroup) -> [CompSegment] {
        var runs: [CompSegment] = []
        for segment in group.comp where segment.end > segment.start {
            if var last = runs.last, last.end == segment.start, last.take == segment.take {
                last.end = segment.end
                runs[runs.count - 1] = last
            } else { runs.append(segment) }
        }
        return runs
    }

    /// What the kernel plays for one group over `range` (ticks relative to its start): the comp's
    /// clips cut to the range, exactly as `AudioTrackEditing.kernelClips` sends them.
    public static func kernelClips(_ group: TakeGroup, lane: Int, project: Project, range: Range<Int>? = nil) -> [AudioTrackEditing.KernelClip] {
        let range = range ?? 0..<project.length
        let assets = Dictionary((project.audioAssets ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return placed(group, lane: lane, assets: assets, bpm: project.bpm).compactMap { $0.cut(to: range, bpm: project.bpm) }
    }

    // MARK: Gestures (each is one edit and one undo)

    struct GroupLocation { let track: Int; let group: Int }

    static func locate(_ groupID: UUID, in project: Project) throws -> GroupLocation {
        for (t, track) in (project.audioTracks ?? []).enumerated() {
            if let g = track.takeGroups?.firstIndex(where: { $0.id == groupID }) { return GroupLocation(track: t, group: g) }
        }
        throw AudioTrackError.missingTake
    }

    static func change(_ groupID: UUID, in project: inout Project, _ edit: (inout TakeGroup) throws -> Void) throws {
        let at = try locate(groupID, in: project)
        var group = project.audioTracks![at.track].takeGroups![at.group]
        try edit(&group)
        guard group.comp.count <= TakeGroup.maximumSegments else { throw AudioTrackError.tooManyClips }
        try group.validate(songLength: project.length, assets: Set((project.audioAssets ?? []).map(\.id)))
        project.audioTracks![at.track].takeGroups![at.group] = group
    }

    /// The comp with `range` playing `take` (nil = silence): a swipe over a phrase on a take lane.
    /// Segments it covers are cut back; the range is clamped to the group.
    static func assign(_ comp: [CompSegment], range: Range<Int>, take: UUID?) -> [CompSegment] {
        var result: [CompSegment] = []
        for segment in comp {
            if segment.end <= range.lowerBound || segment.start >= range.upperBound { result.append(segment); continue }
            if segment.start < range.lowerBound { result.append(CompSegment(start: segment.start, end: range.lowerBound, take: segment.take)) }
            if segment.end > range.upperBound { result.append(CompSegment(start: range.upperBound, end: segment.end, take: segment.take)) }
        }
        if let take { result.append(CompSegment(start: range.lowerBound, end: range.upperBound, take: take)) }
        return result.sorted { $0.start < $1.start }
    }

    /// Plays `take` over `range` of the group (a swipe over a phrase; nil makes it silent).
    public static func choose(take: UUID?, in range: Range<Int>, group groupID: UUID, in project: inout Project) throws {
        try change(groupID, in: &project) { group in
            let from = max(group.start, range.lowerBound), to = min(group.end, range.upperBound)
            guard to > from else { throw AudioTrackError.outsideTake }
            if let take { guard group.take(take) != nil else { throw AudioTrackError.missingTake } }
            group.comp = assign(group.comp, range: from..<to, take: take)
        }
    }

    /// Splits the segment under `tick` in two (same take), so each half can be chosen on its own.
    public static func split(at tick: Int, group groupID: UUID, in project: inout Project) throws {
        try change(groupID, in: &project) { group in
            guard let index = group.comp.firstIndex(where: { $0.start < tick && tick < $0.end }) else { throw AudioTrackError.outsideTake }
            let segment = group.comp[index]
            group.comp.replaceSubrange(index...index, with: [CompSegment(start: segment.start, end: tick, take: segment.take),
                                                            CompSegment(start: tick, end: segment.end, take: segment.take)])
        }
    }

    /// Heals the seam on the left of the segment under `tick`: it joins the segment before it (whose
    /// take wins). The first segment joins the one after it instead.
    public static func heal(at tick: Int, group groupID: UUID, in project: inout Project) throws {
        try change(groupID, in: &project) { group in
            guard let index = group.comp.firstIndex(where: { $0.start <= tick && tick < $0.end }) else { throw AudioTrackError.outsideTake }
            if index > 0, group.comp[index - 1].end == group.comp[index].start {
                group.comp[index - 1].end = group.comp[index].end
                group.comp.remove(at: index)
            } else if index + 1 < group.comp.count, group.comp[index + 1].start == group.comp[index].end {
                group.comp[index + 1].start = group.comp[index].start
                group.comp.remove(at: index)
            } else { throw AudioTrackError.outsideTake }
        }
    }

    /// The whole group plays `take` ("Use this take").
    public static func promote(take: UUID, group groupID: UUID, in project: inout Project) throws {
        try change(groupID, in: &project) { group in
            guard group.take(take) != nil else { throw AudioTrackError.missingTake }
            group.comp = [CompSegment(start: group.start, end: group.end, take: take)]
        }
    }

    /// Mutes or unmutes a take (a muted take is silent wherever the comp chose it).
    public static func setMuted(_ muted: Bool, take: UUID, group groupID: UUID, in project: inout Project) throws {
        try change(groupID, in: &project) { group in
            guard let index = group.takes.firstIndex(where: { $0.id == take }) else { throw AudioTrackError.missingTake }
            group.takes[index].muted = muted ? true : nil
        }
    }

    /// The comp's crossfade (0…100 ms; nil = 10 ms).
    public static func setCrossfade(_ milliseconds: Double?, group groupID: UUID, in project: inout Project) throws {
        try change(groupID, in: &project) { group in group.crossfadeMs = milliseconds.map { max(0, min(100, $0.isFinite ? $0 : TakeGroup.defaultCrossfadeMs)) } }
    }

    /// Takes the comp does not play (and that are not the track's real double).
    public static func unusedTakes(_ group: TakeGroup, double: DoubleSettings? = nil) -> [TakeRef] {
        let used = Set(group.comp.compactMap(\.take)).union([double?.take].compactMap { $0 })
        return group.takes.filter { !used.contains($0.id) }
    }

    /// "Delete unused takes · frees …": how many takes go and the bytes of the recordings that then
    /// nothing in the song uses (loop passes share one file, which stays while any pass is used).
    public static func unusedTakeCleanup(group groupID: UUID, in project: Project) throws -> (takes: Int, bytes: Int) {
        var copy = project
        let removed = try deleteUnusedTakes(group: groupID, in: &copy)
        let kept = Set((copy.audioAssets ?? []).map(\.id))
        let bytes = (project.audioAssets ?? []).filter { !kept.contains($0.id) }.reduce(0) { $0 + $1.byteCount }
        return (removed, bytes)
    }

    /// Deletes the takes the comp does not use and every recording nothing uses any more. Returns
    /// how many takes went.
    @discardableResult
    public static func deleteUnusedTakes(group groupID: UUID, in project: inout Project) throws -> Int {
        let at = try locate(groupID, in: project)
        let track = project.audioTracks![at.track]
        let unused = Set(unusedTakes(track.takeGroups![at.group], double: track.double).map(\.id))
        guard !unused.isEmpty else { return 0 }
        try change(groupID, in: &project) { group in group.takes.removeAll { unused.contains($0.id) } }
        AudioTrackEditing.removeUnusedTakes(&project)
        AudioTrackEditing.normalize(&project)
        return unused.count
    }

    // MARK: Recording into groups

    /// Adds a recording to the song's takes (or finds it there), within the recording limit.
    static func adopt(_ record: AudioAssetRecord, in project: inout Project) throws {
        var assets = project.audioAssets ?? []
        guard !assets.contains(where: { $0.id == record.id }) else { return }
        guard assets.count < AudioTrackEditing.maximumTakes else { throw AudioTrackError.tooManyTakes }
        try record.validate()
        assets.append(record)
        project.audioAssets = assets
    }

    /// A loop recording on `trackID`: one file across N passes of `loop` (song ticks). The passes
    /// (`TakeSplitter.passes`) become takes of the loop's group, numbered after any earlier ones,
    /// and the comp plays the newest pass everywhere (as the musician last sang it). Returns the
    /// group's id. `recordStart` is where the transport was when the file began (pre-roll included).
    @discardableResult
    public static func addLoopRecording(_ record: AudioAssetRecord, on trackID: UUID, loop: Range<Int>, recordStart: Int, latency: Double,
                                        in project: inout Project) throws -> UUID {
        guard let t = project.audioTracks?.firstIndex(where: { $0.id == trackID }) else { throw AudioTrackError.missingTake }
        guard loop.lowerBound >= 0, loop.upperBound <= project.length, !loop.isEmpty else { throw AudioTrackError.outsideSong }
        let passes = TakeSplitter.passes(duration: record.duration, loop: loop, recordStart: recordStart, latency: latency, bpm: project.bpm)
        guard !passes.isEmpty else { throw AudioTrackError.outsideTake }
        var candidate = project
        try adopt(record, in: &candidate)
        var groups = candidate.audioTracks![t].takeGroups ?? []
        let index = groups.firstIndex { $0.start == loop.lowerBound && $0.length == loop.count }
        var group = index.map { groups[$0] } ?? TakeGroup(start: loop.lowerBound, length: loop.count)
        let first = (group.takes.map(\.number).max() ?? 0) + 1
        let added = passes.enumerated().map { TakeRef(assetID: record.id, offset: $0.element.offset, number: first + $0.offset) }
        guard group.takes.count + added.count <= TakeGroup.maximumTakes else { throw AudioTrackError.tooManyTakes }
        group.takes += added
        group.comp = [CompSegment(start: group.start, end: group.end, take: added.last!.id)]
        if let index { groups[index] = group } else { groups.append(group) }
        candidate.audioTracks![t].takeGroups = groups
        AudioTrackEditing.normalize(&candidate)
        try candidate.validate()
        project = candidate
        return group.id
    }

    /// Punch-in on `trackID` over `punch` (song ticks). The whole pass is kept (pre-roll included);
    /// only the punch range is placed. Over a clip, the clip's region becomes take 1 of a new group,
    /// the pass take 2, and the comp plays take 1, the punch, then take 1 again. Over an existing
    /// group, the pass joins it and the comp plays it over the punch range. Over nothing, the group
    /// is the punch range with the pass alone. Returns the group's id.
    @discardableResult
    public static func punchIn(_ record: AudioAssetRecord, on trackID: UUID, punch: Range<Int>, recordStart: Int, latency: Double,
                               in project: inout Project) throws -> UUID {
        guard let t = project.audioTracks?.firstIndex(where: { $0.id == trackID }) else { throw AudioTrackError.missingTake }
        guard punch.lowerBound >= 0, punch.upperBound <= project.length, !punch.isEmpty else { throw AudioTrackError.outsideSong }
        let bpm = project.bpm
        let skip = min(max(0, latency.isFinite ? latency : 0), 2)
        var candidate = project
        try adopt(record, in: &candidate)
        var track = candidate.audioTracks![t]
        var groups = track.takeGroups ?? []
        func pass(_ number: Int, at groupStart: Int) -> TakeRef {
            TakeRef(assetID: record.id, offset: skip + AudioTrackEditing.seconds(ticks: groupStart - recordStart, bpm: bpm), number: number)
        }
        let groupID: UUID
        if let index = groups.firstIndex(where: { $0.range.overlaps(punch) }) {
            // A punch over a comp: one more take, chosen over the punch range.
            var group = groups[index]
            let lower = min(group.start, punch.lowerBound), upper = max(group.end, punch.upperBound)
            if lower < group.start {
                let shift = AudioTrackEditing.seconds(ticks: group.start - lower, bpm: bpm)
                for k in group.takes.indices { group.takes[k].offset -= shift }
            }
            group.start = lower; group.length = upper - lower
            guard group.takes.count < TakeGroup.maximumTakes else { throw AudioTrackError.tooManyTakes }
            let take = pass((group.takes.map(\.number).max() ?? 0) + 1, at: group.start)
            group.takes.append(take)
            group.comp = assign(group.comp, range: punch, take: take.id)
            groups[index] = group
            groupID = group.id
        } else if let clipIndex = track.clips.indices.filter({ track.clips[$0].start < punch.upperBound && track.clips[$0].end(bpm: bpm) > punch.lowerBound })
                    .max(by: { overlap(track.clips[$0], punch, bpm) < overlap(track.clips[$1], punch, bpm) }) {
            // The clip's region becomes take 1.
            let clip = track.clips[clipIndex]
            let lower = min(clip.start, punch.lowerBound), upper = min(project.length, max(clip.end(bpm: bpm), punch.upperBound))
            let old = TakeRef(assetID: clip.assetID, offset: clip.offset - AudioTrackEditing.seconds(ticks: clip.start - lower, bpm: bpm), number: 1,
                              gain: clip.gain == 0 ? nil : clip.gain)
            let take = pass(2, at: lower)
            var comp: [CompSegment] = []
            if punch.lowerBound > max(lower, clip.start) { comp.append(CompSegment(start: max(lower, clip.start), end: punch.lowerBound, take: old.id)) }
            comp.append(CompSegment(start: punch.lowerBound, end: punch.upperBound, take: take.id))
            let clipEnd = min(upper, clip.end(bpm: bpm))
            if clipEnd > punch.upperBound { comp.append(CompSegment(start: punch.upperBound, end: clipEnd, take: old.id)) }
            let group = TakeGroup(start: lower, length: upper - lower, takes: [old, take], comp: comp)
            track.clips.remove(at: clipIndex)
            groups.append(group)
            groupID = group.id
        } else {
            let take = pass(1, at: punch.lowerBound)
            let group = TakeGroup(start: punch.lowerBound, length: punch.count, takes: [take],
                                  comp: [CompSegment(start: punch.lowerBound, end: punch.upperBound, take: take.id)])
            groups.append(group)
            groupID = group.id
        }
        track.takeGroups = groups
        candidate.audioTracks![t] = track
        AudioTrackEditing.removeUnusedTakes(&candidate)
        AudioTrackEditing.normalize(&candidate)
        try candidate.validate()
        project = candidate
        return groupID
    }

    /// 84 · A punched pass joins the group of takes it was sung over and plays over `range`; nil when no group is there. `skip` is the
    /// recording latency, `recordStart` the song tick the file begins at. The file may begin after the group does (its offset is negative
    /// then): the run-up before a punch is one bar, or less when the song had no time for it. A group that ends inside the range grows. The
    /// track's other groups and clips are silent there, for two passes over the same bars sound at once.
    public static func joinPunch(_ assetID: UUID, over range: Range<Int>, recordStart: Int, skip: Double, track: inout AudioTrack, bpm: Double) -> Int? {
        var groups = track.takeGroups ?? []
        func shared(_ group: TakeGroup) -> Int { min(group.end, range.upperBound) - max(group.start, range.lowerBound) }
        guard !range.isEmpty, let at = groups.indices.filter({ shared(groups[$0]) > 0 }).max(by: { shared(groups[$0]) < shared(groups[$1]) }) else { return nil }
        var group = groups[at]
        let lower = min(group.start, range.lowerBound), upper = max(group.end, range.upperBound)
        let shift = AudioTrackEditing.seconds(ticks: group.start - lower, bpm: bpm)
        for index in group.takes.indices { group.takes[index].offset -= shift }
        group.start = lower; group.length = upper - lower
        adopt(track.clips, under: range, into: &group, bpm: bpm)
        let pass = TakeRef(assetID: assetID, offset: skip + AudioTrackEditing.seconds(ticks: lower - recordStart, bpm: bpm),
                           number: (group.takes.map(\.number).max() ?? 0) + 1)
        group.takes.append(pass)
        group.comp = assign(group.comp, range: range, take: pass.id)
        letGo(&group, double: track.double)
        groups[at] = group
        track.takeGroups = groups
        hush(&track, except: group.id, over: range)
        track.clips = carve(range, from: track.clips, bpm: bpm)
        return pass.number
    }

    /// 84 · A punch where no group is: a group over `range` with the clips that lay there as its older takes, the pass heard. Returns its number.
    public static func newPunch(_ assetID: UUID, over range: Range<Int>, recordStart: Int, skip: Double, track: inout AudioTrack, bpm: Double) -> Int {
        var group = TakeGroup(start: range.lowerBound, length: range.count)
        adopt(track.clips, under: range, into: &group, bpm: bpm)
        let pass = TakeRef(assetID: assetID, offset: skip + AudioTrackEditing.seconds(ticks: range.lowerBound - recordStart, bpm: bpm),
                           number: (group.takes.map(\.number).max() ?? 0) + 1)
        group.takes.append(pass)
        group.comp = [CompSegment(start: range.lowerBound, end: range.upperBound, take: pass.id)]
        letGo(&group, double: track.double)
        track.clips = carve(range, from: track.clips, bpm: bpm)
        track.takeGroups = (track.takeGroups ?? []) + [group]
        return pass.number
    }

    /// 84 · The passes of a loop recording (seconds into the file, one for each pass) join the group over the same bars, or make one: the
    /// newest is heard. The clips that lay there stay as older takes. Other groups and clips are silent there. Returns how many passes came.
    public static func joinLoop(_ assetID: UUID, passes: [Double], over bars: Range<Int>, track: inout AudioTrack, bpm: Double) -> Int? {
        var groups = track.takeGroups ?? []
        let at = groups.firstIndex { $0.range == bars }
        guard !bars.isEmpty, !passes.isEmpty else { return nil }
        var group = at.map { groups[$0] } ?? TakeGroup(start: bars.lowerBound, length: bars.count)
        adopt(track.clips, under: bars, into: &group, bpm: bpm)
        let first = (group.takes.map(\.number).max() ?? 0) + 1
        group.takes += passes.enumerated().map { TakeRef(assetID: assetID, offset: $0.element, number: first + $0.offset) }
        group.comp = [CompSegment(start: group.start, end: group.end, take: group.takes.last!.id)]
        letGo(&group, double: track.double)
        if let at { groups[at] = group } else { groups.append(group) }
        track.takeGroups = groups
        hush(&track, except: group.id, over: bars)
        track.clips = carve(bars, from: track.clips, bpm: bpm)
        return passes.count
    }

    /// 84 · The clips `carve` cuts out of `range` stay as takes of the group, each as loud as it was and where it lay: a recording always ends a
    /// little before the bar line (its latency), and one that covers only a part of the bars is the musician's too. Only the edge of a clip
    /// that goes on beside the range (less than half a beat of it) is no take.
    static func adopt(_ clips: [AudioClip], under range: Range<Int>, into group: inout TakeGroup, bpm: Double) {
        for clip in clips.sorted(by: { $0.start < $1.start }) {
            let end = clip.end(bpm: bpm), shared = min(end, range.upperBound) - max(clip.start, range.lowerBound)
            guard shared > 0, shared >= ppq / 2 || shared == range.count || (clip.start >= range.lowerBound && end <= range.upperBound) else { continue }
            let offset = clip.offset + AudioTrackEditing.seconds(ticks: group.start - clip.start, bpm: bpm)
            guard abs(offset) <= 600, !group.takes.contains(where: { $0.assetID == clip.assetID && abs($0.offset - offset) < 0.005 }) else { continue }
            group.takes.append(TakeRef(assetID: clip.assetID, offset: offset, number: (group.takes.map(\.number).max() ?? 0) + 1, gain: clip.gain == 0 ? nil : clip.gain))
        }
    }

    /// 84 · A full group lets go of its oldest takes that nobody hears: neither the comp nor the track's double plays them.
    static func letGo(_ group: inout TakeGroup, double: DoubleSettings?) {
        let heard = Set(group.comp.compactMap(\.take)).union([double?.take].compactMap { $0 })
        while group.takes.count > TakeGroup.maximumTakes, let old = group.takes.firstIndex(where: { !heard.contains($0.id) }) { group.takes.remove(at: old) }
    }

    /// 84 · What `groupID` plays over `range` is heard alone: the track's other groups are silent there.
    public static func hush(_ track: inout AudioTrack, except groupID: UUID, over range: Range<Int>) {
        for index in (track.takeGroups ?? []).indices where track.takeGroups![index].id != groupID && track.takeGroups![index].range.overlaps(range) {
            track.takeGroups![index].comp = assign(track.takeGroups![index].comp, range: range, take: nil)
        }
    }

    /// 84 · The take that doubles the voice: the newest other one of the group that is heard (the first such group; an older one may be only a
    /// short clip that lay there). A group that later takes silenced
    /// has nothing to double.
    public static func secondTake(_ track: AudioTrack) -> UUID? {
        let groups = track.takeGroups ?? []
        for group in groups.filter({ $0.comp.contains { $0.take != nil } }) + groups {
            let lead = group.comp.compactMap(\.take).first
            if let other = group.takes.last(where: { $0.id != lead && $0.muted != true }) { return other.id }
        }
        return nil
    }

    /// The clips with `range` cut out: what lies before and after it stays where it was heard.
    public static func carve(_ range: Range<Int>, from clips: [AudioClip], bpm: Double) -> [AudioClip] {
        var result: [AudioClip] = []
        for clip in clips {
            let end = clip.end(bpm: bpm)
            guard clip.start < range.upperBound, end > range.lowerBound else { result.append(clip); continue }
            if clip.start < range.lowerBound {
                var left = clip
                left.duration = AudioTrackEditing.seconds(ticks: range.lowerBound - clip.start, bpm: bpm)
                left.fadeOut = 0; left.fadeIn = min(left.fadeIn, left.duration / 2)
                if left.duration >= 0.05 { result.append(left) }
            }
            if end > range.upperBound {
                var right = clip
                let cut = AudioTrackEditing.seconds(ticks: range.upperBound - clip.start, bpm: bpm)
                right.id = UUID(); right.start = range.upperBound; right.offset = clip.offset + cut; right.duration = clip.duration - cut
                right.fadeIn = 0; right.fadeOut = min(right.fadeOut, right.duration / 2)
                if right.duration >= 0.05 { result.append(right) }
            }
        }
        return result.sorted { $0.start < $1.start }
    }

    static func overlap(_ clip: AudioClip, _ range: Range<Int>, _ bpm: Double) -> Int {
        max(0, min(clip.end(bpm: bpm), range.upperBound) - max(clip.start, range.lowerBound))
    }

    // MARK: Phrases and the "steadiest phrase" suggestion (rules, no AI)

    /// The group cut into phrases at rests of at least `minimumRest` seconds that every analysed take
    /// shares (the sung notes of `Project.voiceTakes`), each boundary in the middle of its rest. One
    /// phrase spans the group when nothing is analysed.
    public static func phrases(_ group: TakeGroup, in project: Project, minimumRest: Double = 0.15) -> [Range<Int>] {
        let bpm = project.bpm
        var sung: [(Double, Double)] = []
        for take in group.takes where take.muted != true {
            guard let data = project.voiceTakes?.first(where: { $0.assetID == take.assetID }) else { continue }
            for note in data.notes {
                let start = Double(group.start) + AudioTrackEditing.exactTicks(seconds: note.onset - take.offset, bpm: bpm)
                let end = start + AudioTrackEditing.exactTicks(seconds: note.duration, bpm: bpm)
                if end > Double(group.start), start < Double(group.end) { sung.append((max(Double(group.start), start), min(Double(group.end), end))) }
            }
        }
        guard !sung.isEmpty else { return [group.range] }
        sung.sort { $0.0 < $1.0 }
        let rest = AudioTrackEditing.exactTicks(seconds: minimumRest, bpm: bpm)
        var boundaries: [Int] = []
        var reach = sung[0].1
        for (start, end) in sung.dropFirst() {
            if start - reach >= rest { boundaries.append(Int(((start + reach) / 2).rounded())) }
            reach = max(reach, end)
        }
        var result: [Range<Int>] = []
        var from = group.start
        for boundary in boundaries where boundary > from && boundary < group.end {
            result.append(from..<boundary)
            from = boundary
        }
        result.append(from..<group.end)
        return result
    }

    /// For each phrase, the take that sings it steadiest: the lowest median distance from the
    /// nearest semitone (cents), with low detector confidence counted against it. Takes without
    /// notes in a phrase are skipped there; a phrase nobody analysed keeps the take the current comp
    /// plays most of it with.
    public static func steadiestComp(_ group: TakeGroup, in project: Project) -> [CompSegment] {
        let bpm = project.bpm
        let phrases = phrases(group, in: project)
        func current(in phrase: Range<Int>) -> UUID? {
            var cover: [UUID: Int] = [:]
            for segment in group.comp { if let take = segment.take { cover[take, default: 0] += max(0, min(segment.end, phrase.upperBound) - max(segment.start, phrase.lowerBound)) } }
            return group.takes.map(\.id).filter { (cover[$0] ?? 0) > 0 }.max { (cover[$0] ?? 0) < (cover[$1] ?? 0) }
        }
        var comp: [CompSegment] = []
        for phrase in phrases {
            var best: (take: UUID, score: Double)?
            for take in group.takes where take.muted != true {
                guard let data = project.voiceTakes?.first(where: { $0.assetID == take.assetID }) else { continue }
                let notes = data.notes.filter { note in
                    let tick = Double(group.start) + AudioTrackEditing.exactTicks(seconds: note.onset + note.duration / 2 - take.offset, bpm: bpm)
                    return tick >= Double(phrase.lowerBound) && tick < Double(phrase.upperBound)
                }
                guard !notes.isEmpty else { continue }
                let cents = notes.map { abs($0.pitch - $0.pitch.rounded()) * 100 }.sorted()
                let median = cents.count % 2 == 1 ? cents[cents.count / 2] : (cents[cents.count / 2 - 1] + cents[cents.count / 2]) / 2
                let confidence = notes.reduce(0) { $0 + $1.confidence } / Double(notes.count)
                let score = median + 20 * (1 - confidence)
                if best == nil || score < best!.score - 1e-9 { best = (take.id, score) }
            }
            let take = best?.take ?? current(in: phrase)
            if let take { comp.append(CompSegment(start: phrase.lowerBound, end: phrase.upperBound, take: take)) }
        }
        return comp
    }

    /// Applies `steadiestComp` as one edit ("Suggest the steadiest phrases").
    public static func chooseSteadiest(group groupID: UUID, in project: inout Project) throws {
        let at = try locate(groupID, in: project)
        let comp = steadiestComp(project.audioTracks![at.track].takeGroups![at.group], in: project)
        try change(groupID, in: &project) { group in group.comp = comp }
    }
}
