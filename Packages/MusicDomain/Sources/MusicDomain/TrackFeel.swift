import AudioDSP
import Foundation

/// 58 · Thin Swift wrappers over the sound-realism kernel API. Group A owns this file and the
/// kernel behind it (A1–A3, A11, glue, LGS2); group B calls `applyFeel` next to `applyDynamics`,
/// group C calls `glue`, group D builds LGS2 banks.
public enum SoundKernel {
    /// Per-track feel in project track order (at most 8). An empty array clears it; all-zero
    /// values are bit-identical to never calling it.
    @discardableResult
    public static func trackFeel(_ kernel: OpaquePointer, _ tracks: [LGTrackFeel]) -> Bool {
        tracks.withUnsafeBufferPointer { buffer in lg_track_feel(kernel, buffer.baseAddress, Int32(buffer.count)) } != 0
    }

    /// The master glue compressor of the studio mix (2:1, about −2 dB, never more than −4 dB).
    /// Off is bit-identical to never calling it. A master-only stage: leave it off for stems.
    @discardableResult
    public static func glue(_ kernel: OpaquePointer, enabled: Bool) -> Bool {
        lg_glue(kernel, enabled ? 1 : 0) != 0
    }

    /// An LGS2 bank (velocity layers × variants), or nil when the zones are invalid. Zones are
    /// sorted by (pitch, velocityTop, variant), variants 0, 1, 2… per group, the top layer 127,
    /// at most 384 zones, 8 layers, 16 variants and 8 000 000 frames (see `GrillaKernel.h`).
    /// The kernel copies the PCM; release the bank with `lg_sample_release`.
    public static func sampleBankV2(rate: Int, zones: [LGSampleZone2], pcm: [Int16], ringsOut: Bool) -> OpaquePointer? {
        guard let rate32 = Int32(exactly: rate), let frames = Int32(exactly: pcm.count), let count = Int32(exactly: zones.count) else { return nil }
        return zones.withUnsafeBufferPointer { table in
            pcm.withUnsafeBufferPointer { samples in
                lg_sample_create_v2(rate32, table.baseAddress, count, samples.baseAddress, frames, ringsOut ? 1 : 0)
            }
        }
    }

    /// Voices sounding at the end of the last rendered block on a track, or on all buses for -1.
    public static func voices(_ kernel: OpaquePointer, track: Int = -1) -> Int {
        Int(lg_voices(kernel, Int32(clamping: track)))
    }
}

/// 58 · The DSP table behind the kernel feel (A1 release, A2 velocity curve and tone, A3 per-hit
/// spread, A11 loop-seam release). Claude and the UI only ever pick a `FeelLevel`; the numbers
/// live here.
public enum TrackFeel {
    /// Release after note-off of a sampled voice: piano 0.6 s, guitars 0.25 s.
    public static let pianoRelease: Float = 0.6, guitarRelease: Float = 0.25
    /// Other sampled melodic sounds get a short natural release, a bass a tighter one.
    public static let otherRelease: Float = 0.25, bassRelease: Float = 0.15
    /// A repeat of the same pitch fades the earlier voice over this time.
    public static let sameNoteFadeMs: Float = 40
    /// Velocity curve γ: LGS1 and synths 1.8, LGS2 1.2 (its layers already carry the loudness).
    public static let curve: Float = 1.8, studioCurve: Float = 1.2
    /// The loop seam releases tails over this time.
    public static let loopRelease: Float = 0.15
    /// Full per-hit spread (at "Natural"): ±5 cents, ±1.5 dB, tone ±10 %.
    public static let pitchCents: Float = 5, gainDB: Float = 1.5, toneSpread: Float = 0.1

    /// A3 spread scale by level: Light 0.5×, Natural 1×, Loose 1.3×. A song on the grid that
    /// plays a recorded studio sound gets the light spread on that track only.
    public static func spreadScale(_ level: FeelLevel) -> Float {
        switch level {
        case .none, .light: 0.5
        case .natural: 1
        case .loose: 1.3
        }
    }

    /// The stable identity of a track in the per-hit seed: the same FNV-1a key the live layout
    /// gives the kernel, so live playback and export hear the same spread.
    public static func identity(of id: UUID) -> UInt64 {
        var value: UInt64 = 14_695_981_039_346_656_037
        var bytes = id.uuid
        withUnsafeBytes(of: &bytes) { raw in for byte in raw { value = (value ^ UInt64(byte)) &* 1_099_511_628_211 } }
        return value == 0 ? 1 : value
    }

