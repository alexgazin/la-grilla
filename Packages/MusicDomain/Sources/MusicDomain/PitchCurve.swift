import Foundation

// MARK: - 60 · Pitch graph edits → the 100 fps target-pitch curve (architect A2.3; group H)
//
// Each sung note's pitch track is split into s = c + d + v + r: the note's centre, its drift below
// 2 Hz, its vibrato (the 4–8 Hz band) and what is left. The target is c′ + d·(1 − flatten) +
// v·vibratoScale + r, where c′ is the edited centre (a dragged note, exact) or, with "Snap to scale",
// the nearest note of the scale pulled by the take's amount. Between notes the corrections (not the
// pitches) blend over a 30–60 ms cosine, so slides stay natural, and "Speed" pulls every correction
// in with its time constant (0 = robot). Note start and end shifts form a monotonic time map. The
// renderer (`lg_tune_render`, group T) takes the curve as target Hz per analysis frame, 0 where the
// voice stays as sung.

public enum PitchCurve {
    public static let framesPerSecond = VoiceTakeFrames.framesPerSecond
    /// Corrections under half a cent leave the source alone.
    static let silentSemitones = 0.005

    /// The notes a take snaps to: a pitch-class set, and where the take follows the chords, the chord
    /// tones by take time (with the scale between chords).
    public struct Snap: Equatable, Sendable {
        public var classes: Set<Int>
        public var chords: [ChordWindow]
        public struct ChordWindow: Equatable, Sendable {
            public var start: Double
            public var end: Double
            public var classes: Set<Int>
        }
        public init(classes: Set<Int>, chords: [ChordWindow] = []) { self.classes = classes; self.chords = chords }
        public static let chromatic = Snap(classes: Set(0..<12))
        public func classes(at seconds: Double) -> Set<Int> {
            chords.last { $0.start <= seconds && seconds < $0.end }?.classes ?? classes
        }
    }

    /// What `take` snaps to in `project`: the take's scale or handpan layout, else the song's
    /// (`Project.pitchClasses`, which covers the 9 handpan layouts), chord tones where the take
    /// follows the chords (through the clips of `track` that play it), or every semitone.
    public static func snap(for take: VoiceTakeData, project: Project, track: AudioTrack?) -> Snap {
        let scale = take.snapScale?.pitchClasses ?? project.pitchClasses
        switch take.scale ?? .song {
        case .chromatic: return .chromatic
        case .song: return Snap(classes: scale)
        case .chordTones:
            guard let track else { return Snap(classes: scale) }
            let timeline = ChordTones.timeline(project)
            var windows: [Snap.ChordWindow] = []
            for span in SungLine.spans(project, track: track) where span.assetID == take.assetID {
                for chord in ChordTones.spans(in: span.start..<span.end, of: timeline) {
                    let tones = ChordTones.highlight(chord.chord, transpose: chord.transpose).tones
                    let from = span.offset + AudioTrackEditing.seconds(ticks: chord.range.lowerBound, bpm: project.bpm)
                    let to = span.offset + AudioTrackEditing.seconds(ticks: chord.range.upperBound, bpm: project.bpm)
                    windows.append(Snap.ChordWindow(start: from, end: to, classes: tones))
                }
            }
            return Snap(classes: scale, chords: windows.sorted { $0.start < $1.start })
        }
    }

    /// The nearest note of `classes` to a fractional MIDI pitch (ties go down); the pitch rounded
    /// when the set is empty.
    public static func snapped(_ pitch: Double, to classes: Set<Int>) -> Double {
        guard !classes.isEmpty, classes.count < 12 else { return pitch.rounded() }
        let low = Int(pitch.rounded(.down))
        var best: Int?
        for candidate in (low - 6)...(low + 7) where classes.contains(((candidate % 12) + 12) % 12) {
            guard let current = best else { best = candidate; continue }
            let a = abs(Double(candidate) - pitch), b = abs(Double(current) - pitch)
            if a < b - 1e-9 { best = candidate }
        }
        return Double(best ?? Int(pitch.rounded()))
    }

    /// The centre a note is heading to, as fractional MIDI: its dragged centre when edited, else with
    /// "Snap to scale" the nearest scale note pulled by the take's amount; unsure notes stay as sung
    /// until touched (design §2.2).
    public static func targetCenter(of note: SungNote, take: VoiceTakeData, snap: Snap) -> Double {
        if let center = take.edit(for: note.id)?.center { return center }
        guard let amount = take.amount, amount > 0, !note.isUnsure else { return note.pitch }
        let goal = snapped(note.pitch, to: snap.classes(at: note.onset + note.duration / 2))
        return note.pitch + (goal - note.pitch) * amount
    }

