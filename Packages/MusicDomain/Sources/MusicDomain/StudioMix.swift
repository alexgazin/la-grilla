import Foundation

// MARK: - 58 · Studio mix (A10)
//
// One room for every track, gentle glue on the master and the limiter: new songs start with it
// (Settings › "Sound for new songs"), older songs turn it on in the Mixer. `Project.studioMix == nil`
// is off and leaves the kernel exactly as in build 57: the tracks' own sends, no glue, the limiter
// ceiling of −1 dBFS. `applyDynamics` (StudioDynamics.swift) sends all of it to the live kernel and
// to every export, so what plays is what exports. Claude only ever picks a room name.

public extension StudioRoom {
    /// The send to the shared room by role. Bass is always dry; drums get less than chords and
    /// the melody so the kick stays tight.
    ///
    /// | Room     | Chords | Melody | Drums |
    /// |----------|--------|--------|-------|
    /// | Dry      | 0.08   | 0.06   | 0.04  |
    /// | A little | 0.18   | 0.15   | 0.10  |
    /// | Spacious | 0.30   | 0.25   | 0.15  |
    func send(for role: TrackRole) -> Double {
        let row: (chords: Double, melody: Double, drums: Double) = switch self {
        case .dry: (0.08, 0.06, 0.04)
        case .little: (0.18, 0.15, 0.10)
        case .spacious: (0.30, 0.25, 0.15)
        }
        switch role {
        case .harmony: return row.chords
        case .melody: return row.melody
        case .drums: return row.drums
        case .bass: return 0
        }
    }

    /// The room a genre is usually mixed in: dry for trap, drill, phonk, techno, drum and bass,
    /// bass music, electro and chiptune; spacious for lo-fi and jazz; a little for every other
    /// genre and when the genre is not known.
    /// 65: acoustic and world play a little room, not a spacious one: the handpan rings on by itself
    /// and the flute breathes, and a spacious room on top smeared them (tester: «размазанное»).
    static func preset(for genre: BeatPreset.Genre?) -> StudioRoom {
        switch genre {
        case .trap?, .drill?, .phonk?, .techno?, .dnb?, .bass?, .electro?, .chiptune?: .dry
        case .lofi?, .jazz?: .spacious
        default: .little
        }
    }

    /// 60 · The send of an audio track to the shared room by its kind (architect A1.1): a vocal sits
    /// a little drier than an instrument so the words stay in front.
    ///
    /// | Room     | Vocal | Instrument |
    /// |----------|-------|------------|
    /// | Dry      | 0.08  | 0.08       |
    /// | A little | 0.16  | 0.18       |
    /// | Spacious | 0.24  | 0.30       |
    func send(for kind: AudioTrackKind) -> Double {
        switch (self, kind) {
        case (.dry, _): 0.08
        case (.little, .vocal): 0.16
        case (.little, .instrument): 0.18
        case (.spacious, .vocal): 0.24
        case (.spacious, .instrument): 0.30
        }
    }

    /// One step drier ("drier", «суше»); Dry stays Dry.
    var drier: StudioRoom { self == .spacious ? .little : .dry }
    /// One step more spacious ("more space", «просторнее»); Spacious stays Spacious.
    var roomier: StudioRoom { self == .dry ? .little : .spacious }
}

public extension StudioMix {
    /// The limiter's sample-peak ceiling while the studio is on. The look-ahead limiter holds
    /// samples, not the peaks between them, and limiting itself adds overshoots between samples:
    /// measured on tracks in a minute pushed 1–3 dB into it, a −1.3 dBFS ceiling still let true
    /// peaks reach −0.76 dBTP, while −2 dBFS keeps them at −1.43 dBTP or lower. So the export's
    /// true peak (4× oversampled, `LoudnessMeter.truePeak`) stays at or under −1 dBTP, which is
    /// what the sheet's "Limiter −1 dBFS" promises. An oversampled detector in the kernel's limiter
    /// would let this return to −1.3. Songs without the studio keep `Project.limiterCeilingDB`.
    static let limiterCeilingDB: Float = -2.0

    /// The studio mix a song of `genre` starts with: the genre's room, glue on.
    static func preset(for genre: BeatPreset.Genre?) -> StudioMix {
        StudioMix(room: .preset(for: genre), glue: true)
    }
}

public extension Project {
    /// The genre the song's beats come from: the most common genre among the parts' rhythm
    /// templates (the first part's wins a tie), or nil when no part has one.
    var studioGenre: BeatPreset.Genre? {
        let genres = sections.compactMap { $0.backing?.rhythm.flatMap(BeatPreset.preset)?.genre }
        guard let first = genres.first else { return nil }
        let counts = Dictionary(genres.map { ($0, 1) }, uniquingKeysWith: +)
        let best = counts.values.max() ?? 0
        return genres.first { counts[$0] == best } ?? first
    }

    /// The mix the studio sheet shows: the song's own when it is on, else the genre's preset.
    var proposedStudioMix: StudioMix { studioMix ?? .preset(for: studioGenre) }

    /// The send of track `index` to the shared room. Without the studio it is the track's own
    /// send (as in build 57). With the studio, an own send above 0 still wins (it is never
    /// overwritten); otherwise the room's send for the track's role, and the bass (the bass
    /// track and the beat machine's 808) stays dry.
    func roomSend(track index: Int) -> Double {
        guard tracks.indices.contains(index) else { return 0 }
        let track = tracks[index]
        let own = track.dynamics?.reverbSend ?? 0
        guard let studioMix, own == 0 else { return own }
        if index == BeatMachine.bassTrack(in: self) { return 0 }
        return studioMix.room.send(for: track.role)
    }

