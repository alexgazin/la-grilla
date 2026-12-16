import Foundation
import Testing
@testable import MusicDomain

/// 58 · Р1: the live feel moves timing and velocity on the audio paths only, within the table's
/// limits, deterministically, without losing a note or moving one before the loop start.
struct PlaybackFeelTests {
    /// Four bars in two parts: kick, snare and sixteenth hats; one block chord per bar; an eighth
    /// bass; a melody with notes on the grid and one played between the steps.
    static func band(feel: FeelLevel? = .natural, bpm: Double = 100) throws -> Project {
        var project = Project(name: "Feel", bars: 2)
        project.bpm = bpm
        try SectionEditing.append(name: "Chorus", bars: 2, to: &project)
        project.tracks.append(Track(role: .bass))
        let chords: [BackingEditor.ChordSlot] = [.init(Chord(root: 0), beats: 4), .init(Chord(root: 7), beats: 4)]
        for section in project.sections { try BackingEditor.writeChords(chords, sectionID: section.id, fill: true, in: &project) }
        try BackingEditor.update(project.sections.map(\.id), in: &project) { $0.bass = .eighths }
        for clip in project.tracks[1].clips {
            let index = try #require(project.patterns.firstIndex { $0.id == clip.patternID })
            for bar in 0..<(project.patterns[index].length / barTicks) {
                for tick in [0, 1920] { project.patterns[index].drums.append(DrumEvent(tick: bar * barTicks + tick, pad: 0)) }
                for tick in [960, 2880] { project.patterns[index].drums.append(DrumEvent(tick: bar * barTicks + tick, pad: 1)) }
                for tick in stride(from: 0, to: barTicks, by: 240) { project.patterns[index].drums.append(DrumEvent(tick: bar * barTicks + tick, pad: 2, velocity: 80)) }
            }
        }
        try project.addMelody(name: "Lead")
        let melody = project.tracks.count - 1
        for clip in project.tracks[melody].clips {
            guard let pattern = project.patterns.firstIndex(where: { $0.id == clip.patternID }) else { continue }
            project.patterns[pattern].notes = [NoteEvent(tick: 0, duration: 480, pitch: 72), NoteEvent(tick: 480, duration: 480, pitch: 74),
                                                NoteEvent(tick: 1000, duration: 400, pitch: 76), NoteEvent(tick: 1920, duration: 960, pitch: 77)]
        }
        project.feel = feel
        try project.validate()
        return project
    }

    /// Pairs each performed note with its compiled one (same track and pitch, in time order).
    static func pairs(_ compiled: [CompiledNote], _ performed: [CompiledNote]) -> [(CompiledNote, CompiledNote)] {
        func key(_ note: CompiledNote) -> String { "\(note.track)·\(note.pitch)·\(note.pad)" }
        let before = Dictionary(grouping: compiled, by: key).mapValues { $0.sorted { $0.tick < $1.tick } }
        let after = Dictionary(grouping: performed, by: key).mapValues { $0.sorted { $0.tick < $1.tick } }
        return before.flatMap { key, notes in zip(notes, after[key] ?? []).map { ($0, $1) } }
    }

    @Test func aClassicSongPlaysItsCompiledNotes() throws {
        let demo = Project.demo()
        let notes = Compiler.notes(demo)
        #expect(PlaybackFeel.apply(notes, project: demo) == notes)
        let grid = try Self.band(feel: nil)
        #expect(PlaybackFeel.apply(Compiler.notes(grid), project: grid) == Compiler.notes(grid))
        var cache = MusicCompilationCache()
        #expect(cache.performedNotes(grid) == Compiler.notes(grid))
    }

    @Test func theFeelIsDeterministicAndSeededByTheTrack() throws {
        let project = try Self.band()
        let notes = Compiler.notes(project)
        let once = PlaybackFeel.apply(notes, project: project), twice = PlaybackFeel.apply(notes, project: project)
        #expect(once == twice)
        #expect(once != notes, "Natural moves something")
        var other = project
        other.tracks[1].id = UUID()
        #expect(PlaybackFeel.apply(Compiler.notes(other), project: other) != once, "Another drum track breathes differently")
        #expect(FeelDice(track: project.tracks[0].id) == FeelDice(track: project.tracks[0].id))
    }

