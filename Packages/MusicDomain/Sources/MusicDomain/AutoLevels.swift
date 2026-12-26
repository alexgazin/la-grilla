import Foundation

/// 84 · A generated song gets its levels before anybody hears it.
///
/// Until 83 the parts' balance (`AutoMix`) and the master (`AutoMaster`) were measured after Apply, on about six renders of
/// the whole song. «Listen» played the raw mix, near −34 LUFS and with another balance; Apply put it in place; and some time
/// later, often in the middle of a bar, the song became 20 dB louder.
///
/// The same decisions now take a few seconds of rendering: every part alone over the bars where it plays most, then the mix
/// over the bars where the whole song plays most. How much louder those bars are than the song around them is read from its
/// notes, so the song as a whole, not its loudest bars, lands on the target.
public enum AutoLevels {
    /// The faders and the master for one song.
    public struct Levels: Equatable, Sendable {
        /// Track id → fader, dB. Only the tracks that move.
        public var faders: [UUID: Double]
        /// The song's own master fader, dB, when the tracks' faders had no more room; nil keeps it.
        public var master: Double?
        public var mastering: Mastering?
        public var isEmpty: Bool { faders.isEmpty && master == nil && mastering == nil }
    }

    /// How much music is rendered, seconds: of one part alone and of the whole mix.
    /// `--levels-short`, for the interface tests: an unoptimised build on a loaded simulator renders slower than the song plays.
    private static let short = ProcessInfo.processInfo.arguments.contains("--levels-short")
    static let partSeconds = short ? 1.5 : 8.0
    static let mixSeconds = short ? 2.5 : 14.0
    /// Where a new song's master fader stands, and as far as it comes up, dB. One that the musician moved stays where it is.
    static let startingMasterDB = -3.0
    static let masterCeilingDB = 0.0

    /// `song` with its levels, ready to hear and to apply as one edit; nil when it keeps the ones it has
    /// (`AutoMaster.wants`: mastered already, or with recorded audio of the musician's).
    public static func levelled(_ song: Project, words: String = "", holding: Set<UUID> = [], samples: SampleLibrary = SampleLibrary(),
                                takes: any AudioTakeSource = AudioTakeLibrary()) async throws -> Project? {
        guard let levels = try await measure(song, words: words, holding: holding, samples: samples, takes: takes) else { return nil }
        var result = song
        return apply(levels, measured: song, to: &result) ? result : nil
    }

    /// The levels for `song`, measured on its own sound; nil when it is silent, needs none or is not one this pass touches. The faders of
    /// `holding` keep their place among each other (a backing's new parts are set against the song's own).
    public static func measure(_ song: Project, words: String = "", holding: Set<UUID> = [], samples: SampleLibrary = SampleLibrary(),
                               takes: any AudioTakeSource = AudioTakeLibrary()) async throws -> Levels? {
        guard AutoMaster.wants(song) else { return nil }
        let activity = Activity(song)
        let parts = try await loudness(of: song, activity: activity, samples: samples, takes: takes)
        guard !parts.isEmpty else { return nil }
        var mixed = song
        AutoMix.apply(AutoMix.moves(song, loudness: parts, genre: AutoMix.genre(of: song, words: words), locked: holding), to: &mixed)
        var shape = Shape(mixed, measured: song, parts: parts, activity: activity)
        // The faders come up together first: the packs play quietly, and the master alone cannot lift them enough.
        let lift = AutoMaster.lift(forLUFS: shape.songLUFS + song.master, in: mixed)
        if lift > 0 {
            AutoMaster.applyLift(lift, to: &mixed)
            shape = Shape(mixed, measured: song, parts: parts, activity: activity)
        }
        // What the faders had no room for, the song's master fader takes: the mastering's +18 dB would not reach the target.
        let missing = AutoMaster.preMasterLUFS - shape.songLUFS - mixed.master, room = masterCeilingDB - mixed.master
        if song.master == startingMasterDB, missing.isFinite, min(missing, room) >= 0.5 { mixed.master += (min(missing, room) * 10).rounded() / 10 }
        try Task.checkCancellation()
        let source = try await MasteringMeasure.measure(mixed, range: activity.ticks(shape.window), samples: samples, takes: takes)
        defer { source.discard() }
        try Task.checkCancellation()
        var proposal = try MasteringPlanner.propose(Mastering(target: .custom, customLUFS: AutoMaster.targetLUFS, glue: .medium), source: source,
                                                    adjustDB: shape.overSongDB, revision: song.revision, squeezeLimitDB: AutoMaster.squeezeLimitDB)
        // The numbers on the Master screen are the song's, not its loudest bars'.
        if let window = proposal.mastering.measured {
            proposal.mastering.measured?.integratedLUFS = max(-120, window.integratedLUFS - shape.overSongDB)
            proposal.mastering.measured?.loudestTick = activity.ticks(shape.window).lowerBound
        }
        let keepsLoudness = proposal.advice == .silent || proposal.mastering.gainDB < AutoMaster.minimumGainDB
        let faders = Dictionary(uniqueKeysWithValues: zip(song.tracks, mixed.tracks).filter { $0.gain != $1.gain }.map { ($1.id, $1.gain) })
        let levels = Levels(faders: faders, master: mixed.master == song.master ? nil : mixed.master, mastering: keepsLoudness ? nil : proposal.mastering)
        return levels.isEmpty ? nil : levels
    }

