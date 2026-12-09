import AudioDSP
import Foundation

// MARK: - 59 · Voice → notes (architect B1)
//
// Frames (10 ms: f0, voicing, level, onset function, timbre) and onsets come from group E's C++
// analyzer (`GrillaVoice.h`). Wherever it is unavailable (it could not be created, or a test asks), `VoiceAnalysisSession`
// builds the same frames in Swift: pitch from the build-58 YIN (`VoiceAnalyzer.frames`), level,
// spectral flux and timbre from a small FFT. Musical decisions are made here, the same way for
// both: segmentation (onsets, gaps, energy dips and pitch plateaus, so repeated notes split and
// slides do not), the continuous pitch curve kept as bends, vibrato found and stored as parameters,
// velocity from loudness. Everything runs on the device; nothing is sent anywhere.

public enum VoiceTranscriber {
    /// Voicing probability a frame needs to count as sung.
    static let voicedThreshold: Float = 0.5
    /// Unvoiced gaps longer than this (frames) end a note.
    static let maximumGapFrames = 4
    /// Shortest note kept (seconds).
    static let minimumNoteSeconds = 0.07

    // MARK: Whole take

    /// Everything a take becomes in `mode`. `bpm` is the song tempo the take was recorded against
    /// (tempo-locked); a `freeTake` estimates its own tempo.
    public static func transcribe(_ signal: VoiceSignal, mode: VoiceMode, bpm: Double, freeTake: Bool,
                                  calibration: BeatboxCalibration? = nil) -> VoiceTranscription {
        var result = VoiceTranscription(mode: mode, duration: signal.duration, source: signal.source)
        switch mode {
        case .melody:
            result.notes = melody(signal)
            result.keys = KeyTempoEstimator.keys(notes: result.notes)
            if freeTake { result.tempo = KeyTempoEstimator.tempo(onsets: melodyOnsets(result.notes, signal: signal), duration: signal.duration) }
        case .beatbox:
            result.hits = BeatboxTranscriber.hits(signal, calibration: calibration)
            if freeTake { result.tempo = KeyTempoEstimator.tempo(onsets: result.hits.map { VoiceOnset(time: $0.onset, strength: Double($0.velocity) / 127) }, duration: signal.duration) }
        case .chords:
            let tempo = freeTake ? KeyTempoEstimator.tempo(onsets: signal.onsets, duration: signal.duration) : nil
            result.tempo = tempo
            let beats = ChordTranscriber.beats(duration: signal.duration, bpm: tempo?.bpm ?? bpm, firstBeat: tempo?.firstBeat ?? 0)
            let found = ChordTranscriber.chords(signal, beats: beats)
            result.chords = found.chords
            if found.monophonic { result.issues.insert(.monophonic) }
            result.notes = melody(signal).map { note in var draft = note; draft.confidence *= 0.6; draft.expression = nil; return draft }
            result.keys = KeyTempoEstimator.keys(notes: result.notes, chroma: ChordTranscriber.totalChroma(signal))
        }
        result.issues.formUnion(issues(signal, transcription: result))
        return result
    }

    /// The take's problems (design 5.8): nothing found, noise, a quiet or clipped take, too short.
    public static func issues(_ signal: VoiceSignal, transcription: VoiceTranscription) -> Set<VoiceIssue> {
        var found: Set<VoiceIssue> = []
        if signal.duration < VoiceTake.minimumSeconds { found.insert(.short) }
        if transcription.isEmpty { found.insert(.nothing) }
        if signal.clippedSamples >= 3 || signal.peak >= 0.999 { found.insert(.clipped) }
        let levels = signal.frames.map(\.decibels).sorted()
        if let loud = percentile(levels, 0.95), loud < -40 { found.insert(.quiet) }
        let voiced = signal.frames.filter { $0.voicedProb >= voicedThreshold && $0.f0 > 0 }.map(\.decibels).sorted()
        let unvoiced = signal.frames.filter { $0.voicedProb < voicedThreshold || $0.f0 <= 0 }.map(\.decibels).sorted()
        if transcription.mode == .melody, let signalLevel = percentile(voiced, 0.5), let floor = percentile(unvoiced, 0.5),
           unvoiced.count >= 10, signalLevel - floor < 12 { found.insert(.noisy) }
        let unsure = transcription.unsureCount, total = max(1, transcription.notes.count + transcription.hits.count + transcription.chords.count)
        if transcription.mode == .melody, unsure >= 3, Double(unsure) / Double(total) >= 0.3 { found.insert(.noisy) }
        if transcription.mode == .beatbox, BeatboxTranscriber.confused(transcription.hits) { found.insert(.confused) }
        return found
    }

    /// Onsets for the tempo of a melody: the analyzer's, else the notes' starts.
    static func melodyOnsets(_ notes: [TranscribedNote], signal: VoiceSignal) -> [VoiceOnset] {
        let fromNotes = notes.filter { !$0.slurred }.map { VoiceOnset(time: $0.onset, strength: Double($0.velocity) / 127) }
        return signal.onsets.count >= fromNotes.count ? signal.onsets : fromNotes
    }

    // MARK: Melody

    /// A segment of frames that becomes one note.
    struct Segment: Equatable {
        var start: Int
        var end: Int
        /// The note starts by sliding from the previous one (a pitch change with no attack).
        var slurred: Bool
        /// The onset that starts it, when there is one.
        var onset: Double?
    }

    /// The notes of a melody take, with bends, vibrato, velocity and confidence.
    public static func melody(_ signal: VoiceSignal) -> [TranscribedNote] {
        let frames = signal.frames
        guard frames.count >= 4 else { return [] }
        let hop = frameHop(frames)
        var midi = frames.map { frame -> Double? in
            guard frame.voicedProb >= voicedThreshold, frame.f0 >= 50, frame.f0 <= 2_200 else { return nil }
            return frame.midi
        }
        fixOctaves(&midi)
        let levels = frames.map(\.decibels)
        let onsets = normalizedOnsets(signal.onsets)
        var segments: [Segment] = []
        for run in voicedRuns(midi, maximumGap: maximumGapFrames) {
            segments += split(run, midi: midi, levels: levels, frames: frames, onsets: onsets, hop: hop)
        }
        var notes: [TranscribedNote] = []
        var peaks: [Double] = []
        for segment in segments {
            guard let made = note(segment, midi: midi, frames: frames, hop: hop) else { continue }
            notes.append(made.note); peaks.append(made.peak)
        }
        assignVelocities(&notes, peaks: peaks)
        return notes
    }

    static func frameHop(_ frames: [LGVoiceFrame]) -> Double {
        guard frames.count >= 2 else { return VoiceSignal.hop }
        let span = Double(frames[frames.count - 1].time - frames[0].time) / Double(frames.count - 1)
        return span.isFinite && span > 0.001 ? span : VoiceSignal.hop
    }