    /// The release of a track's sampled sound: 59, its catalog instrument's (piano-v2 0.6 s and
    /// steel-guitar 0.25 s, exactly the 58 values); else from its studio sound id or its sample's
    /// name (the factory names in English or Russian, or an imported file's name).
    static func release(for track: Track) -> Float {
        if let entry = InstrumentCatalog.entry(track.studioSound), !entry.isKit, entry.expression.releaseSeconds > 0,
           entry.expression.releaseSeconds.isFinite {
            return Float(min(4, entry.expression.releaseSeconds))
        }
        let name = (track.studioSound ?? track.instrumentSample?.name ?? "").lowercased()
        if ["guitar", "гитар"].contains(where: { word in name.contains(word) }) { return guitarRelease }
        if ["piano", "пианино", "рояль", "фортепиано"].contains(where: { word in name.contains(word) }) { return pianoRelease }
        return track.role == .bass ? bassRelease : otherRelease
    }

    /// On the grid < Light < Natural < Loose.
    static func rank(_ level: FeelLevel) -> Int {
        switch level {
        case .none: 0
        case .light: 1
        case .natural: 2
        case .loose: 3
        }
    }

    /// One track's kernel feel at `level`.
    static func kernelValue(for track: Track, level: FeelLevel, seedOrigin: Int32) -> LGTrackFeel {
        var value = LGTrackFeel()
        let studio = track.studioSound != nil, sampled = studio || track.instrumentSample != nil
        let scale = spreadScale(level)
        value.releaseSeconds = track.role != .drums && sampled ? release(for: track) : 0
        value.sameNoteFadeMs = sameNoteFadeMs
        value.velocityCurve = studio ? studioCurve : curve
        value.velocityTone = track.role == .drums || studio ? 0.5 : track.role == .bass ? 0.8 : 1
        // 65: a realism track whose bank has one or two velocity layers darkens its soft notes more.
        if studio, let tone = InstrumentRealism.velocityTone(for: track) { value.velocityTone = tone }
        value.pitchCents = pitchCents * scale
        value.gainDB = gainDB * scale
        value.toneSpread = toneSpread * scale
        value.loopReleaseSeconds = loopRelease
        value.seedOrigin = seedOrigin
        value.identity = identity(of: track.id)
        return value
    }
}

extension Project {
    /// The loosest feel any part plays with (the song's own when there are no parts): the level
    /// of the kernel feel, which is per track rather than per part.
    var kernelFeelLevel: FeelLevel {
        let levels = sections.isEmpty ? [feel ?? FeelLevel.none] : sections.map { section in resolvedFeel(for: section) }
        return levels.max { left, right in TrackFeel.rank(left) < TrackFeel.rank(right) } ?? FeelLevel.none
    }
}

public extension Project {
    /// 58 · The per-track kernel feel in project track order (at most 8 tracks). Every track gets
    /// it when any part plays with a feel other than on the grid; otherwise only tracks with a
    /// recorded studio sound (LGS2) do and the rest stay all-zero. Empty for a classic song.
    func kernelFeel(seedOrigin: Int = 0) -> [LGTrackFeel] {
        let level = kernelFeelLevel, origin = Int32(clamping: max(0, seedOrigin))
        let playing = tracks.prefix(masterBus)
        let everyTrack = level != FeelLevel.none
        guard everyTrack || playing.contains(where: { $0.studioSound != nil }) else { return [] }
        return playing.map { track in
            // 69 · The backing click gets no per-hit spread.
            track.id == ClickTrack.id ? LGTrackFeel() : everyTrack || track.studioSound != nil ? TrackFeel.kernelValue(for: track, level: level, seedOrigin: origin) : LGTrackFeel()
        }
    }

    /// 58 · Sends the per-track feel (release, velocity curve and tone, per-hit spread, loop seam)
    /// to a live or offline kernel; `seedOrigin` is the first tick of an exported range, so a
    /// fragment hears the same spread as the song. A classic song sends count 0, which clears a
    /// reused live kernel back to classic. Call it wherever `applyDynamics` is called.
    @discardableResult
    func applyFeel(to kernel: OpaquePointer, seedOrigin: Int = 0) -> Bool {
        SoundKernel.trackFeel(kernel, kernelFeel(seedOrigin: seedOrigin))
    }
}