    /// The tracks of the musician's song whose faders stay while a backing is levelled around them: they play what they played, and
    /// somebody has set them, the musician or the last automatic pass. A song still on a new track's faders was never mixed.
    static func held(before: Project, after: Project) -> Set<UUID> {
        let sounding = AutoMaster.sounding(before), levelled = AutoMaster.isAutomatic(before.mastering)
        let starting = Set([Track(role: .harmony).gain] + AudibleArrangement.levels.values + AudibleArrangement.nativeLevels.values)
        return Set(before.tracks.filter { old in
            guard sounding.contains(old.id), let new = after.tracks.first(where: { $0.id == old.id }), new.gain == old.gain,
                  new.studioSound == old.studioSound, new.synth == old.synth, new.instrumentSample == old.instrumentSample,
                  new.instrumentPlugin == old.instrumentPlugin else { return false }
            return levelled || !starting.contains(old.gain)
        }.map(\.id))
    }

    /// Puts `levels` on the song when its music is still the one that was measured. `mastered: false` takes the parts' balance only,
    /// for a song that a voice is recorded over next. `revision`: the song's own once it is saved, the next one for an edit.
    @discardableResult
    public static func apply(_ levels: Levels, measured song: Project, to project: inout Project, mastered: Bool = true, revision: Int? = nil) -> Bool {
        guard AutoMaster.wants(project), project.tracks == song.tracks, project.sections == song.sections, project.patterns == song.patterns,
              project.bpm == song.bpm, project.master == song.master else { return false }
        AutoMix.apply(levels.faders, to: &project)
        guard mastered else { return true }
        if let master = levels.master { project.master = master }
        if var mastering = levels.mastering {
            mastering.measured?.revision = revision ?? project.revision + 1
            project.mastering = mastering
            project.normalizeSchema()
        }
        return true
    }

    /// `now` as it was written, before this pass set its faders and master: for an instrument that comes later from its pack and is as
    /// loud as it is, not as its stand-in was. Nil once somebody has moved a fader or the master, and while a part is soloed, or muted or
    /// locked since: that would be levelled without it, or against it.
    public static func written(_ now: Project, levelled: Project, before: Project) -> Project? {
        guard now.id == levelled.id, now.tracks.map(\.id) == levelled.tracks.map(\.id), before.tracks.count == now.tracks.count,
              now.tracks.map(\.gain) == levelled.tracks.map(\.gain), now.master == levelled.master, !now.tracks.contains(where: \.solo),
              now.tracks.map(\.mute) == levelled.tracks.map(\.mute),
              now.tracks.map({ $0.locked == true }) == levelled.tracks.map({ $0.locked == true }),
              AutoMaster.isAutomatic(now.mastering), now.mastering?.gainDB == levelled.mastering?.gainDB else { return nil }
        var result = now
        for index in result.tracks.indices { result.tracks[index].gain = before.tracks[index].gain }
        result.master = before.master
        result.mastering = nil
        result.normalizeSchema()
        return result
    }

    // MARK: The parts

    /// Integrated loudness (LUFS) of every audible part alone, over the bars where it plays most; silent parts are left out.
    static func loudness(of song: Project, activity: Activity, samples: SampleLibrary, takes: any AudioTakeSource) async throws -> [UUID: Double] {
        let sounding = AutoMaster.sounding(song)
        let jobs = song.tracks.indices.filter { sounding.contains(song.tracks[$0].id) && activity.energy[$0].contains { $0 > 0 } }
        // The sound the musician hears meanwhile keeps two cores. Every render opens all plug-ins of the song: then one at a time.
        let hosted = song.tracks.contains { $0.instrumentPlugin != nil }
        let width = hosted ? 1 : max(1, min(3, ProcessInfo.processInfo.activeProcessorCount - 2))
        return try await withThrowingTaskGroup(of: (UUID, Double)?.self) { group in
            var waiting = jobs.makeIterator(), result: [UUID: Double] = [:]
            func next() {
                guard let index = waiting.next() else { return }
                let id = song.tracks[index].id, range = activity.ticks(activity.busiest(activity.energy[index], seconds: partSeconds))
                group.addTask {
                    try Task.checkCancellation()
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("AutoLevels-\(UUID().uuidString).wav")
                    defer { try? FileManager.default.removeItem(at: url) }
                    let settings = WAVSettings(sampleRate: 48_000, bitDepth: 24, tailSeconds: 0, dither: false)
                    _ = try await OfflineRenderer.render(song, to: url, settings: settings, range: range, isolatedTrack: id, samples: samples, takes: takes)
                    let report = try MasteringMeasure.analyse(url, gain: 1, bpm: song.bpm, lengthTicks: range.count)
                    return report.isSilent ? nil : (id, report.integratedLUFS)
                }
            }
            for _ in 0..<width { next() }
            while let part = try await group.next() {
                if let part { result[part.0] = part.1 }
                next()
            }
            return result
        }
    }