    /// True when the note sits on a note of the snap set (within 10 cents): "in key".
    public static func inKey(_ pitch: Double, snap: Snap, at seconds: Double) -> Bool {
        abs(snapped(pitch, to: snap.classes(at: seconds)) - pitch) <= 0.1
    }

    // MARK: Decomposition

    public struct Decomposition: Equatable, Sendable {
        /// The note's first frame.
        public var first: Int
        public var center: Double
        /// Per frame from `first`: the source (fractional MIDI, gaps filled), drift, vibrato and the rest.
        public var source: [Double]
        public var drift: [Double]
        public var vibrato: [Double]
        public var residual: [Double]
        public var voiced: [Bool]
        public var count: Int { source.count }
    }

    /// Zero-phase second-order Butterworth low-pass (forward then backward) at `hertz` for 100 fps
    /// frames, started at rest on the edge values so a note's ends do not ring.
    static func lowPass(_ x: [Double], hertz: Double) -> [Double] {
        guard !x.isEmpty else { return [] }
        let k = tan(Double.pi * hertz / framesPerSecond), norm = 1 / (1 + 2.squareRoot() * k + k * k)
        let b0 = k * k * norm, b1 = 2 * b0, b2 = b0
        let a1 = 2 * (k * k - 1) * norm, a2 = (1 - 2.squareRoot() * k + k * k) * norm
        func pass(_ input: [Double]) -> [Double] {
            var output = input
            var x1 = input[0], x2 = input[0], y1 = input[0], y2 = input[0]
            for n in input.indices {
                let value = b0 * input[n] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                x2 = x1; x1 = input[n]; y2 = y1; y1 = value
                output[n] = value
            }
            return output
        }
        return Array(pass(Array(pass(x).reversed())).reversed())
    }

    /// Splits a note's pitch track into centre, drift (< 2 Hz), vibrato (4–8 Hz) and residual.
    public static func decompose(_ note: SungNote, frames: VoiceTakeFrames) -> Decomposition {
        let first = max(0, min(frames.count, VoiceTakeFrames.frame(note.onset)))
        let last = max(first, min(frames.count, VoiceTakeFrames.frame(note.end)))
        var source = [Double](), voiced = [Bool]()
        source.reserveCapacity(last - first)
        var previous: Double?
        for k in first..<last {
            if let midi = frames.midi(k) { source.append(midi); voiced.append(true); previous = midi }
            else { source.append(previous ?? note.pitch); voiced.append(false) }
        }
        // Leading gaps take the first voiced value.
        if let firstVoiced = voiced.firstIndex(of: true) { for k in 0..<firstVoiced { source[k] = source[firstVoiced] } }
        let slow = lowPass(source, hertz: 2)
        let fast = lowPass(zip(source, slow).map { $0 - $1 }, hertz: 12)
        let drift = slow.map { $0 - note.pitch }
        let residual = source.indices.map { source[$0] - slow[$0] - fast[$0] }
        return Decomposition(first: first, center: note.pitch, source: source, drift: drift, vibrato: fast, residual: residual, voiced: voiced)
    }

    // MARK: The curve

    public struct TimePoint: Equatable, Sendable {
        public var source: Double
        public var target: Double
        public init(source: Double, target: Double) { self.source = source; self.target = target }
    }

    public struct Curve: Equatable, Sendable {
        /// Target Hz per analysis frame; 0 = the source stays as sung there.
        public var targetHz: [Float]
        /// Formant shift in semitones per frame; nil = none anywhere.
        public var formant: [Float]?
        /// Monotonic source → target seconds; empty = identity.
        public var timeMap: [TimePoint]
        /// The largest pitch move in semitones (WORLD takes over beyond 5 when it is available).
        public var largestShift: Double
        public var isIdentity: Bool { formant == nil && timeMap.isEmpty && targetHz.allSatisfy { $0 == 0 } }
        /// Fractional MIDI the voice is heading to at frame `k` (nil where it stays as sung).
        public func midi(_ k: Int) -> Double? {
            guard targetHz.indices.contains(k), targetHz[k] > 0 else { return nil }
            return 69 + 12 * log2(Double(targetHz[k]) / 440)
        }
    }