    /// Octave slips of one frame among its neighbours are moved back.
    static func fixOctaves(_ midi: inout [Double?]) {
        let original = midi
        for index in original.indices {
            guard let value = original[index] else { continue }
            let neighbours = original[max(0, index - 5)...min(original.count - 1, index + 5)].compactMap { $0 }.sorted()
            guard neighbours.count >= 5 else { continue }
            let median = neighbours[neighbours.count / 2]
            let jump = value - median
            for octave in [-24.0, -12, 12, 24] where abs(jump - octave) < 1.5 { midi[index] = value - octave }
        }
    }

    /// Runs of voiced frames, joined across gaps of at most `maximumGap` frames.
    static func voicedRuns(_ midi: [Double?], maximumGap: Int) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var start: Int?
        var last = -1
        for index in midi.indices where midi[index] != nil {
            if let open = start, index - last - 1 > maximumGap { runs.append(open..<(last + 1)); start = index }
            if start == nil { start = index }
            last = index
        }
        if let open = start { runs.append(open..<(last + 1)) }
        return runs
    }

    /// Onsets with strengths relative to the take's strongest one (0…1).
    static func normalizedOnsets(_ onsets: [VoiceOnset]) -> [VoiceOnset] {
        let reference = onsets.map(\.strength).filter { $0.isFinite && $0 > 0 }.max() ?? 1
        return onsets.filter { $0.time.isFinite && $0.strength.isFinite }.map { VoiceOnset(time: $0.time, strength: $0.strength / max(1e-9, reference)) }
    }

    /// The raw pitch of a run with short unvoiced gaps filled in linearly.
    static func filled(_ midi: [Double?], _ range: Range<Int>) -> [Double] {
        var values = [Double](repeating: 0, count: range.count)
        var lastKnown: (Int, Double)?
        var pending: [Int] = []
        for index in range {
            if let value = midi[index] {
                for gap in pending {
                    let previous = lastKnown?.1 ?? value
                    let span = Double(index - (lastKnown?.0 ?? index - pending.count - 1))
                    let fraction = Double(gap - (lastKnown?.0 ?? gap - 1)) / max(1, span)
                    values[gap - range.lowerBound] = previous + (value - previous) * fraction
                }
                pending.removeAll()
                values[index - range.lowerBound] = value
                lastKnown = (index, value)
            } else { pending.append(index) }
        }
        for gap in pending { values[gap - range.lowerBound] = lastKnown?.1 ?? 60 }
        return values
    }

    /// Splits a voiced run at onsets, energy dips and pitch changes.
    static func split(_ run: Range<Int>, midi: [Double?], levels: [Double], frames: [LGVoiceFrame], onsets: [VoiceOnset], hop: Double) -> [Segment] {
        let raw = filled(midi, run)
        func pitch(_ index: Int) -> Double { raw[index - run.lowerBound] }
        var cuts: [(index: Int, onset: Double?)] = []
        let edge = 6
        // Onsets with some evidence: an energy dip or rise around them, a pitch change, or a strong attack.
        for onset in onsets {
            let index = frameIndex(onset.time, frames: frames)
            guard index >= run.lowerBound + edge, index <= run.upperBound - edge else { continue }
            let before = levels[max(run.lowerBound, index - 8)..<index].max() ?? levels[index]
            let low = levels[max(run.lowerBound, index - 3)...min(run.upperBound - 1, index + 1)].min() ?? levels[index]
            let after = levels[index...min(run.upperBound - 1, index + 5)].max() ?? levels[index]
            let pitchBefore = median(Array(raw[max(0, index - run.lowerBound - 6)..<max(1, index - run.lowerBound - 1)]))
            let pitchAfter = median(Array(raw[min(raw.count - 1, index - run.lowerBound + 1)..<min(raw.count, index - run.lowerBound + 6)]))
            let evidence = before - low >= 3 || after - low >= 3 || abs(pitchAfter - pitchBefore) >= 0.6 || onset.strength >= 0.5
            if evidence, !cuts.contains(where: { abs($0.index - index) < edge }) { cuts.append((index, onset.time)) }
        }
        // Energy dips of 6 dB inside a voiced run ("ta-ta-ta").
        if run.count > 2 * edge {
            for index in (run.lowerBound + edge)..<(run.upperBound - edge) {
                guard levels[index] <= levels[index - 1], levels[index] <= levels[index + 1] else { continue }
                let before = levels[max(run.lowerBound, index - 15)..<index].max() ?? levels[index]
                let after = levels[(index + 1)...min(run.upperBound - 1, index + 15)].max() ?? levels[index]
                guard before - levels[index] >= 6, after - levels[index] >= 6, !cuts.contains(where: { abs($0.index - index) < edge }) else { continue }
                cuts.append((index, nil))
            }
        }
        cuts.sort { $0.index < $1.index }
        var pieces: [Segment] = []
        var start = run.lowerBound
        var startOnset = onsets.first { abs(frameIndex($0.time, frames: frames) - run.lowerBound) <= 5 }?.time
        for cut in cuts {
            pieces.append(Segment(start: start, end: cut.index, slurred: false, onset: startOnset))
            start = cut.index; startOnset = cut.onset
        }
        pieces.append(Segment(start: start, end: run.upperBound, slurred: false, onset: startOnset))
        var split: [Segment] = []
        for piece in pieces { split += pitchSplit(piece, raw: raw, base: run.lowerBound) }
        func level(_ segment: Segment) -> Int {
            Int(median(Array(raw[(segment.start - run.lowerBound)..<(segment.end - run.lowerBound)])).rounded())
        }
        var merged: [Segment] = []
        for segment in split where segment.end > segment.start {
            let seconds = Double(frames[segment.end - 1].time - frames[segment.start].time) + hop
            guard seconds >= minimumNoteSeconds else { continue }
            // Two neighbouring pieces on the same note with no attack between them are one note.
            if let last = merged.last, last.end == segment.start, segment.slurred, level(last) == level(segment) {
                merged[merged.count - 1].end = segment.end
            } else { merged.append(segment) }
        }
        return merged
    }

    /// Pitch plateaus inside a piece: a departure of more than 0.7 semitone that lasts 50 ms on a
    /// vibrato-smoothed curve starts a new note; short moving pieces are slides, not notes.
    static func pitchSplit(_ piece: Segment, raw: [Double], base: Int) -> [Segment] {
        let count = piece.end - piece.start
        guard count >= 12 else { return [piece] }
        let values = Array(raw[(piece.start - base)..<(piece.end - base)])
        let smooth = movingAverage(values, width: 15)
        var bounds: [Int] = [0]
        var reference = median(Array(smooth[0..<min(count, 6)]))
        var departure: Int?
        var held = 0
        for index in 0..<count {
            let deviation = smooth[index] - reference
            if abs(deviation) > 0.7 {
                if departure == nil { departure = index }
                held += 1
            } else {
                departure = nil; held = 0
                reference += 0.05 * deviation
            }
            if held >= 5, let start = departure, start - (bounds.last ?? 0) >= 6 {
                bounds.append(start)
                reference = median(Array(smooth[index..<min(count, index + 10)]))
                departure = nil; held = 0
            }
        }
        bounds.append(count)
        // Pieces: [bounds[i], bounds[i+1]).
        var parts = zip(bounds, bounds.dropFirst()).map { ($0, $1) }
        // Slides: a short piece whose pitch moves steadily belongs to its neighbours.
        var changed = true
        while changed && parts.count >= 3 {
            changed = false
            for index in 1..<(parts.count - 1) {
                let (start, end) = parts[index]
                let length = end - start
                guard length < 25 else { continue }
                let movement = slope(Array(values[start..<end])) * Double(length)
                guard abs(movement) >= 0.5 || length < 6 else { continue }
                let before = median(Array(values[parts[index - 1].0..<parts[index - 1].1]))
                let after = median(Array(values[parts[index + 1].0..<parts[index + 1].1]))
                let middle = (before + after) / 2
                var cross = start + length / 2
                for frame in start..<end where (values[frame] - middle) * (after - before) >= 0 { cross = frame; break }
                parts[index - 1].1 = cross; parts[index + 1].0 = cross
                parts.remove(at: index)
                changed = true
                break
            }
        }
        // Refine each boundary to where the raw pitch crosses halfway between the two notes.
        for index in 1..<parts.count {
            let a = parts[index - 1], b = parts[index]
            let before = median(Array(values[a.0..<a.1])), after = median(Array(values[b.0..<b.1]))
            let middle = (before + after) / 2
            let low = max(a.0 + 3, b.0 - 10), high = min(b.1 - 3, b.0 + 10)
            guard low < high else { continue }
            for frame in low..<high where (values[frame] - middle) * (after - before) >= 0 {
                parts[index - 1].1 = frame; parts[index].0 = frame; break
            }
        }
        // Tiny leftovers join the neighbour closest in pitch.
        var cleaned: [(Int, Int)] = []
        for part in parts where part.1 > part.0 {
            if part.1 - part.0 < 6, !cleaned.isEmpty { cleaned[cleaned.count - 1].1 = part.1 } else { cleaned.append(part) }
        }
        if cleaned.count >= 2, cleaned[0].1 - cleaned[0].0 < 6 { cleaned[1].0 = cleaned[0].0; cleaned.removeFirst() }
        return cleaned.enumerated().map { offset, part in
            Segment(start: piece.start + part.0, end: piece.start + part.1, slurred: offset > 0, onset: offset == 0 ? piece.onset : nil)
        }
    }

    /// One note from a segment: pitch, timing, expression and confidence; `peak` is its attack level.
    static func note(_ segment: Segment, midi: [Double?], frames: [LGVoiceFrame], hop: Double) -> (note: TranscribedNote, peak: Double)? {
        let range = segment.start..<segment.end
        guard !range.isEmpty else { return nil }
        let raw = filled(midi, range)
        let count = raw.count
        let middle = count >= 12 ? Array(raw[4..<(count - 3)]) : raw
        let centre = median(middle)
        guard centre.isFinite else { return nil }
        let pitch = min(127, max(0, Int(centre.rounded())))
        let firstTime = Double(frames[segment.start].time)
        let onset = segment.onset.map { abs($0 - firstTime) <= 0.05 ? $0 : firstTime } ?? firstTime
        let end = Double(frames[segment.end - 1].time) + hop
        let duration = max(minimumNoteSeconds, end - onset)
        let times = range.map { Double(frames[$0].time) - onset }
        let cents = raw.map { ($0 - Double(pitch)) * 100 }
        let found = expression(cents: cents, times: times, hop: hop)
        // Level: the loudest 50 ms in the first 150 ms.
        let levels = range.map { Double(frames[$0].rms) }
        let attack = movingAverage(Array(levels.prefix(15)), width: 5).max() ?? 0
        let peak = 20 * log10(max(1e-6, attack))
        let voicing = range.map { Double(frames[$0].voicedProb) }.reduce(0, +) / Double(count)
        let lengthFactor = min(1, duration / 0.12)
        let confidence = min(1, max(0, voicing * found.stability * lengthFactor))
        let note = TranscribedNote(onset: max(0, onset), duration: duration, pitch: pitch, velocity: 90, confidence: confidence,
                                   expression: found.expression, slurred: segment.slurred)
        return (note, peak)
    }

    /// Bends (Douglas–Peucker, 8 cents, ≤ 16 points) and vibrato (4–8 Hz, 20–150 cents) of a note's
    /// pitch curve in cents; `stability` is the share of frames near the note's line (0…1).
    static func expression(cents: [Double], times: [Double], hop: Double) -> (expression: SungExpression?, stability: Double) {
        let count = cents.count
        guard count >= 3 else { return (nil, 1) }
        let vibrato = findVibrato(cents, hop: hop)
        var line: [Double]
        if let vibrato {
            line = movingAverage(cents, width: max(3, Int((1 / (vibrato.rateHz * hop)).rounded())))
        } else {
            line = median3(cents)
        }
        let stableRange = count >= 12 ? 4..<(count - 3) : 0..<count
        let offset = median(Array(line[stableRange]))
        line = line.map { $0 - offset }
        let near = stableRange.filter { abs(line[$0]) <= 50 }.count
        let stability = 0.5 + 0.5 * Double(near) / Double(max(1, stableRange.count))
        var bend = simplify(zip(times, line).map { SungBendPoint(seconds: max(0, $0), cents: min(2400, max(-2400, $1))) })
        if let last = bend.lastIndex(where: { abs($0.cents) > 8 }) {
            bend = Array(bend.prefix(min(bend.count, last + 2)))
            if let tail = bend.last, abs(tail.cents) <= 8 { bend[bend.count - 1].cents = 0 }
        } else { bend = [] }
        if bend.allSatisfy({ abs($0.cents) <= 12 }) { bend = [] }
        if let first = bend.first, first.seconds > 0 { bend[0].seconds = 0 }
        let sung = SungExpression(bend: bend, vibrato: vibrato)
        return (sung.isEmpty ? nil : sung, stability)
    }

    /// A vibrato in a note's pitch curve (cents), found on its stable part.
    static func findVibrato(_ cents: [Double], hop: Double) -> SungVibrato? {
        let count = cents.count
        guard count >= 30 else { return nil }
        let stableStart = 4, stable = Array(cents[stableStart..<(count - 3)])
        let detrended = detrend(stable)
        let minimumLag = max(2, Int((1 / (8.2 * hop)).rounded(.down))), maximumLag = Int((1 / (3.8 * hop)).rounded(.up))
        guard detrended.count >= 2 * minimumLag + 4 else { return nil }
        var best: (lag: Int, value: Double)?
        var values: [Int: Double] = [:]
        for lag in (minimumLag - 1)...(maximumLag + 1) where 2 * lag <= detrended.count {
            values[lag] = autocorrelation(detrended, lag: lag)
        }
        for lag in minimumLag...maximumLag {
            guard let value = values[lag], value > (values[lag - 1] ?? -1), value >= (values[lag + 1] ?? -1) else { continue }
            if best == nil || value > best!.value { best = (lag, value) }
        }
        guard let peak = best, peak.value >= 0.35 else { return nil }
        let halfLag = max(1, Int((Double(peak.lag) / 2).rounded()))
        guard (values[halfLag] ?? autocorrelation(detrended, lag: halfLag)) < 0.1 else { return nil }
        var lag = Double(peak.lag)
        if let left = values[peak.lag - 1], let right = values[peak.lag + 1] {
            let denominator = left - 2 * peak.value + right
            if abs(denominator) > 1e-9 { lag += min(0.5, max(-0.5, 0.5 * (left - right) / denominator)) }
        }
        let coarse = 1 / (lag * hop)
        // Least-squares sinusoid (with a linear trend) around the coarse rate.
        var fit = sineFit(stable, rate: coarse, hop: hop)
        for step in -6...6 where step != 0 {
            let rate = coarse + Double(step) * 0.05
            guard rate >= 3, rate <= 9 else { continue }
            let candidate = sineFit(stable, rate: rate, hop: hop)
            if candidate.residual < fit.residual { fit = candidate }
        }
        // Where it starts: the first period whose own amplitude reaches half of the whole.
        let period = max(3, Int((1 / (fit.rate * hop)).rounded()))
        var delayFrames = 0
        if detrended.count > period {
            for start in 0...(detrended.count - period) {
                let window = Array(detrended[start..<(start + period)])
                let local = sqrt(2) * sqrt(window.reduce(0) { $0 + $1 * $1 } / Double(period))
                if local >= 0.5 * fit.amplitude { delayFrames = start; break }
            }
        }
        if delayFrames > 0, stable.count - delayFrames >= 2 * period {
            let refit = sineFit(Array(stable[delayFrames...]), rate: fit.rate, hop: hop)
            fit = (refit.amplitude, fit.rate, refit.residual, refit.variance)
        }
        let explained = fit.variance > 0 ? 1 - fit.residual / fit.variance : 0
        guard explained >= 0.4, fit.amplitude >= 15, fit.amplitude <= 200, fit.rate >= 3.8, fit.rate <= 8.5 else { return nil }
        let depth = min(NoteExpression.vibratoDepths.upperBound, fit.amplitude)
        let rate = min(NoteExpression.vibratoRates.upperBound, max(NoteExpression.vibratoRates.lowerBound, fit.rate))
        let delay = delayFrames == 0 ? 0 : Double(stableStart + delayFrames) * hop
        return SungVibrato(rateHz: rate, depthCents: depth, delaySeconds: delay)
    }

    /// Fits `a + b·t + A·sin(ωt) + B·cos(ωt)`; returns the amplitude, the residual and the variance
    /// left after the linear trend alone.
    static func sineFit(_ values: [Double], rate: Double, hop: Double) -> (amplitude: Double, rate: Double, residual: Double, variance: Double) {
        let count = values.count
        guard count >= 6 else { return (0, rate, .infinity, 0) }
        let omega = 2 * Double.pi * rate * hop
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: 5), count: 4)
        for index in 0..<count {
            let t = Double(index), row = [1, t / Double(count), sin(omega * t), cos(omega * t)]
            for i in 0..<4 {
                for j in 0..<4 { matrix[i][j] += row[i] * row[j] }
                matrix[i][4] += row[i] * values[index]
            }
        }
        guard let solution = solve(matrix) else { return (0, rate, .infinity, 0) }
        var residual = 0.0
        for index in 0..<count {
            let t = Double(index)
            let model = solution[0] + solution[1] * t / Double(count) + solution[2] * sin(omega * t) + solution[3] * cos(omega * t)
            residual += (values[index] - model) * (values[index] - model)
        }
        let trendless = detrend(values)
        let variance = trendless.reduce(0) { $0 + $1 * $1 }
        return (sqrt(solution[2] * solution[2] + solution[3] * solution[3]), rate, residual, variance)
    }

    /// Gaussian elimination of an n × (n+1) augmented matrix.
    static func solve(_ input: [[Double]]) -> [Double]? {
        var matrix = input
        let size = matrix.count
        for column in 0..<size {
            guard let pivot = (column..<size).max(by: { abs(matrix[$0][column]) < abs(matrix[$1][column]) }), abs(matrix[pivot][column]) > 1e-12 else { return nil }
            matrix.swapAt(column, pivot)
            for row in 0..<size where row != column {
                let factor = matrix[row][column] / matrix[column][column]
                if factor == 0 { continue }
                for k in column...size { matrix[row][k] -= factor * matrix[column][k] }
            }
        }
        return (0..<size).map { matrix[$0][size] / matrix[$0][$0] }
    }

    /// Velocity from the attack level: the take's 10th–95th percentile maps to 36–118.
    static func assignVelocities(_ notes: inout [TranscribedNote], peaks: [Double]) {
        guard !notes.isEmpty else { return }
        let sorted = peaks.sorted()
        var low = percentile(sorted, 0.1) ?? -30, high = percentile(sorted, 0.95) ?? -10
        if high - low < 6 { let centre = (high + low) / 2; low = centre - 3; high = centre + 3 }
        for index in notes.indices {
            let fraction = min(1, max(0, (peaks[index] - low) / (high - low)))
            notes[index].velocity = Int((36 + fraction * (118 - 36)).rounded())
        }
    }

    // MARK: Small numeric helpers

    static func frameIndex(_ time: Double, frames: [LGVoiceFrame]) -> Int {
        guard let first = frames.first else { return 0 }
        let hop = frameHop(frames)
        return min(frames.count - 1, max(0, Int(((time - Double(first.time)) / hop).rounded())))
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return .nan }
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    static func percentile(_ sorted: [Double], _ fraction: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let position = min(Double(sorted.count - 1), max(0, fraction * Double(sorted.count - 1)))
        let low = Int(position.rounded(.down)), high = min(sorted.count - 1, low + 1)
        return sorted[low] + (sorted[high] - sorted[low]) * (position - Double(low))
    }

    /// Centred moving average; the window shrinks at the ends.
    static func movingAverage(_ values: [Double], width: Int) -> [Double] {
        guard width > 1, !values.isEmpty else { return values }
        var prefix = [0.0]
        prefix.reserveCapacity(values.count + 1)
        for value in values { prefix.append(prefix[prefix.count - 1] + value) }
        let half = width / 2
        return values.indices.map { index in
            let low = max(0, index - half), high = min(values.count, index + half + 1)
            return (prefix[high] - prefix[low]) / Double(high - low)
        }
    }

    static func median3(_ values: [Double]) -> [Double] {
        guard values.count >= 3 else { return values }
        return values.indices.map { index in
            let low = max(0, index - 1), high = min(values.count - 1, index + 1)
            return median(Array(values[low...high]))
        }
    }

    /// Slope of the least-squares line per sample.
    static func slope(_ values: [Double]) -> Double {
        let count = Double(values.count)
        guard values.count >= 2 else { return 0 }
        let meanX = (count - 1) / 2, meanY = values.reduce(0, +) / count
        var numerator = 0.0, denominator = 0.0
        for (index, value) in values.enumerated() {
            numerator += (Double(index) - meanX) * (value - meanY); denominator += (Double(index) - meanX) * (Double(index) - meanX)
        }
        return denominator > 0 ? numerator / denominator : 0
    }

    static func detrend(_ values: [Double]) -> [Double] {
        let count = Double(values.count)
        guard values.count >= 2 else { return values.map { _ in 0 } }
        let meanY = values.reduce(0, +) / count, meanX = (count - 1) / 2, rise = slope(values)
        return values.enumerated().map { index, value in value - (meanY + rise * (Double(index) - meanX)) }
    }

    static func autocorrelation(_ values: [Double], lag: Int) -> Double {
        guard lag > 0, lag < values.count else { return 0 }
        var cross = 0.0, left = 0.0, right = 0.0
        for index in 0..<(values.count - lag) {
            cross += values[index] * values[index + lag]; left += values[index] * values[index]; right += values[index + lag] * values[index + lag]
        }
        return cross / max(1e-12, sqrt(left * right))
    }

    /// Douglas–Peucker on (seconds, cents) with an 8-cent tolerance, widened until ≤ 16 points.
    static func simplify(_ points: [SungBendPoint]) -> [SungBendPoint] {
        guard points.count > 2 else { return points }
        var tolerance = 8.0
        var result = douglasPeucker(points, tolerance: tolerance)
        while result.count > NoteExpression.maximumBendPoints {
            tolerance *= 1.5
            result = douglasPeucker(points, tolerance: tolerance)
        }
        return result
    }

    static func douglasPeucker(_ points: [SungBendPoint], tolerance: Double) -> [SungBendPoint] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true; keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let (first, last) = stack.popLast() {
            guard last > first + 1 else { continue }
            let a = points[first], b = points[last]
            var farthest = first, distance = 0.0
            for index in (first + 1)..<last {
                let p = points[index]
                let fraction = b.seconds > a.seconds ? (p.seconds - a.seconds) / (b.seconds - a.seconds) : 0
                let expected = a.cents + (b.cents - a.cents) * fraction
                let error = abs(p.cents - expected)
                if error > distance { distance = error; farthest = index }
            }
            if distance > tolerance { keep[farthest] = true; stack.append((first, farthest)); stack.append((farthest, last)) }
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }
}

