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
        guard ticksPerSecond.isFinite, ticksPerSecond > 0, notes.contains(where: { $0.expression != nil }) else { return ([], []) }
        var policies: [Int: BendPolicy] = [:]
        var entries: [(track: Int, tick: Int, pitch: Int, expression: NoteExpression)] = []
        for note in notes {
            guard let expression = note.expression, !expression.isEmpty, note.pad < 0 else { continue }
            let policy = policies[note.track] ?? bendPolicy(track: note.track)
            policies[note.track] = policy
            guard let kept = expression.keeping(policy == .full ? .bendsAndVibrato : policy == .vibratoOnly ? .vibratoOnly : .flat) else { continue }
            entries.append((note.track, note.tick, note.pitch, kept))
        }
        entries.sort { ($0.track, $0.tick, $0.pitch) < ($1.track, $1.tick, $1.pitch) }
        var curves: [LGNoteCurve] = []
        var points: [LGCurvePoint] = []
        var lastKey: (Int, Int, Int)?
        for entry in entries {
            if let lastKey, lastKey == (entry.track, entry.tick, entry.pitch) { continue }
            let bend = entry.expression.bend ?? []
            guard curves.count < 4_096, points.count + bend.count <= 65_536 else { break }
            var curve = LGNoteCurve()
            curve.track = Int32(entry.track); curve.tick = Int32(entry.tick); curve.pitch = Int32(entry.pitch)
            curve.first = Int32(points.count); curve.count = Int32(bend.count)
            for point in bend {
                points.append(LGCurvePoint(seconds: Float(Double(point.tick) / ticksPerSecond), cents: Float(min(2_400, max(-2_400, point.cents))), gainDB: 0))
            }
            if let vibrato = entry.expression.vibrato, vibrato.depthCents > 0 {
                curve.vibratoRateHz = Float(vibrato.rateHz); curve.vibratoCents = Float(vibrato.depthCents)
                curve.vibratoDelaySeconds = Float(Double(vibrato.delayTicks) / ticksPerSecond)
            }
            curves.append(curve)
            lastKey = (entry.track, entry.tick, entry.pitch)
        }
        return (curves, points)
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
