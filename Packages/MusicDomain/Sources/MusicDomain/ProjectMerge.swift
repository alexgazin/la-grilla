import Foundation

/// I78 · merge a co-author's copy into the open project by stable IDs.
///
/// Three-way: `base` is the version that was shared (saved when the portable
/// project was exported). For every element the side that changed it wins;
/// when both changed it differently the musician's own version is kept and a
/// conflict is counted. Elements added on either side are kept; an element
/// deleted on one side is deleted unless the other side changed it.
///
/// Sounds (imported samples, pad edits) and voice recordings are not merged:
/// they stay as in `mine`, because their files belong to the other device.
/// Without a base, nothing is deleted and differing elements keep `mine`.
/// 59: a recorded instrument or kit (`studioSound`) is an id and merges like a setting; a note's
/// bends and vibrato travel with the note; the kit's own pads follow the pad samples.
/// 60: an audio track both sides have merges its settings like a track (level, pan, mute, solo,
/// name, colour, kind, input, chain, sends, live tune, double); its clips, comps, harmonies and
/// recordings stay mine, as recordings always did. Every 60 field passes through.
public enum ProjectMerge {
    public struct Report: Equatable, Sendable {
        public var conflicts = 0
        public var takenFromTheirs = 0
        public var added = 0
        public var removed = 0
        public var keptSounds = 0
        public var hasChanges: Bool { takenFromTheirs + added + removed > 0 }
    }

    public static func merge(base: Project?, mine: Project, theirs: Project) throws -> (project: Project, report: Report) {
        var report = Report()
        let b = base ?? mine
        let twoWay = base == nil
        var result = mine
        result.bpm = pick(b.bpm, mine.bpm, theirs.bpm, twoWay, &report)
        result.keyRoot = pick(b.keyRoot, mine.keyRoot, theirs.keyRoot, twoWay, &report)
        result.minor = pick(b.minor, mine.minor, theirs.minor, twoWay, &report)
        result.master = pick(b.master, mine.master, theirs.master, twoWay, &report)
        result.masterFX = pick(b.masterFX, mine.masterFX, theirs.masterFX, twoWay, &report)
        result.masterEQ = pick(b.masterEQ, mine.masterEQ, theirs.masterEQ, twoWay, &report)
        result.feel = pick(b.feel, mine.feel, theirs.feel, twoWay, &report)
        result.studioMix = pick(b.studioMix, mine.studioMix, theirs.studioMix, twoWay, &report)
        result.sections = list(base.map(\.sections), mine.sections, theirs.sections, &report, combine: nil)
        // I47: both sides' notes are kept; the same note edited on both keeps the newer resolution.
        let mergedNotes = list(base?.notes ?? [], mine.notes ?? [], theirs.notes ?? [], &report, combine: nil)
        result.notes = mergedNotes.isEmpty ? nil : mergedNotes
        result.patterns = list(base.map(\.patterns), mine.patterns, theirs.patterns, &report) { o, m, t, r in
            var p = m
            p.length = pick(o?.length ?? m.length, m.length, t.length, o == nil, &r)
            p.chords = list(o?.chords, m.chords, t.chords, &r, combine: nil)
            p.drums = list(o?.drums, m.drums, t.drums, &r, combine: nil)
            let notes = list(o?.notes ?? [], m.notes ?? [], t.notes ?? [], &r, combine: nil)
            p.notes = notes.isEmpty && m.notes == nil ? nil : notes
            return p
        }
        let assets = Set((mine.audioAssets ?? []).map(\.id))
        result.tracks = list(base.map(\.tracks), mine.tracks, theirs.tracks, &report) { o, m, t, r in
            var track = m
            let original = o ?? m, two = o == nil
            track.gain = pick(original.gain, m.gain, t.gain, two, &r)
            track.pan = pick(original.pan, m.pan, t.pan, two, &r)
            track.mute = pick(original.mute, m.mute, t.mute, two, &r)
            track.solo = pick(original.solo, m.solo, t.solo, two, &r)
            track.name = pick(original.name, m.name, t.name, two, &r)
            track.presetVersion = pick(original.presetVersion, m.presetVersion, t.presetVersion, two, &r)
            track.locked = pick(original.locked, m.locked, t.locked, two, &r)
            track.dynamics = pick(original.dynamics, m.dynamics, t.dynamics, two, &r)
            track.equalizer = pick(original.equalizer, m.equalizer, t.equalizer, two, &r)
            track.studioSound = pick(original.studioSound, m.studioSound, t.studioSound, two, &r)
            // 59: the pads that keep their own sample over a recorded kit belong with the pad
            // samples: merged only while their side left the samples alone, else mine stay.
            let theirSamplesKept = t.padSamples == original.padSamples && t.padEdits == original.padEdits
            if theirSamplesKept { track.studioKitOwnPads = pick(original.studioKitOwnPads, m.studioKitOwnPads, t.studioKitOwnPads, two, &r) }
            if t.instrumentSample != original.instrumentSample || t.padSamples != original.padSamples || t.padEdits != original.padEdits { r.keptSounds += 1 }
            track.clips = list(o?.clips, m.clips, t.clips, &r, combine: nil).filter { $0.sourceAssetID.map(assets.contains) ?? true }
            return track
        }
        // A track added on the other device keeps its notes but uses built-in sounds.
        for i in result.tracks.indices where !mine.tracks.contains(where: { $0.id == result.tracks[i].id }) {
            if result.tracks[i].instrumentSample != nil || result.tracks[i].padSamples != nil { report.keptSounds += 1 }
            result.tracks[i].instrumentSample = nil; result.tracks[i].padSamples = nil; result.tracks[i].padEdits = nil
            // 59: its recorded instrument or kit is only an id and travels; own pads without their samples do not.
            result.tracks[i].studioKitOwnPads = nil
        }
        // Patterns no clip uses any more are dropped.
        // Variant lists may point at patterns the other side removed.
        let available = Set(result.patterns.map(\.id))
        for t in result.tracks.indices { for c in result.tracks[t].clips.indices {
            let kept = (result.tracks[t].clips[c].variants ?? []).filter { available.contains($0) && $0 != result.tracks[t].clips[c].patternID }
            result.tracks[t].clips[c].variants = kept.isEmpty ? nil : Array(kept.prefix(3))
        } }
        result.removeUnusedPatterns()
        result.performanceTakes = mine.performanceTakes
        result.audioTracks = audioTracks(base: base?.audioTracks, mine: mine.audioTracks, theirs: theirs.audioTracks, &report)
        if result.audioTracks != mine.audioTracks { AudioTrackEditing.normalize(&result) }
        try result.validate()
        return (result, report)
    }