// MARK: - The analysis session: group E's analyzer, or the Swift fallback

/// Feeds a take to the analyzer while it is recorded (`push` on the input worker) and returns its
/// `VoiceSignal` after Stop. Uses `lg_voice_create` when group E's DSP is present; otherwise keeps
/// the PCM (at most `maxSeconds`) and builds the frames in Swift at `finish`.
public final class VoiceAnalysisSession: @unchecked Sendable {
    public let mode: VoiceMode
    public let inputRate: Double
    public let maxSeconds: Int
    private let lock = NSLock()
    private var analyzer: OpaquePointer?
    private var samples: [Float] = []
    private var peak: Float = 0
    private var clipped = 0
    private var pushedFrames = 0
    private var finished = false

    public init(inputRate: Double, mode: VoiceMode, maxSeconds: Int = Int(VoiceTake.maximumSeconds), allowAnalyzer: Bool = true) {
        self.mode = mode; self.inputRate = inputRate; self.maxSeconds = max(1, min(Int(VoiceTake.maximumSeconds), maxSeconds))
        analyzer = allowAnalyzer ? lg_voice_create(inputRate, Int32(mode.kernelMode), Int32(self.maxSeconds)) : nil
        if analyzer == nil { samples.reserveCapacity(Int(min(inputRate * 10, inputRate * Double(self.maxSeconds)))) }
    }
    deinit { if let analyzer { lg_voice_destroy(analyzer) } }
    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    /// Whether group E's analyzer runs this take (false: the Swift fallback).
    public var usesAnalyzer: Bool { locked { analyzer != nil } }
    /// Seconds pushed so far.
    public var seconds: Double { locked { Double(pushedFrames) / inputRate } }

