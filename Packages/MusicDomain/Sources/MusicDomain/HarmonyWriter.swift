import Foundation

// MARK: - 60 · Harmony lines written from the chord track by rules (architect A3; group H)
//
// 1. The lead is the track's sung line in song ticks (`SungLine`, through clips and the comp).
// 2. A lead note on a chord tone gets the chord tone at the rule's distance (third 3–4 st, fifth 7,
//    6–8 for diminished and augmented chords, sixth 8–9, octave 12), in the rule's direction and
//    never crossing the lead; when no chord tone lies at that distance, the nearest one beyond it.
// 3. A lead note off the chord, shorter than an eighth or under no chord moves in parallel through
//    the song's scale (two scale steps for a third): `Project.pitchClasses`, so handpans work too.
// 4. Voice leading: when the lead moves ≤ 2 st and the choice would jump > 5 st, the other valid
//    chord tone nearest the previous harmony note. Range: the lead ± 12.
// 5. Up to three lines. "Rebuild" keeps notes marked `edited`.

public enum HarmonyWriter {
    /// Lead notes shorter than this carry no harmony.
    static let shortestLead = 0.06

    /// The lead a harmony shadows: the track's sung line, one note at a time.
    public static func lead(_ project: Project, track: AudioTrack) -> [SungLine.Placed] {
        SungLine.monophonic(SungLine.notes(project, track: track)).filter { $0.note.duration >= shortestLead && $0.tick < project.length }
    }

    /// The rule's distances in semitones, its preferred distance and its direction.
    static func rule(_ interval: HarmonyInterval, chord: Chord?) -> (range: ClosedRange<Int>, up: Bool)? {
        let altered = chord.map { [.dim, .aug, .diminished7, .augmented7, .m7b5].contains($0.quality) } ?? false
        switch interval {
        case .thirdAbove: return (3...4, true)
        case .thirdBelow: return (3...4, false)
        case .fifthAbove: return (altered ? 6...8 : 7...7, true)
        case .fifthBelow: return (altered ? 6...8 : 7...7, false)
        case .sixthAbove: return (8...9, true)
        case .octaveAbove: return (12...12, true)
        case .octaveBelow: return (12...12, false)
        case .custom: return nil
        }
    }

    /// Scale steps for the parallel (diatonic) motion of each rule.
    static func scaleSteps(_ interval: HarmonyInterval) -> Int {
        switch interval {
        case .thirdAbove, .thirdBelow: 2
        case .fifthAbove, .fifthBelow: 4
        case .sixthAbove: 5
        case .octaveAbove, .octaveBelow, .custom: 0
        }
    }

    static func pc(_ value: Int) -> Int { ((value % 12) + 12) % 12 }

    /// Chord tones in the rule's direction within an octave of `lead`, nearest first.
    static func chordCandidates(lead: Int, tones: Set<Int>, up: Bool) -> [Int] {
        let range = up ? Array((lead + 1)...(lead + 12)) : Array(((lead - 12)...(lead - 1)).reversed())
        return range.filter { tones.contains(pc($0)) }
    }

    /// The chord tone at the rule's distance, or the nearest beyond it (ties to the closer one).
    static func chordTone(lead: Int, tones: Set<Int>, range: ClosedRange<Int>, up: Bool) -> Int? {
        let candidates = chordCandidates(lead: lead, tones: tones, up: up)
        if let inside = candidates.first(where: { range.contains(abs($0 - lead)) }) { return inside }
        return candidates.min { a, b in
            let da = distance(abs(a - lead), to: range), db = distance(abs(b - lead), to: range)
            return da == db ? abs(a - lead) < abs(b - lead) : da < db
        }
    }
    static func distance(_ value: Int, to range: ClosedRange<Int>) -> Int { value < range.lowerBound ? range.lowerBound - value : max(0, value - range.upperBound) }

    /// `steps` scale steps from `pitch` (snapped into the scale first, ties down) through `classes`.
    static func diatonic(_ pitch: Int, steps: Int, up: Bool, classes: Set<Int>) -> Int {
        var current = Int(PitchCurve.snapped(Double(pitch), to: classes))
        guard !classes.isEmpty else { return current + (up ? 1 : -1) * 2 * steps }
        var moved = 0
        while moved < steps {
            current += up ? 1 : -1
            if classes.contains(pc(current)) { moved += 1 }
        }
        return current
    }