    /// How much every part plays in every bar, read from the notes as they are performed.
    struct Activity {
        /// Track → bar → energy: velocity squared times how long the note sounds in the bar.
        let energy: [[Double]]
        let bars: Int
        private let length: Int
        private let barSeconds: Double

        init(_ song: Project) {
            length = max(1, song.length)
            bars = (length + barTicks - 1) / barTicks
            barSeconds = 240 / max(1, song.bpm)
            var energy = [[Double]](repeating: [Double](repeating: 0, count: bars), count: song.tracks.count)
            for note in PlaybackFeel.performed(song, range: 0..<length) where song.tracks.indices.contains(note.track) {
                let velocity = Double(note.velocity) / 127
                // A drum rings on after its short note.
                let sounding = song.tracks[note.track].role == .drums ? max(note.duration, ppq / 2) : note.duration
                var tick = note.tick
                let end = min(length, note.tick + sounding)
                while tick < end {
                    let bar = tick / barTicks, stop = min(end, (bar + 1) * barTicks)
                    energy[note.track][bar] += velocity * velocity * Double(stop - tick)
                    tick = stop
                }
            }
            self.energy = energy
        }

        /// The run of bars, about `seconds` long, that holds the most of `values`.
        func busiest(_ values: [Double], seconds: Double) -> Range<Int> {
            let count = min(bars, max(1, Int((seconds / barSeconds).rounded(.up))))
            var sum = values[0..<count].reduce(0, +), best = sum, start = 0
            for first in stride(from: 1, through: bars - count, by: 1) {
                sum += values[first + count - 1] - values[first - 1]
                if sum > best * 1.000_001 { best = sum; start = first }
            }
            return start..<start + count
        }

        func ticks(_ window: Range<Int>) -> Range<Int> { window.lowerBound * barTicks..<min(length, window.upperBound * barTicks) }
    }

    /// The song's loudness bar by bar, put together from the parts measured alone.
    struct Shape {
        /// The bars the mix is measured on.
        let window: Range<Int>
        /// The song's integrated loudness before the master fader, LUFS.
        let songLUFS: Double
        /// How much louder the window is than the whole song, dB.
        let overSongDB: Double

        /// `parts` were measured on `measured`; `song` is the same music with other faders.
        init(_ song: Project, measured: Project, parts: [UUID: Double], activity: Activity) {
            var power = [Double](repeating: 0, count: activity.bars)
            for index in song.tracks.indices {
                guard let lufs = parts[song.tracks[index].id] else { continue }
                let own = activity.energy[index], heard = activity.busiest(own, seconds: AutoLevels.partSeconds)
                let level = own[heard].filter { $0 > 0 }.reduce(0, +) / Double(max(1, own[heard].filter { $0 > 0 }.count))
                guard level > 0 else { continue }
                let scale = pow(10, (lufs + song.tracks[index].gain - measured.tracks[index].gain) / 10) / level
                for bar in power.indices { power[bar] += own[bar] * scale }
            }
            window = activity.busiest(power, seconds: AutoLevels.mixSeconds)
            songLUFS = Self.gated(power)
            overSongDB = songLUFS.isFinite ? max(0, min(6, Self.gated(Array(power[window])) - songLUFS)) : 0
        }

        /// The mean of the bars as BS.1770 gates it: nothing under −70 LUFS, then nothing 10 LU under the mean.
        static func gated(_ power: [Double]) -> Double {
            let heard = power.filter { $0 > 1e-7 }
            guard !heard.isEmpty else { return -.infinity }
            let gate = heard.reduce(0, +) / Double(heard.count) / 10
            let kept = heard.filter { $0 > gate }
            return 10 * log10(kept.reduce(0, +) / Double(max(1, kept.count)))
        }
    }
}