    /// 60 · Mine, with the settings of each audio track their side also has merged three-way.
    static func audioTracks(base: [AudioTrack]?, mine: [AudioTrack]?, theirs: [AudioTrack]?, _ report: inout Report) -> [AudioTrack]? {
        guard let mine, let theirs else { return mine }
        return mine.map { m in
            guard let t = theirs.first(where: { $0.id == m.id }), t != m else { return m }
            let o = base?.first { $0.id == m.id }
            let original = o ?? m, two = o == nil
            var track = m
            track.gain = pick(original.gain, m.gain, t.gain, two, &report)
            track.pan = pick(original.pan, m.pan, t.pan, two, &report)
            track.mute = pick(original.mute, m.mute, t.mute, two, &report)
            track.solo = pick(original.solo, m.solo, t.solo, two, &report)
            track.name = pick(original.name, m.name, t.name, two, &report)
            track.color = pick(original.color, m.color, t.color, two, &report)
            track.kind = pick(original.kind, m.kind, t.kind, two, &report)
            track.input = pick(original.input, m.input, t.input, two, &report)
            track.inserts = pick(original.inserts, m.inserts, t.inserts, two, &report)
            track.sends = pick(original.sends, m.sends, t.sends, two, &report)
            track.tune = pick(original.tune, m.tune, t.tune, two, &report)
            // A real double names one of my takes; theirs may not exist here.
            let double = pick(original.double, m.double, t.double, two, &report)
            if double?.take.map({ take in (m.takeGroups ?? []).contains { $0.take(take) != nil } }) ?? true { track.double = double }
            if t.clips != original.clips || t.takeGroups != original.takeGroups || t.harmonies != original.harmonies { report.keptSounds += 1 }
            return track
        }
    }

    static func pick<T: Equatable>(_ base: T, _ mine: T, _ theirs: T, _ twoWay: Bool, _ report: inout Report) -> T {
        if mine == theirs { return mine }
        if twoWay { report.conflicts += 1; return mine }
        if mine == base { report.takenFromTheirs += 1; return theirs }
        if theirs == base { return mine }
        report.conflicts += 1
        return mine
    }

    /// Merges an ordered list of identified values. Order follows `mine`, with
    /// elements new in `theirs` inserted after their preceding neighbour.
    static func list<T: Identifiable & Equatable>(_ base: [T]?, _ mine: [T], _ theirs: [T], _ report: inout Report,
                                                   combine: ((T?, T, T, inout Report) -> T)?) -> [T] where T.ID == UUID {
        let baseByID = Dictionary((base ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let theirsByID = Dictionary(theirs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mineIDs = Set(mine.map(\.id))
        var output: [T] = []
        for m in mine {
            let o = baseByID[m.id]
            if let t = theirsByID[m.id] {
                if m == t { output.append(m) }
                else if let combine { output.append(combine(o, m, t, &report)) }
                else { output.append(pick(o ?? m, m, t, base == nil || o == nil, &report)) }
            } else if base != nil, let o {
                // Deleted on their side.
                if m == o { report.removed += 1 } else { report.conflicts += 1; output.append(m) }
            } else {
                output.append(m)            // added on my side (or no base)
            }
        }
        // Elements new on their side, placed after the closest earlier element they had.
        for (index, t) in theirs.enumerated() where !mineIDs.contains(t.id) {
            if base != nil, let o = baseByID[t.id] {
                // I deleted it; keep it only if they changed it.
                if t != o { report.conflicts += 1 } else { continue }
            } else { report.added += 1 }
            let anchor = theirs[..<index].last { item in output.contains { $0.id == item.id } }
            let position = anchor.flatMap { a in output.firstIndex { $0.id == a.id } }.map { $0 + 1 } ?? output.count
            output.insert(t, at: position)
        }
        return output
    }
}