    @Test func everyLevelStaysInsideTheTable() throws {
        for level in [FeelLevel.light, .natural, .loose] {
            for bpm in [70.0, 100, 140] {
                let project = try Self.band(feel: level, bpm: bpm)
                let compiled = Compiler.notes(project)
                let performed = PlaybackFeel.apply(compiled, project: project)
                #expect(performed.count == compiled.count, "The number of notes never changes")
                let perMs = PlaybackFeel.ticks(perMillisecond: bpm)
                let profile = try #require(PlaybackFeel.profile(level))
                for (before, after) in Self.pairs(compiled, performed) {
                    let ms = Double(after.tick - before.tick) / perMs
                    let slack = 1 / perMs
                    let role = PlaybackFeel.role(of: before, track: project.tracks[before.track].role)
                    switch role {
                    case .behind: #expect(ms > 0 && ms <= 8 + slack, "Snare behind: \(ms) ms")
                    case .kick, .drum, .hat: #expect(abs(ms) <= 6 + slack, "Drums: \(ms) ms")
                    case .bass: #expect(abs(ms) <= 5 + slack, "Bass: \(ms) ms")
                    case .chord: #expect(ms >= 0 && ms <= 15 + slack, "Keys: \(ms) ms")
                    case .melody: #expect(abs(ms) <= 15 + slack, "Melody: \(ms) ms")
                    }
                    let spread = profile.velocity + profile.topVoice + profile.hatWeak
                    #expect(abs(after.velocity - before.velocity) <= spread)
                }
            }
        }
    }