    /// Mono PCM at `inputRate`. Returns false past `maxSeconds` or after `finish`.
    @discardableResult public func push(_ mono: UnsafeBufferPointer<Float>) -> Bool {
        locked {
            guard !finished, let base = mono.baseAddress else { return false }
            let room = Int(inputRate * Double(maxSeconds)) - pushedFrames
            guard room > 0 else { return false }
            let count = min(room, mono.count)
            for index in 0..<count {
                let value = abs(base[index])
                if value > peak { peak = value }
                if value >= 0.999 { clipped += 1 }
            }
            pushedFrames += count
            if let analyzer { return lg_voice_push(analyzer, base, Int32(count)) != 0 }
            samples.append(contentsOf: UnsafeBufferPointer(start: base, count: count))
            return count == mono.count
        }
    }
    public func push(_ mono: [Float]) { mono.withUnsafeBufferPointer { _ = push($0) } }

    /// Ends the take and returns what the analyzer found.
    public func finish() -> VoiceSignal {
        let state: (OpaquePointer?, [Float], Float, Int, Int) = locked {
            finished = true
            let kept = samples; samples = []
            return (analyzer, kept, peak, clipped, pushedFrames)
        }
        let duration = Double(state.4) / inputRate
        guard let analyzer = state.0 else {
            var signal = VoiceFallback.signal(state.1, sampleRate: inputRate, mode: mode)
            signal.peak = Double(state.2); signal.clippedSamples = state.3
            return signal
        }
        _ = lg_voice_finish(analyzer)
        let frameCount = Int(lg_voice_frames(analyzer, nil, 0))
        var frames = [LGVoiceFrame](repeating: LGVoiceFrame(), count: max(0, frameCount))
        let written = frames.withUnsafeMutableBufferPointer { Int(lg_voice_frames(analyzer, $0.baseAddress, Int32($0.count))) }
        frames = Array(frames.prefix(max(0, written)))
        let onsetCount = Int(lg_voice_onsets(analyzer, nil, nil, 0))
        var times = [Float](repeating: 0, count: max(0, onsetCount)), strengths = times
        let onsetsWritten = times.withUnsafeMutableBufferPointer { t in strengths.withUnsafeMutableBufferPointer { s in Int(lg_voice_onsets(analyzer, t.baseAddress, s.baseAddress, Int32(t.count))) } }
        let onsets = (0..<max(0, onsetsWritten)).map { VoiceOnset(time: Double(times[$0]), strength: Double(strengths[$0])) }
        var chroma: [Float] = []
        if mode == .chords {
            let chromaFrames = Int(lg_voice_chroma(analyzer, nil, 0))
            chroma = [Float](repeating: 0, count: max(0, chromaFrames) * 12)
            let chromaWritten = chroma.withUnsafeMutableBufferPointer { Int(lg_voice_chroma(analyzer, $0.baseAddress, Int32(chromaFrames))) }
            chroma = Array(chroma.prefix(max(0, chromaWritten) * 12))
        }
        return VoiceSignal(frames: frames, onsets: onsets, chroma: chroma, duration: duration, peak: Double(state.2), clippedSamples: state.3, source: .analyzer)
    }
}