    /// 60 · The send of audio track `index` to the shared room. A track without `sends` (every track
    /// made before 60) stays dry, so 59 songs with the studio on keep their bytes: those lanes never
    /// reached the room. With sends, an own `room` always wins; otherwise the studio's room for the
    /// track's kind (an unknown kind counts as an instrument), and nothing without the studio.
    func roomSend(audioTrack index: Int) -> Double {
        guard let tracks = audioTracks, tracks.indices.contains(index), let sends = tracks[index].sends else { return 0 }
        if let own = sends.room { return own }
        guard let studioMix else { return 0 }
        return studioMix.room.send(for: tracks[index].kind ?? .instrument)
    }

    /// True while the master glue runs: the studio is on with Glue. Stems never glue.
    var gluesMaster: Bool { studioMix?.glue == true }

    /// The limiter ceiling the kernel gets while `masterFX.limiter` is on.
    var limiterCeiling: Float { studioMix == nil ? Self.limiterCeilingDB : StudioMix.limiterCeilingDB }

    /// Turns the studio on with `mix` and the limiter with it, in the same edit; nil turns the
    /// studio off and leaves the limiter as it is, so turning it off never makes a song clip.
    /// Track levels, pans and their own sends never change.
    mutating func setStudioMix(_ mix: StudioMix?) {
        studioMix = mix
        guard mix != nil else { return }
        var fx = masterFX ?? MasterFX()
        fx.limiter = true
        masterFX = fx
    }

    /// A copy with the studio set (`setStudioMix`): the two sides of the studio's A/B.
    func withStudioMix(_ mix: StudioMix?) -> Project {
        var copy = self
        copy.setStudioMix(mix)
        return copy
    }
}

/// 58 · The studio's A/B at equal loudness, the way palettes compare (`PaletteAudition`): the
/// current part (at most 8 bars) is rendered offline without the studio (A) and with it (B), the
/// integrated loudness of both is measured, and the louder side's master comes down until the two
/// are within `tolerance` LU. Nothing is ever raised, so neither side is pushed into the limiter or
/// the clip, and "louder" never wins the comparison. The song itself is not changed.
public enum StudioMixAudition {
    /// The longest passage compared.
    public static let maxBars = 8

    public struct Result: Sendable, Equatable {
        /// A: the song without the studio, its master possibly lowered.
        public var without: Project
        /// B: the song with the studio, its master possibly lowered.
        public var studio: Project
        public var withoutLevel: LoudnessMeter.Measurement
        public var studioLevel: LoudnessMeter.Measurement
        public var differenceLU: Double { studioLevel.integratedLUFS - withoutLevel.integratedLUFS }
        /// Nothing sounds in the passage (no chords, beat or notes): there is nothing to compare.
        public var isSilent: Bool { !withoutLevel.integratedLUFS.isFinite && !studioLevel.integratedLUFS.isFinite }
        /// True when both sides were measured and land within `tolerance` LU of each other.
        public func isMatched(tolerance: Double = 0.5) -> Bool {
            differenceLU.isFinite && abs(differenceLU) <= tolerance
        }
        /// The common level shown under the comparison ("both −14.2 LUFS").
        public var levelLUFS: Double { (withoutLevel.integratedLUFS + studioLevel.integratedLUFS) / 2 }
    }

    /// The passage compared: the part from its start, at most `maxBars` bars.
    public static func range(of section: Section, in project: Project) -> Range<Int> {
        let start = min(max(0, section.start), max(0, project.length - 1))
        let end = min(project.length, section.start + min(section.length, maxBars * barTicks))
        return start..<max(start + 1, end)
    }

    /// A (studio off) and B (studio on with `mix`, limiter on), before matching.
    public static func sides(_ project: Project, mix: StudioMix) -> (without: Project, studio: Project) {
        (project.withStudioMix(nil), project.withStudioMix(mix))
    }

    public static func matched(_ project: Project, mix: StudioMix, range: Range<Int>, samples: SampleLibrary = SampleLibrary(),
                               tolerance: Double = 0.5) async throws -> Result {
        var (a, b) = sides(project, mix: mix)
        var levelA = try await PaletteAudition.loudness(a, range: range, samples: samples)
        var levelB = try await PaletteAudition.loudness(b, range: range, samples: samples)
        for _ in 0..<4 {
            guard levelA.integratedLUFS.isFinite, levelB.integratedLUFS.isFinite else { break }
            let difference = levelB.integratedLUFS - levelA.integratedLUFS
            guard abs(difference) > tolerance else { break }
            try Task.checkCancellation()
            if difference > 0 {
                let master = max(-60, b.master - difference)
                guard master < b.master else { break }
                b.master = master
                levelB = try await PaletteAudition.loudness(b, range: range, samples: samples)
            } else {
                let master = max(-60, a.master + difference)
                guard master < a.master else { break }
                a.master = master
                levelA = try await PaletteAudition.loudness(a, range: range, samples: samples)
            }
        }
        return Result(without: a, studio: b, withoutLevel: levelA, studioLevel: levelB)
    }
}
