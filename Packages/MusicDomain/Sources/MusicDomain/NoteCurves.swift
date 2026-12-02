import AudioDSP
import Foundation

// MARK: - 59 · Per-note curves for the kernel (architect B2)
//
// The bends and vibrato of `CompiledNote.expression`, keyed by (track, tick, pitch) of the final
// performed notes (after `PlaybackFeel`), staged with the music revision they belong to. Live
// playback and export call it with the notes they submit, so both bend the same way. Group F owns
// this file.

public extension Project {
    /// The curves for `notes` (the notes just submitted to the kernel), sorted by (track, tick, pitch).
    /// Step 0: none. Group F builds them from `CompiledNote.expression` and the instrument's bend
    /// policy; a song without expression keeps sending count 0.
    func kernelNoteCurves(_ notes: [CompiledNote]) -> (curves: [LGNoteCurve], points: [LGCurvePoint]) {
        _ = notes
        return ([], [])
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