    /// The notes of a new `interval` line over `lead`.
    public static func notes(_ interval: HarmonyInterval, lead: [SungLine.Placed], project: Project) -> [HarmonyNote] {
        let timeline = ChordTones.timeline(project)
        let classes = project.pitchClasses
        var result: [HarmonyNote] = []
        var previous: (lead: Int, harmony: Int)?
        for placed in lead {
            let pitch = placed.pitch
            let id = StableID.uuid("harmony|\(interval.rawValue)|\(placed.note.id.uuidString)|\(placed.tick)")
            guard interval != .custom else {
                result.append(HarmonyNote(id: id, tick: placed.tick, duration: placed.duration, pitch: max(0, min(127, pitch)), source: placed.note.id))
                continue
            }
            let span = ChordTones.span(at: placed.tick, in: timeline)
            let tones = span.map { ChordTones.highlight($0.chord, transpose: $0.transpose).tones }
            guard let rule = rule(interval, chord: span?.chord) else { continue }
            var choice: Int
            if let tones, tones.contains(pc(pitch)), placed.duration >= ppq / 2, let tone = chordTone(lead: pitch, tones: tones, range: rule.range, up: rule.up) {
                choice = tone
                // Voice leading: a small lead step should not make the harmony leap.
                if let previous, abs(pitch - previous.lead) <= 2, abs(choice - previous.harmony) > 5 {
                    let options = chordCandidates(lead: pitch, tones: tones, up: rule.up)
                    if let closer = options.min(by: { abs($0 - previous.harmony) < abs($1 - previous.harmony) }), abs(closer - previous.harmony) < abs(choice - previous.harmony) {
                        choice = closer
                    }
                }
            } else if rule.range.lowerBound == 12 {
                choice = pitch + (rule.up ? 12 : -12)
            } else {
                choice = diatonic(pitch, steps: scaleSteps(interval), up: rule.up, classes: classes)
                if rule.up ? choice <= pitch : choice >= pitch { choice = pitch + (rule.up ? 12 : -12) }
            }
            while choice > pitch + 12 { choice -= 12 }
            while choice < pitch - 12 { choice += 12 }
            guard (0...127).contains(choice) else { continue }
            result.append(HarmonyNote(id: id, tick: placed.tick, duration: min(placed.duration, project.length - placed.tick), pitch: choice, source: placed.note.id))
            previous = (pitch, choice)
        }
        return result.filter { $0.duration > 0 }
    }

    /// The line written again from the lead; notes the musician edited stay, and generated notes
    /// that would overlap them are left out.
    public static func rebuild(_ line: HarmonyLine, lead: [SungLine.Placed], project: Project) -> HarmonyLine {
        var result = line
        let kept = line.notes.filter { $0.edited == true }
        let fresh = notes(line.interval, lead: lead, project: project).filter { note in
            !kept.contains { $0.tick < note.tick + note.duration && note.tick < $0.tick + $0.duration }
        }
        result.notes = (kept + fresh).sorted { $0.tick < $1.tick }
        return result
    }

    /// Default pans of the three lines: left, right, centre.
    public static func defaultPan(_ index: Int) -> Double { [-0.35, 0.35, 0][max(0, min(2, index))] }

    /// Adds a line by the rules to an audio track; returns its id.
    @discardableResult
    public static func addLine(_ interval: HarmonyInterval, track trackID: UUID, to project: inout Project) throws -> UUID {
        guard let index = project.audioTracks?.firstIndex(where: { $0.id == trackID }) else { throw MusicError.invalidProject }
        let track = project.audioTracks![index]
        let count = track.harmonies?.count ?? 0
        guard count < HarmonyLine.maximumLines else { throw MusicError.limit }
        let line = HarmonyLine(interval: interval, notes: notes(interval, lead: lead(project, track: track), project: project), pan: defaultPan(count))
        project.audioTracks![index].harmonies = (track.harmonies ?? []) + [line]
        AudioTrackEditing.normalize(&project)
        return line.id
    }

    /// Rewrites every line of a track from its lead (edited notes stay).
    public static func rebuildAll(track trackID: UUID, in project: inout Project) {
        guard let index = project.audioTracks?.firstIndex(where: { $0.id == trackID }), let lines = project.audioTracks![index].harmonies else { return }
        let lead = lead(project, track: project.audioTracks![index])
        project.audioTracks![index].harmonies = lines.map { rebuild($0, lead: lead, project: project) }
    }

    /// Harmony notes more than 7 semitones from the sung note they shadow (design §3.2). Octave lines
    /// are octaves on purpose and do not count.
    public static func farFromVoice(_ line: HarmonyLine, lead: [SungLine.Placed]) -> Int {
        guard ![.octaveAbove, .octaveBelow].contains(line.interval) else { return 0 }
        let sung = Dictionary(lead.map { ($0.note.id, $0.note.pitch) }, uniquingKeysWith: { first, _ in first })
        return line.notes.filter { note in note.source.flatMap { id in sung[id] }.map { pitch in abs(Double(note.pitch) - pitch) > 7 } ?? false }.count
    }

