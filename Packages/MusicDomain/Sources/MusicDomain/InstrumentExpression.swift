import AudioDSP
import Foundation

// MARK: - 59 · Per-track expression for the kernel (architect A6)
//
// Live playback (`AudioController.submit`, `mix`) and every export (`OfflineRenderer`) call
// `applyExpression` next to `applyFeel`, so both hear the same vibrato, legato, release samples
// and choke fades. The values come from the catalog (`InstrumentEntry.expression`, articulations
// and bend policy); Claude and the UI never set DSP numbers, they pick ids. A track without a
// catalog instrument stays all-zero, and a song whose tracks are all zero sends count 0, which is
// bit-identical to never calling it. Group C owns this file.

public enum InstrumentExpression {
    /// The level of release samples (LGS3 kind-1 zones) under the note that triggers them.
    public static let releaseGainDB: Float = -4
    /// With legato, the new voice starts this far into its zone (A6: 30–80 ms skips the attack).
    public static let attackSkipSeconds: Float = 0.05
    /// 65: a realism line slurs a note that starts within this time of the previous one's end.
    public static let realismLegatoSeconds: Float = 0.03

    /// One track's kernel expression for its catalog instrument (all zero for none).
    public static func kernelValue(for track: Track) -> LGTrackExpression {
        var value = LGTrackExpression()
        guard let entry = InstrumentCatalog.entry(track.studioSound), entry.fits(track.role) else { return value }
        let defaults = entry.expression
        if entry.isKit {
            // A recorded hat closes like a pedal instead of the 3 ms cut (only kits with choke groups).
            if let groups = defaults.chokeGroups, !groups.isEmpty {
                value.chokeFadeMs = clamp(defaults.chokeFadeMs ?? InstrumentKernelDefaults.chokeFadeMs, 0...500)
            }
            return value
        }
        // Piano, mallets and plucked strings do not bend or wobble (their notes keep the data).
        if entry.bendPolicy != .none, defaults.vibratoCents > 0, defaults.vibratoRateHz > 0 {
            value.vibratoRateHz = clamp(defaults.vibratoRateHz, 0...12)
            value.vibratoCents = clamp(defaults.vibratoCents, 0...200)
            value.vibratoDelaySeconds = clamp(defaults.vibratoDelaySeconds, 0...4)
        }
        if defaults.mono {
            value.mono = 1
            if defaults.legatoSeconds > 0 || entry.articulations.contains(.legato) {
                value.legatoSeconds = clamp(defaults.legatoSeconds > 0 ? defaults.legatoSeconds : 0.03, 0...0.2)
                value.attackSkipSeconds = attackSkipSeconds
            }
        } else if InstrumentRealism.slurs(track) {
            // 65: a wind, brass or bowed solo line plays one note at a time and slurs the notes
            // that touch (the articulation pass leaves a breath before the tongued ones).
            value.mono = 1
            value.legatoSeconds = realismLegatoSeconds
            value.attackSkipSeconds = attackSkipSeconds
        }
        if entry.articulations.contains(.release) || entry.full?.releaseSamples == true { value.releaseGainDB = releaseGainDB }
        return value
    }

    /// True when every field is zero: the classic behaviour of that track.
    public static func isNeutral(_ value: LGTrackExpression) -> Bool {
        value.vibratoRateHz == 0 && value.vibratoCents == 0 && value.vibratoDelaySeconds == 0 && value.tremoloDB == 0
            && value.legatoSeconds == 0 && value.attackSkipSeconds == 0 && value.portamentoSeconds == 0 && value.releaseGainDB == 0
            && value.chokeFadeMs == 0 && value.mono == 0
    }

    static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Float {
        Float(value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : 0)
    }
}

public extension Project {
    /// The per-track kernel expression in project track order (at most 8), from the catalog for
    /// tracks with a catalog `studioSound`. Empty (count 0, bit-identical) when every track is
    /// neutral: a classic song and a build-58 song (piano-v2, steel-guitar) send nothing.
    func kernelExpression() -> [LGTrackExpression] {
        let values = tracks.prefix(masterBus).map(InstrumentExpression.kernelValue(for:))
        return values.allSatisfy(InstrumentExpression.isNeutral) ? [] : values
    }

    /// Sends the per-track expression to a live or offline kernel. Returns false if the kernel
    /// refused it. 65: the per-track instrument realism goes with it (`kernelRealism`), so live
    /// playback and every export hear the same stereo, key spread and damping.
    @discardableResult func applyExpression(to kernel: OpaquePointer) -> Bool {
        let expressed = InstrumentKernel.trackExpression(kernel, kernelExpression())
        let realism = InstrumentKernel.trackRealism(kernel, kernelRealism())
        return expressed && realism
    }
}