    /// The target curve of a take: one value per analysis frame of `frames`.
    public static func curve(take: VoiceTakeData, frames: VoiceTakeFrames, snap: Snap) -> Curve {
        let count = frames.count
        let notes = take.notes.sorted { $0.onset < $1.onset }
        var steps: [(start: Double, end: Double, delta: Double)] = []
        for note in notes {
            steps.append((note.onset, note.end, targetCenter(of: note, take: take, snap: snap) - note.pitch))
        }
        let centre = centreCorrections(steps, frames: frames, speedMs: take.speedMs ?? VoiceTakeData.defaultSpeedMs)
        var local = [Double](repeating: 0, count: count)
        var formant: [Float]?
        for note in notes {
            let edit = take.edit(for: note.id)
            let flatten = edit?.flatten ?? 0
            let vibrato = edit?.vibratoScale ?? (take.keepVibrato == false && !note.isUnsure ? 0 : 1)
            let shift = edit?.formantSemitones ?? 0
            guard flatten != 0 || vibrato != 1 || shift != 0 else { continue }
            let parts = decompose(note, frames: frames)
            let ramp = 3.0   // frames (30 ms) of fade at each end
            for i in 0..<parts.count {
                let k = parts.first + i
                guard k < count else { break }
                let edge = min(Double(i) + 0.5, Double(parts.count - i) - 0.5)
                let envelope = edge >= ramp ? 1 : 0.5 - 0.5 * cos(Double.pi * max(0, edge) / ramp)
                local[k] += envelope * (-flatten * parts.drift[i] + (vibrato - 1) * parts.vibrato[i])
                if shift != 0 {
                    if formant == nil { formant = [Float](repeating: 0, count: count) }
                    formant?[k] = Float(shift * envelope)
                }
            }
        }
        var target = [Float](repeating: 0, count: count)
        var largest = 0.0
        for k in 0..<count {
            guard let source = frames.midi(k) else { continue }
            let delta = centre[k] + local[k]
            guard abs(delta) >= silentSemitones else { continue }
            largest = max(largest, abs(delta))
            target[k] = Float(440 * pow(2, (source + delta - 69) / 12))
        }
        return Curve(targetHz: target, formant: formant, timeMap: timeMap(take: take, notes: notes, duration: max(frames.seconds, notes.last?.end ?? 0)),
                     largestShift: largest)
    }

    /// The centre corrections per frame: constant inside each note, a 30–60 ms raised cosine between
    /// neighbouring notes, then pulled in with the speed's time constant. A rest of 100 ms or more
    /// starts again from the voice as sung.
    static func centreCorrections(_ steps: [(start: Double, end: Double, delta: Double)], frames: VoiceTakeFrames, speedMs: Double) -> [Double] {
        let count = frames.count
        var step = [Double](repeating: 0, count: count)
        for note in steps {
            let from = max(0, VoiceTakeFrames.frame(note.start)), to = min(count, max(from, VoiceTakeFrames.frame(note.end)))
            for k in from..<to { step[k] = note.delta }
        }
        for (index, note) in steps.enumerated() {
            guard index + 1 < steps.count else { continue }
            let next = steps[index + 1]
            let gap = next.start - note.end
            guard gap < 0.1, note.delta != next.delta else { continue }
            let middle = (note.end + next.start) / 2
            let width = max(0.03, min(0.06, gap + 0.03))
            let a = max(0, VoiceTakeFrames.frame(middle - width / 2)), b = min(count, VoiceTakeFrames.frame(middle + width / 2))
            guard b > a else { continue }
            for k in a..<b {
                let x = (Double(k - a) + 0.5) / Double(b - a)
                step[k] = note.delta + (next.delta - note.delta) * (0.5 - 0.5 * cos(Double.pi * x))
            }
        }
        guard speedMs > 0 else { return step }
        let alpha = 1 - exp(-(1000 / framesPerSecond) / speedMs)
        var state = 0.0, silent = 0
        var result = step
        for k in 0..<count {
            if frames.f0[k] <= 0 { silent += 1; if silent >= 10 { state = 0 } }
            else { silent = 0 }
            state += alpha * (step[k] - state)
            result[k] = state
        }
        return result
    }

    /// Start and end shifts as a monotonic time map: every note boundary is a point, shifted ones
    /// move; empty when no note moves.
    public static func timeMap(take: VoiceTakeData, notes: [SungNote], duration: Double) -> [TimePoint] {
        guard (take.edits ?? []).contains(where: { ($0.startShift ?? 0) != 0 || ($0.endShift ?? 0) != 0 }) else { return [] }
        var points = [TimePoint(source: 0, target: 0)]
        for note in notes {
            let edit = take.edit(for: note.id)
            points.append(TimePoint(source: note.onset, target: note.onset + (edit?.startShift ?? 0)))
            points.append(TimePoint(source: note.end, target: note.end + (edit?.endShift ?? 0)))
        }
        points.append(TimePoint(source: duration, target: duration))
        points.sort { $0.source < $1.source }
        var result: [TimePoint] = []
        for point in points {
            guard let last = result.last else { result.append(TimePoint(source: point.source, target: max(0, point.target))); continue }
            guard point.source > last.source + 0.0005 else { continue }
            // Each segment keeps at least a tenth of its length, so the map never folds back.
            let floor = last.target + 0.1 * (point.source - last.source)
            result.append(TimePoint(source: point.source, target: max(floor, point.target)))
        }
        return result
    }
}