    /// True when chords sound somewhere under the lead (otherwise harmonies follow the scale).
    public static func hasChords(_ project: Project, under lead: [SungLine.Placed]) -> Bool {
        let timeline = ChordTones.timeline(project)
        return lead.contains { ChordTones.span(at: $0.tick, in: timeline) != nil }
    }
}

// MARK: - Rendering a harmony line from the lead's voice (architect A3 "Render")

/// One harmony line's render: the lead's comped voice flattened over the line's bars, and the target
/// curve "harmony pitch + (source − sung centre) × 0.7", which keeps the singer's vibrato and scoops.
public struct HarmonyRenderJob: Equatable, Sendable {
    public var lineID: UUID
    public var trackID: UUID
    /// Where the render starts in the song and how long it is.
    public var startTick: Int
    public var seconds: Double
    /// The flattened lead, mono, at `job.rate`.
    public var source: [Float]
    public var job: TuneRenderJob
    /// Where the line sings, seconds from the start (the render is silent elsewhere).
    public var notes: [OoChoir.Note]
}

public enum HarmonyRenderPlan {
    /// How much of the singer's own movement (vibrato, scoops) the harmony keeps.
    public static let followAmount = 0.7
    static let margin = 0.25

    /// The render of `line`, or nil when it has no notes or the lead's takes are not at hand.
    public static func job(line: HarmonyLine, track: AudioTrack, project: Project, frames: (UUID) -> VoiceTakeFrames?,
                           audio: (UUID) -> TakeFileReader.Audio?) -> HarmonyRenderJob? {
        let notes = line.notes.sorted { $0.tick < $1.tick }
        guard line.muted != true, let first = notes.first, let last = notes.max(by: { $0.tick + $0.duration < $1.tick + $1.duration }) else { return nil }
        let bpm = project.bpm
        let start = max(0, first.tick - AudioTrackEditing.ticks(seconds: margin, bpm: bpm))
        let end = min(project.length, last.tick + last.duration + AudioTrackEditing.ticks(seconds: margin, bpm: bpm))
        guard end > start else { return nil }
        let seconds = AudioTrackEditing.seconds(ticks: end - start, bpm: bpm)
        let spans = SungLine.spans(project, track: track).filter { $0.end > start && $0.start < end }
        var firstAudio: TakeFileReader.Audio?
        for span in spans where firstAudio == nil { firstAudio = audio(span.assetID) }
        guard let firstAudio else { return nil }
        let rate = firstAudio.rate
        let count = Int(seconds * rate)
        var source = [Float](repeating: 0, count: count)
        var cache: [UUID: [Float]] = [:]
        for span in spans {
            guard let take = audio(span.assetID) else { continue }
            let mono = cache[span.assetID] ?? take.mono
            cache[span.assetID] = mono
            let from = max(span.start, start), to = min(span.end, end)
            let a = Int(AudioTrackEditing.seconds(ticks: from - start, bpm: bpm) * rate), b = min(count, Int(AudioTrackEditing.seconds(ticks: to - start, bpm: bpm) * rate))
            guard b > a else { continue }
            let takeStart = span.offset + AudioTrackEditing.seconds(ticks: from - span.start, bpm: bpm)
            for index in a..<b {
                let position = (takeStart + Double(index - a) / rate) * take.rate
                let i = Int(position), frac = Float(position - Double(i))
                guard i >= 0, i + 1 < mono.count else { continue }
                source[index] = mono[i] + (mono[i + 1] - mono[i]) * frac
            }
        }
        // f0 of the flattened lead and the sung centre under each frame.
        let frameCount = Int(ceil(seconds * VoiceTakeFrames.framesPerSecond))
        var sourceHz = [Float](repeating: 0, count: frameCount), voiced = sourceHz, target = sourceHz
        let lead = SungLine.notes(project, track: track, range: start..<end)
        let byNote = Dictionary(lead.map { ($0.note.id, $0) }, uniquingKeysWith: { first, _ in first })
        for k in 0..<frameCount {
            let tick = start + AudioTrackEditing.ticks(seconds: Double(k) / VoiceTakeFrames.framesPerSecond, bpm: bpm)
            guard let span = spans.last(where: { $0.start <= tick && tick < $0.end }), let takeFrames = frames(span.assetID) else { continue }
            let takeFrame = VoiceTakeFrames.frame(span.offset + AudioTrackEditing.seconds(ticks: tick - span.start, bpm: bpm))
            guard takeFrames.f0.indices.contains(takeFrame) else { continue }
            sourceHz[k] = takeFrames.f0[takeFrame]
            voiced[k] = takeFrames.voiced[takeFrame]
            guard sourceHz[k] > 0, let note = notes.last(where: { $0.tick <= tick && tick < $0.tick + $0.duration }) else { continue }
            let midi = 69 + 12 * log2(Double(sourceHz[k]) / 440)
            let centre = note.source.flatMap { byNote[$0]?.note.pitch } ?? midi
            target[k] = Float(440 * pow(2, (Double(note.pitch) + (midi - centre) * followAmount - 69) / 12))
        }
        let formant = (line.formantSemitones ?? 0) == 0 ? nil : [Float](repeating: Float(line.formantSemitones ?? 0), count: frameCount)
        let timeline = notes.map { OoChoir.Note(start: AudioTrackEditing.seconds(ticks: $0.tick - start, bpm: bpm),
                                                end: AudioTrackEditing.seconds(ticks: $0.tick + $0.duration - start, bpm: bpm), pitch: Double($0.pitch)) }
        let map = spreadMap(line: line, notes: timeline, seconds: seconds)
        let curve = PitchCurve.Curve(targetHz: target, formant: formant, timeMap: map, largestShift: 0)
        let largest = zip(target, sourceHz).reduce(0.0) { result, pair in
            pair.0 > 0 && pair.1 > 0 ? max(result, abs(12 * log2(Double(pair.0) / Double(pair.1)))) : result
        }
        let engine = TuneEngine.choose(largestShift: largest, formant: formant != nil)
        let shas = spans.map { span in (project.audioAssets?.first { record in record.id == span.assetID }?.sha256 ?? span.assetID.uuidString) + "@\(span.offset)/\(span.start)-\(span.end)" }
        let key = TuneRenderKey.key(dry: shas, curve: curve, engine: engine, extra: "harmony|\(start)|\(end)|\(bpm)|" + timeline.map { "\($0.start):\($0.end)" }.joined(separator: ","))
        let job = TuneRenderJob(rate: rate, channels: 1, engine: engine, sourceHz: sourceHz, voiced: voiced, targetHz: target, formant: formant, timeMap: map, key: key)
        return HarmonyRenderJob(lineID: line.id, trackID: track.id, startTick: start, seconds: seconds, source: source, job: job, notes: timeline)
    }