// MARK: - The Swift fallback frames

/// Frames from PCM without group E's analyzer: pitch from the build-58 YIN (8 kHz, 10 ms hop),
/// level, flux and timbre from a 512-point FFT at 16 kHz, onsets by adaptive peak picking and, in
/// chords mode, chroma from a 4096-point FFT every 50 ms. Slower and less exact than group E's
/// pYIN; it keeps the app and the tests working without it.
public enum VoiceFallback {
    public static func signal(_ samples: [Float], sampleRate: Double, mode: VoiceMode) -> VoiceSignal {
        let duration = Double(samples.count) / max(1, sampleRate)
        guard sampleRate.isFinite, sampleRate >= 8_000, samples.count >= Int(sampleRate * 0.08) else {
            return VoiceSignal(frames: [], duration: duration, source: .fallback)
        }
        let pitch = (try? VoiceAnalyzer.frames(samples, sampleRate: sampleRate)) ?? []
        let low = resample(samples, from: sampleRate, to: 16_000)
        let spectral = spectralFrames(low)
        var frames: [LGVoiceFrame] = []
        frames.reserveCapacity(spectral.count)
        for (index, features) in spectral.enumerated() {
            let time = Double(index) * VoiceSignal.hop + 0.016
            var frame = LGVoiceFrame()
            frame.time = Float(time)
            frame.rms = features.rms; frame.flux = features.flux; frame.centroid = features.centroid
            frame.lowRatio = features.low; frame.highRatio = features.high; frame.flatness = features.flatness
            if !pitch.isEmpty {
                let nearest = min(pitch.count - 1, max(0, Int(((time - pitch[0].time) / VoiceSignal.hop).rounded())))
                let found = pitch[nearest]
                if let frequency = found.frequency, found.confidence > 0 {
                    frame.f0 = Float(frequency)
                    frame.voicedProb = Float(min(1, max(0, (found.confidence - 0.5) / 0.5)))
                }
            }
            frames.append(frame)
        }
        let onsets = pickOnsets(spectral.map { Double($0.flux) })
        let chroma = mode == .chords ? chromaFrames(low, count: frames.count) : []
        return VoiceSignal(frames: frames, onsets: onsets, chroma: chroma, duration: duration, source: .fallback)
    }