    @Test func nothingMovesBeforeTheLoopStartOrTheSong() throws {
        let project = try Self.band(feel: .loose)
        let compiled = Compiler.notes(project)
        let loop = project.sections[1].start
        let performed = PlaybackFeel.apply(compiled, project: project, floor: loop)
        #expect(performed.allSatisfy { $0.tick >= 0 && $0.tick + $0.duration <= project.length })
        #expect(performed.filter { $0.tick >= loop }.count == compiled.filter { $0.tick >= loop }.count, "Nothing slips before the loop start")
        // Every group on a boundary (song start, part start) only moves later.
        for (before, after) in Self.pairs(compiled, performed) where before.tick == 0 || before.tick == loop { #expect(after.tick >= before.tick) }
        var cache = MusicCompilationCache()
        // 73: the loudness is then shaped by `PhraseDynamics` (timing is untouched by it).
        let shaped = PhraseDynamics.apply(performed, project: project)
        #expect(cache.performedNotes(project, loopStart: loop) == shaped, "performedNotes is PlaybackFeel and PhraseDynamics over Compiler.notes")
        #expect(cache.performedNotes(project, loopStart: loop) == shaped)
        #expect(cache.compileCount == 1, "The performed notes are kept with the compilation")
    }

    @Test func notesPlayedBetweenTheStepsAreLeftAlone() throws {
        let project = try Self.band(feel: .loose)
        let compiled = Compiler.notes(project), performed = PlaybackFeel.apply(compiled, project: project)
        let melody = project.tracks.count - 1
        let played = compiled.filter { $0.track == melody && $0.pitch == 76 }
        #expect(!played.isEmpty)
        #expect(played.allSatisfy { note in performed.contains(note) }, "A played note keeps its tick and velocity")
    }

    @Test func aPartOnTheGridStaysOnTheGrid() throws {
        var project = try Self.band(feel: .natural)
        project.sections[1].backing?.feel = FeelLevel.none
        let compiled = Compiler.notes(project), performed = PlaybackFeel.apply(compiled, project: project)
        let start = project.sections[1].start
        #expect(Self.canonical(compiled.filter { $0.tick >= start }) == Self.canonical(performed.filter { $0.tick >= start }))
        #expect(Self.canonical(performed.filter { $0.tick < start }) != Self.canonical(compiled.filter { $0.tick < start }))
    }

    static func canonical(_ notes: [CompiledNote]) -> [[Int]] {
        notes.map { [$0.tick, $0.pitch, $0.track, $0.pad, $0.velocity, $0.duration, $0.instrument] }.sorted { $0.lexicographicallyPrecedes($1) }
    }

    @Test func theSnareLeansBackAndChordsRollUpwards() throws {
        let project = try Self.band(feel: .natural)
        let compiled = Compiler.notes(project), performed = PlaybackFeel.apply(compiled, project: project)
        let pairs = Self.pairs(compiled, performed)
        let snares = pairs.filter { $0.0.pad == 1 }
        #expect(!snares.isEmpty && snares.allSatisfy { $0.1.tick > $0.0.tick })
        // Block chords (C and G on track 0): later notes for higher pitches, the top voice louder.
        for start in Set(compiled.filter { $0.track == 0 }.map(\.tick)) {
            let pitches = Set(compiled.filter { $0.track == 0 && $0.tick == start }.map(\.pitch))
            let chord = performed.filter { $0.track == 0 && pitches.contains($0.pitch) && abs($0.tick - start) < 60 }.sorted { $0.pitch < $1.pitch }
            guard chord.count >= 2 else { continue }
            #expect(zip(chord, chord.dropFirst()).allSatisfy { $0.tick <= $1.tick }, "Rolled from the bottom up")
            #expect(chord.last!.tick > chord.first!.tick)
        }
        let hats = pairs.filter { $0.0.pad == 2 }
        let onBeat = hats.filter { ($0.0.tick / 240) % 4 == 0 }.map { Double($0.1.velocity) }
        let between = hats.filter { ($0.0.tick / 240) % 4 != 0 }.map { Double($0.1.velocity) }
        #expect(onBeat.reduce(0, +) / Double(onBeat.count) > between.reduce(0, +) / Double(between.count) + 4, "Hats breathe: softer between the beats")
    }

    @Test func anExportWithAFeelIsTheSameEveryTimeAndDiffersFromTheGrid() async throws {
        let project = try Self.band(feel: .natural)
        let range = project.sections[1].start..<project.length
        let first = try await GoldenAudio.render(project, range: range, name: "feel")
        let again = try await GoldenAudio.render(project, range: range, name: "feel")
        #expect(first.sha256 == again.sha256, "Seeded: the same WAV every time")
        var grid = project
        grid.feel = nil
        let plain = try await GoldenAudio.render(grid, range: range, name: "grid")
        #expect(plain.sha256 != first.sha256, "The feel is heard in the export")
        #expect(plain.frames == first.frames, "The feel does not change the length")
    }

    @Test func aFragmentExportHearsTheSameFeelAsLivePlayback() throws {
        let project = try Self.band(feel: .loose)
        let range = project.sections[1].start..<project.length
        var cache = MusicCompilationCache()
        let live = cache.performedNotes(project, loopStart: range.lowerBound)
        let fragment = PlaybackFeel.performed(project, range: range)
        struct Hit: Hashable { var tick: Int; var pitch: Int; var velocity: Int; var track: Int }
        let heardLive = Set(live.filter { range.contains($0.tick) }.map { Hit(tick: $0.tick, pitch: $0.pitch, velocity: $0.velocity, track: $0.track) })
        let heardExport = Set(fragment.map { Hit(tick: $0.tick + range.lowerBound, pitch: $0.pitch, velocity: $0.velocity, track: $0.track) })
        #expect(heardLive == heardExport, "Live only: \(heardLive.subtracting(heardExport)); export only: \(heardExport.subtracting(heardLive))")
        #expect(fragment.allSatisfy { $0.tick >= 0 && $0.tick + $0.duration <= range.count })
        // Rebasing the notes first and seeding from `origin` decides the same feel.
        let rebased = PhraseDynamics.apply(PlaybackFeel.apply(Compiler.notes(project, range: range), project: project, origin: range.lowerBound, end: range.upperBound), project: project, origin: range.lowerBound)
        #expect(Set(rebased.map { Hit(tick: $0.tick + range.lowerBound, pitch: $0.pitch, velocity: $0.velocity, track: $0.track) }) == heardExport)
        // The whole song exported plays what live playback from the top plays.
        #expect(PlaybackFeel.performed(project, range: 0..<project.length) == cache.performedNotes(project))
        #expect(PlaybackFeel.performed(Project.demo(), range: 0..<barTicks) == Compiler.notes(Project.demo(), range: 0..<barTicks), "A classic song compiles as before")
    }
}