    /// The seeded timing spread: each note's start moves by up to ± the line's looseness (nil = 15 ms).
    static func spreadMap(line: HarmonyLine, notes: [OoChoir.Note], seconds: Double) -> [PitchCurve.TimePoint] {
        let spread = (line.spreadMs ?? 15) / 1000
        guard spread > 0, !notes.isEmpty else { return [] }
        var random = SeededRandom(seed: StableID.seed("spread|" + line.id.uuidString))
        var points = [PitchCurve.TimePoint(source: 0, target: 0)]
        for note in notes {
            let unit = Double(random.next() % 10_000) / 10_000 * 2 - 1
            points.append(PitchCurve.TimePoint(source: note.start, target: note.start + unit * spread))
        }
        points.append(PitchCurve.TimePoint(source: seconds, target: seconds))
        points.sort { $0.source < $1.source }
        var result: [PitchCurve.TimePoint] = []
        for point in points {
            guard let last = result.last else { result.append(point); continue }
            guard point.source > last.source + 0.0005 else { continue }
            result.append(PitchCurve.TimePoint(source: point.source, target: max(last.target + 0.1 * (point.source - last.source), point.target)))
        }
        return result
    }

    /// Silence outside the line's notes (20 ms fades), so the harmony never doubles the lead.
    public static func gate(_ samples: [Float], notes: [OoChoir.Note], rate: Double, spread: Double = 0.03) -> [Float] {
        var gain = [Float](repeating: 0, count: samples.count)
        let fade = 0.02 * rate
        for note in notes {
            let a = Int((note.start - spread) * rate), b = Int((note.end + spread) * rate)
            for index in max(0, a)..<min(samples.count, max(max(0, a), b)) {
                let edge = min(Double(index - a), Double(b - index))
                gain[index] = max(gain[index], Float(min(1, edge / fade)))
            }
        }
        return zip(samples, gain).map { $0 * $1 }
    }

    /// Renders the line from the voice; when the engine cannot, the notes on the "oo" choir
    /// (`voice` false: the studio says so, design §3.5).
    public static func render(_ job: HarmonyRenderJob, renderer: any TuneRendering) -> (samples: [Float], voice: Bool) {
        if let voice = renderer.render(job.job, source: job.source), !voice.isEmpty {
            return (gate(voice, notes: job.notes, rate: job.job.rate), true)
        }
        return (OoChoir.render(job.notes, seconds: job.seconds, rate: job.job.rate), false)
    }
}