    /// Linear-interpolated resampling with a one-pole low-pass first (enough for features).
    static func resample(_ samples: [Float], from rate: Double, to target: Double) -> [Float] {
        guard rate > target else { return samples }
        let alpha = Float(1 - exp(-2 * Double.pi * (target * 0.45) / rate))
        var a: Float = 0, b: Float = 0
        var filtered = [Float](repeating: 0, count: samples.count)
        for index in samples.indices { a += alpha * (samples[index] - a); b += alpha * (a - b); filtered[index] = b }
        let count = Int(Double(samples.count) * target / rate)
        var output = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let position = Double(index) * rate / target, base = Int(position)
            let next = min(filtered.count - 1, base + 1), fraction = Float(position - Double(base))
            output[index] = filtered[min(filtered.count - 1, base)] * (1 - fraction) + filtered[next] * fraction
        }
        return output
    }

    struct Features { var rms: Float; var flux: Float; var centroid: Float; var low: Float; var high: Float; var flatness: Float }

    /// One feature frame per 10 ms (hop 160 at 16 kHz, 512-point Hann window).
    static func spectralFrames(_ samples: [Float]) -> [Features] {
        let size = 512, hop = 160, rate = 16_000.0
        guard samples.count >= size else { return [] }
        let window = (0..<size).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size - 1)) }
        var previous = [Double](repeating: 0, count: size / 2)
        var result: [Features] = []
        result.reserveCapacity((samples.count - size) / hop + 1)
        var real = [Double](repeating: 0, count: size), imaginary = real
        for start in stride(from: 0, through: samples.count - size, by: hop) {
            var energy = 0.0
            for index in 0..<size {
                let value = Double(samples[start + index])
                energy += value * value
                real[index] = value * window[index]; imaginary[index] = 0
            }
            FFT.transform(&real, &imaginary)
            var total = 0.0, weighted = 0.0, low = 0.0, high = 0.0, logSum = 0.0, flux = 0.0
            var magnitudes = [Double](repeating: 0, count: size / 2)
            for bin in 1..<(size / 2) {
                let power = real[bin] * real[bin] + imaginary[bin] * imaginary[bin] + 1e-12
                let frequency = Double(bin) * rate / Double(size)
                total += power; weighted += power * frequency; logSum += log(power)
                if frequency < 150 { low += power }
                if frequency > 5_000 { high += power }
                let magnitude = log(1 + 1000 * sqrt(power))
                magnitudes[bin] = magnitude
                flux += max(0, magnitude - previous[bin])
            }
            previous = magnitudes
            let bins = Double(size / 2 - 1)
            let flatness = exp(logSum / bins) / max(1e-12, total / bins)
            result.append(Features(rms: Float(sqrt(energy / Double(size))), flux: Float(flux / bins), centroid: Float(total > 0 ? weighted / total : 0),
                                   low: Float(total > 0 ? low / total : 0), high: Float(total > 0 ? high / total : 0), flatness: Float(min(1, flatness))))
        }
        return result
    }

    /// Peaks of the onset function over an adaptive median threshold, at least 60 ms apart.
    static func pickOnsets(_ flux: [Double]) -> [VoiceOnset] {
        guard flux.count >= 5 else { return [] }
        // Peaks must stand out locally and reach a fifth of the take's strongest attack, so the
        // small flux of a steady tone never reads as an onset.
        let floor = 0.2 * (flux.max() ?? 0)
        var onsets: [VoiceOnset] = []
        var last = -1_000
        for index in 1..<(flux.count - 1) {
            guard flux[index] > flux[index - 1], flux[index] >= flux[index + 1] else { continue }
            let low = max(0, index - 10), high = min(flux.count, index + 11)
            let local = VoiceTranscriber.median(Array(flux[low..<high]))
            guard flux[index] > local * 1.5, flux[index] >= floor, floor > 0, index - last >= 6 else { continue }
            onsets.append(VoiceOnset(time: Double(index) * VoiceSignal.hop + 0.016, strength: flux[index]))
            last = index
        }
        return onsets
    }

    /// Chroma every 50 ms from a 4096-point FFT (55 Hz – 2 kHz), repeated on the 10 ms frame grid.
    static func chromaFrames(_ samples: [Float], count: Int) -> [Float] {
        let size = 4096, hop = 800
        var output = [Float](repeating: 0, count: count * 12)
        guard samples.count >= size, count > 0 else { return output }
        for start in stride(from: 0, through: samples.count - size, by: hop) {
            let chroma = self.chroma(samples[start..<(start + size)])
            let centre = (start + size / 2) / 160
            for frame in max(0, centre - 2)..<min(count, centre + 3) {
                for pc in 0..<12 { output[frame * 12 + pc] = Float(chroma[pc]) }
            }
        }
        return output
    }

    static let chromaBins: [(bin: Int, pitchClass: Int)] = (1..<2048).compactMap { bin in
        let frequency = Double(bin) * 16_000 / 4096
        guard frequency >= 55, frequency <= 2_000 else { return nil }
        return (bin, ((Int((69 + 12 * log2(frequency / 440)).rounded()) % 12) + 12) % 12)
    }
    static let hann4096 = (0..<4096).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / 4095) }

    /// The chroma (12 values, peak 1) of 4,096 samples at 16 kHz.
    static func chroma(_ samples: ArraySlice<Float>) -> [Double] {
        guard samples.count == 4096 else { return [Double](repeating: 0, count: 12) }
        var real = zip(samples, hann4096).map { Double($0.0) * $0.1 }, imaginary = [Double](repeating: 0, count: 4096)
        FFT.transform(&real, &imaginary)
        var chroma = [Double](repeating: 0, count: 12)
        for entry in chromaBins { chroma[entry.pitchClass] += sqrt(real[entry.bin] * real[entry.bin] + imaginary[entry.bin] * imaginary[entry.bin]) }
        let peak = max(1e-9, chroma.max() ?? 1)
        return chroma.map { $0 / peak }
    }
}

