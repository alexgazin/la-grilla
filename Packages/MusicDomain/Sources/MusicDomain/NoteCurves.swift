import AudioDSP
import Foundation

// MARK: - 59 · Per-note curves for the kernel (architect B2)
//
// The bends and vibrato of `CompiledNote.expression`, keyed by (track, tick, pitch) of the final
// performed notes (after `PlaybackFeel`), staged with the music revision they belong to. Live
// playback and export call it with the notes they submit, so both bend the same way. The track's
// instrument decides what sounds (`InstrumentEntry.bendPolicy`): a piano keeps the data and does
// not wobble; a classic synth or sample voice (no catalog entry) follows bends and vibrato. A song
// without expression sends count 0, which is bit-identical. Group F owns this file.

public extension Project {
    /// What a track's instrument does with sung bends: the catalog entry's policy, `.full` for a
    /// melodic track without one (synths bend), `.none` for chords, bass and drums.
    func bendPolicy(track index: Int) -> BendPolicy {
        guard tracks.indices.contains(index), tracks[index].role == .melody else { return .none }
        return InstrumentCatalog.entry(tracks[index].studioSound)?.bendPolicy ?? .full
    }

    /// The curves for `notes` (the notes just submitted to the kernel), sorted by (track, tick, pitch).
    /// At most 4,096 curves and 65,536 points (the kernel's limits); later notes past them play flat.
    func kernelNoteCurves(_ notes: [CompiledNote]) -> (curves: [LGNoteCurve], points: [LGCurvePoint]) {
        let ticksPerSecond = bpm / 60 * Double(ppq)
        // 65: the long notes of a realism wind, brass or bowed track swell like a breath or a bow.
        let swelling = tracks.prefix(masterBus).map { track in
            InstrumentRealism.plays(track) && InstrumentRealism.instrument(of: track).map(InstrumentRealism.swells) == true
        }
        guard ticksPerSecond.isFinite, ticksPerSecond > 0,
              notes.contains(where: { $0.expression != nil }) || swelling.contains(true) else { return ([], []) }
        var policies: [Int: BendPolicy] = [:]
        var entries: [(track: Int, tick: Int, pitch: Int, expression: NoteExpression?, swell: Double?)] = []
        for note in notes where note.pad < 0 {
            let seconds = Double(note.duration) / ticksPerSecond
            let swell = swelling.indices.contains(note.track) && swelling[note.track] && seconds >= Self.swellSeconds ? seconds : nil
            var kept: NoteExpression?
            if let expression = note.expression, !expression.isEmpty {
                let policy = policies[note.track] ?? bendPolicy(track: note.track)
                policies[note.track] = policy
                kept = expression.keeping(policy == .full ? .bendsAndVibrato : policy == .vibratoOnly ? .vibratoOnly : .flat)
            }
            // A bent note keeps its bend alone; a swell joins a vibrato.
            guard kept != nil || swell != nil else { continue }
            entries.append((note.track, note.tick, note.pitch, kept, (kept?.bend ?? []).isEmpty ? swell : nil))
        }
        entries.sort { ($0.track, $0.tick, $0.pitch) < ($1.track, $1.tick, $1.pitch) }
        var curves: [LGNoteCurve] = []
        var points: [LGCurvePoint] = []
        var lastKey: (Int, Int, Int)?
        for entry in entries {
            if let lastKey, lastKey == (entry.track, entry.tick, entry.pitch) { continue }
            let bend = entry.expression?.bend ?? []
            let shape = entry.swell.map(Self.swell(seconds:)) ?? []
            guard entry.expression != nil || !shape.isEmpty else { continue }
            guard curves.count < 4_096, points.count + bend.count + shape.count <= 65_536 else { break }
            var curve = LGNoteCurve()
            curve.track = Int32(entry.track); curve.tick = Int32(entry.tick); curve.pitch = Int32(entry.pitch)
            curve.first = Int32(points.count); curve.count = Int32(bend.count + shape.count)
            for point in bend {
                points.append(LGCurvePoint(seconds: Float(Double(point.tick) / ticksPerSecond), cents: Float(min(2_400, max(-2_400, point.cents))), gainDB: 0))
            }
            points.append(contentsOf: shape)
            if let vibrato = entry.expression?.vibrato, vibrato.depthCents > 0 {
                // The kernel refuses the whole table outside 0…12 Hz, 0…200 cents and 0…4 s (a slow
                // song's late vibrato can start more than 4 s in: it starts at 4 s).
                curve.vibratoRateHz = Float(min(12, max(0, vibrato.rateHz))); curve.vibratoCents = Float(min(200, vibrato.depthCents))
                curve.vibratoDelaySeconds = Float(min(4, Double(vibrato.delayTicks) / ticksPerSecond))
            }
            curves.append(curve)
            lastKey = (entry.track, entry.tick, entry.pitch)
        }
        return (curves, points)
    }

    /// 65: a note at least this long swells.
    static let swellSeconds = 0.9

    /// 65: the swell of a long held note: in at −2 dB, up to +1 dB at half its length (at most
    /// 3 s in), easing to −1 dB at its end (at most 8 s). 67: centred on 0 dB on average (it was
    /// −3 / +0.5 / −2, about 1 LU quieter than the same notes without realism).
    static func swell(seconds: Double) -> [LGCurvePoint] {
        let length = min(8, seconds), peak = min(3, length / 2)
        return [LGCurvePoint(seconds: 0, cents: 0, gainDB: -2), LGCurvePoint(seconds: Float(peak), cents: 0, gainDB: 1),
                LGCurvePoint(seconds: Float(length), cents: 0, gainDB: -1)]
    }

    /// Stages the note curves for the music snapshot `revision` (count 0 clears them, which is
    /// bit-identical). Returns false if the kernel refused them.
    @discardableResult func applyNoteCurves(to kernel: OpaquePointer, notes: [CompiledNote], revision: Int) -> Bool {
        let table = kernelNoteCurves(notes)
        return table.curves.withUnsafeBufferPointer { curves in
            table.points.withUnsafeBufferPointer { points in
                lg_note_curves(kernel, curves.baseAddress, Int32(curves.count), points.baseAddress, Int32(points.count), Int32(clamping: max(0, revision)))
            }
        } != 0
    }
}