/// A small in-place radix-2 FFT (the size must be a power of two).
enum FFT {
    static func transform(_ real: inout [Double], _ imaginary: inout [Double]) {
        let count = real.count
        guard count > 1, count & (count - 1) == 0 else { return }
        var j = 0
        for i in 1..<count {
            var bit = count >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { real.swapAt(i, j); imaginary.swapAt(i, j) }
        }
        var length = 2
        while length <= count {
            let angle = -2 * Double.pi / Double(length)
            let stepReal = cos(angle), stepImaginary = sin(angle)
            for start in stride(from: 0, to: count, by: length) {
                var wReal = 1.0, wImaginary = 0.0
                for k in 0..<(length / 2) {
                    let a = start + k, b = a + length / 2
                    let tReal = real[b] * wReal - imaginary[b] * wImaginary
                    let tImaginary = real[b] * wImaginary + imaginary[b] * wReal
                    real[b] = real[a] - tReal; imaginary[b] = imaginary[a] - tImaginary
                    real[a] += tReal; imaginary[a] += tImaginary
                    let next = wReal * stepReal - wImaginary * stepImaginary
                    wImaginary = wReal * stepImaginary + wImaginary * stepReal; wReal = next
                }
            }
            length <<= 1
        }
    }
}

// MARK: - The live trace while recording (design 5.4)

/// What the screen shows while a take records: the level for the LED meter, the hint under it, a
/// pitch line (melody), hits on lanes (beatbox) or a chord name per beat (chords). Fed on the
/// microphone's drain worker, read by the screen as a snapshot 30 times a second — never from the
/// audio thread. It is a quick look at the real input; the take's result comes from the full
/// analysis after Stop.
public final class VoiceLiveTrace: @unchecked Sendable {
    public struct Point: Equatable, Sendable {
        public var time: Double
        public var midi: Double?
        public var level: Double
    }
    public struct Hit: Equatable, Sendable {
        public var time: Double
        public var kind: BeatboxClass
        /// What it sounded like; `decay` is measured once the hit has rung out (`final`).
        public var features: BeatboxFeatures
        public var final: Bool
    }
    public struct ChordMark: Equatable, Sendable {
        public var time: Double
        public var symbol: String
    }
    /// The hint under the meter.
    public enum Hint: String, Sendable { case good, quiet, loud, noisy }
    public struct Snapshot: Equatable, Sendable {
        public var seconds = 0.0
        /// Peak of the last 30 ms in dBFS.
        public var level = -120.0
        /// The last eight seconds.
        public var points: [Point] = []
        public var hits: [Hit] = []
        public var chords: [ChordMark] = []
        public var hint = Hint.good
        public init() {}
    }

    public static let window = 8.0
    private static let rate = 16_000.0
    private static let step = 480
    private let lock = NSLock()
    private let inputRate: Double
    private let mode: VoiceMode
    private let beat: Double
    private var ring = [Float](repeating: 0, count: 4_096)
    private var written = 0
    private var sinceStep = 0
    private var position = 0.0
    private var lowA: Float = 0, lowB: Float = 0
    private var previousInput: Float = 0
    private var peak: Float = 0
    private var state = Snapshot()
    private var quietSince: Double?
    private var loudAt = -10.0
    private var lastHit = -10.0
    private var lastChord = -10.0
    private var levels: [Double] = []

    public init(inputRate: Double, mode: VoiceMode, bpm: Double) {
        self.inputRate = max(8_000, inputRate); self.mode = mode; beat = 60 / max(40, min(240, bpm))
    }

    public func snapshot() -> Snapshot { lock.lock(); defer { lock.unlock() }; return state }

    /// Mono PCM at the input rate.
    public func push(_ samples: UnsafeBufferPointer<Float>) {
        lock.lock(); defer { lock.unlock() }
        let ratio = inputRate / Self.rate
        let alpha = Float(1 - exp(-2 * Double.pi * 7_000 / inputRate))
        for value in samples {
            peak = max(peak, abs(value))
            lowA += alpha * (value - lowA); lowB += alpha * (lowA - lowB)
            position += 1
            while position >= ratio {
                position -= ratio
                ring[written % ring.count] = lowB
                written += 1; sinceStep += 1
                if sinceStep >= Self.step { sinceStep = 0; analyse() }
            }
        }
        state.seconds += Double(samples.count) / inputRate
    }

    private func recent(_ count: Int) -> [Float] {
        let available = min(count, written, ring.count)
        return (0..<available).map { ring[(written - available + $0) % ring.count] }
    }

    private func analyse() {
        let time = Double(written) / Self.rate
        let level = 20 * log10(max(1e-6, Double(peak)))
        peak = 0
        state.level = level
        let frame = recent(1_024)
        let rms = sqrt(frame.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, frame.count)))
        let decibels = 20 * log10(max(1e-6, rms))
        levels.append(decibels)
        if levels.count > 100 { levels.removeFirst(levels.count - 100) }
        // Hint: quiet for 1.5 s, a peak at full scale, or a high noise floor.
        if level < -45 { quietSince = quietSince ?? time } else { quietSince = nil }
        if level >= -1 { loudAt = time }
        let floor = levels.sorted().first ?? -120
        if time - loudAt < 0.5 { state.hint = .loud }
        else if let since = quietSince, time - since >= 1.5 { state.hint = .quiet }
        else if levels.count >= 60, floor > -40 { state.hint = .noisy }
        else { state.hint = .good }
        switch mode {
        case .melody:
            let midi = decibels > -50 ? Self.pitch(frame) : nil
            state.points.append(Point(time: time, midi: midi, level: decibels))
            state.points.removeAll { $0.time < time - Self.window }
        case .beatbox:
            // The last hit rings out: its decay is when it falls 12 dB, at most 0.5 s.
            if let index = state.hits.indices.last, !state.hits[index].final {
                let hit = state.hits[index]
                if decibels <= hit.features.level - 12 || time - hit.time >= 0.5 {
                    state.hits[index].features.decay = min(0.5, max(0.01, time - hit.time))
                    if state.hits[index].kind == .closedHat, state.hits[index].features.decay >= 0.18 { state.hits[index].kind = .openHat }
                    state.hits[index].final = true
                }
            }
            let before = levels.dropLast().last ?? decibels
            if decibels - before >= 9, decibels > -50, time - lastHit >= 0.06 {
                lastHit = time
                if let index = state.hits.indices.last, !state.hits[index].final {
                    state.hits[index].features.decay = min(0.5, max(0.01, time - state.hits[index].time)); state.hits[index].final = true
                }
                var features = Self.hitFeatures(recent(512))
                features.level = decibels
                state.hits.append(Hit(time: time, kind: BeatboxTranscriber.classify(features).kind, features: features, final: false))
                state.hits.removeAll { $0.time < time - Self.window }
            }
        case .chords:
            if time - lastChord >= beat, decibels > -50 {
                lastChord = time
                if let symbol = Self.chord(recent(4_096)) {
                    state.chords.append(ChordMark(time: time, symbol: symbol))
                    state.chords.removeAll { $0.time < time - Self.window }
                }
            }
        }
    }

    /// YIN on a 1,024-sample frame at 16 kHz (60 Hz – 1 kHz); MIDI or nil.
    static func pitch(_ frame: [Float]) -> Double? {
        let size = frame.count / 2
        guard size >= 300 else { return nil }
        let minimum = 16, maximum = min(size - 1, 267)
        var difference = [Double](repeating: 1, count: maximum + 2)
        var running = 0.0
        for lag in 1...(maximum + 1) {
            var sum = 0.0
            for index in 0..<size { let d = Double(frame[index] - frame[index + lag]); sum += d * d }
            running += sum
            difference[lag] = running > 1e-12 ? sum * Double(lag) / running : 1
        }
        var lag = minimum
        while lag <= maximum {
            if difference[lag] < 0.15 {
                while lag < maximum, difference[lag + 1] < difference[lag] { lag += 1 }
                return 69 + 12 * log2(rate / Double(lag) / 440)
            }
            lag += 1
        }
        return nil
    }

    /// A hit's colour from a 512-point spectrum (its decay comes later).
    static func hitFeatures(_ frame: [Float]) -> BeatboxFeatures {
        guard frame.count == 512 else { return BeatboxFeatures(centroid: 5_000, lowRatio: 0, highRatio: 0.5, flatness: 0.5, decay: 0.05, level: -30) }
        var real = frame.enumerated().map { Double($0.element) * (0.5 - 0.5 * cos(2 * Double.pi * Double($0.offset) / 511)) }
        var imaginary = [Double](repeating: 0, count: 512)
        FFT.transform(&real, &imaginary)
        var total = 0.0, weighted = 0.0, low = 0.0, high = 0.0, logSum = 0.0
        for bin in 1..<256 {
            let power = real[bin] * real[bin] + imaginary[bin] * imaginary[bin] + 1e-12, frequency = Double(bin) * rate / 512
            total += power; weighted += power * frequency; logSum += log(power)
            if frequency < 150 { low += power }
            if frequency > 5_000 { high += power }
        }
        return BeatboxFeatures(centroid: weighted / max(1e-12, total), lowRatio: low / max(1e-12, total), highRatio: high / max(1e-12, total),
                               flatness: min(1, exp(logSum / 255) / max(1e-12, total / 255)), decay: 0.05, level: 0)
    }

    /// The best major or minor template for a 4,096-point chroma at 16 kHz.
    static func chord(_ frame: [Float]) -> String? {
        guard frame.count == 4_096 else { return nil }
        let vector = VoiceFallback.chroma(frame[0..<4096])
        let norm = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        guard norm > 1e-6 else { return nil }
        var best: (state: Int, score: Double)?
        for state in 0..<(12 * ChordTranscriber.kinds.count) where [.major, .minor].contains(ChordTranscriber.kinds[state % ChordTranscriber.kinds.count].quality) {
            guard let template = ChordTranscriber.template(state) else { continue }
            let score = zip(vector, template).reduce(0) { $0 + $1.0 * $1.1 } / norm
            if best == nil || score > best!.score { best = (state, score) }
        }
        guard let found = best, found.score > 0.6 else { return nil }
        return ChordTranscriber.chord(found.state)?.symbol
    }
}
