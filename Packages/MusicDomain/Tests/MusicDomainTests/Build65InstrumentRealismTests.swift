import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 65 · Instrument realism (engineer T): the per-track kernel realism (`InstrumentRealism`), the
/// player's articulation (`PartArticulation`), slurs, velocity tone and swells. Older songs keep
/// their sound; a stereo pack plays in stereo on every track (the fix).
struct Build65InstrumentRealismTests {
    static func note(_ tick: Int, _ duration: Int, _ pitch: Int, track: Int, velocity: Int = 90) -> CompiledNote {
        CompiledNote(tick: tick, duration: duration, pitch: pitch, velocity: velocity, track: track)
    }

    /// The demo's four chords (a bar each) with `sound` on its chord track.
    static func chords(_ sound: String, realism: Bool = true) -> Project {
        var project = Project.demo()
        project.tracks[0].studioSound = sound
        project.tracks[0].instrumentRealism = realism ? true : nil
        return project
    }

    static func withTrack(_ role: TrackRole, sound: String, realism: Bool = true) throws -> (Project, Int) {
        var project = Project.demo()
        if role == .melody { try project.addMelody(name: "Line") } else {
            var track = Track(role: role)
            let pattern = Pattern(length: project.length)
            project.patterns.append(pattern)
            track.clips = [Clip(patternID: pattern.id, start: 0, length: project.length)]
            project.tracks.append(track)
        }
        let index = project.tracks.count - 1
        project.tracks[index].studioSound = sound
        project.tracks[index].instrumentRealism = realism ? true : nil
        return (project, index)
    }

    // MARK: Kernel realism

    @Test func olderSongsSendNothingButAStereoPackPlaysInStereo() throws {
        #expect(Project.demo().kernelRealism().isEmpty, "a classic song sends count 0")
        // A song saved before 65 with a mono-only instrument: nothing.
        let mono = Self.chords("archtop-guitar", realism: false)
        #expect(InstrumentCatalog.entry("archtop-guitar")?.full?.stereo == false)
        #expect(mono.kernelRealism().isEmpty)
        // The same song with the concert grand: its stereo pack plays in stereo (the fix), nothing else.
        let project = Self.chords("grand-steinway", realism: false)
        let grand = project.kernelRealism()
        #expect(grand.count == project.tracks.count)
        #expect(grand[0].width == 1 && grand[0].keySpread == 0 && grand[0].ensemble == 0 && grand[0].borrow == 0 && grand[0].damp == 0)
        #expect(grand.dropFirst().allSatisfy(InstrumentRealism.isNeutral))
    }

    @Test func realismTracksSpreadBorrowAndDamp() throws {
        let piano = InstrumentRealism.kernelValue(for: Self.chords("grand-steinway").tracks[0])
        #expect(piano.width == 1 && piano.keySpread > 0 && piano.borrow == 2 && piano.damp == 0)
        let guitar = InstrumentRealism.kernelValue(for: Self.chords("electric-clean").tracks[0])
        #expect(guitar.width == 0, "a mono pack has no recorded side")
        #expect(guitar.damp > 0 && guitar.borrow == 3 && guitar.ensemble > 0)
        let section = InstrumentRealism.kernelValue(for: Self.chords("strings-ensemble").tracks[0])
        #expect(section.keySpread < 0, "a section seen from the hall: high voices left")
        #expect(section.ensemble >= 0.4)
        let (bassProject, bass) = try Self.withTrack(.bass, sound: "bass-finger")
        let bassValue = InstrumentRealism.kernelValue(for: bassProject.tracks[bass])
        #expect(bassValue.damp > 0 && bassValue.keySpread == 0)
        // Every catalog instrument stays inside the kernel's ranges.
        for entry in InstrumentCatalog.all {
            let profile = InstrumentRealism.profile(of: entry)
            #expect((-1...1).contains(profile.keySpread) && (0...1).contains(profile.ensemble) && (0...4).contains(profile.borrow) && (0...2).contains(profile.damp), "\(entry.id)")
            if entry.isKit { #expect(profile == InstrumentRealism.Profile()) }
        }
    }

    @Test func theKernelTakesEverySongsRealism() throws {
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        for id in InstrumentCatalog.all.filter({ !$0.isKit }).map(\.id) {
            let project = Self.chords(id)
            #expect(project.applyExpression(to: kernel), "\(id)")
        }
        #expect(Project.demo().applyExpression(to: kernel), "count 0 clears it")
    }

    @Test func anInstrumentTheMusicianPicksPlaysWithRealism() throws {
        var project = Project.demo()
        try project.setInstrument("grand-steinway", track: 0)
        #expect(project.tracks[0].instrumentRealism == nil, "a default or a generator's pick saves no new key")
        try project.setInstrument("grand-steinway", track: 0, chosen: true)
        #expect(project.tracks[0].instrumentRealism == (Build59Launch.current.genreInstruments ? true : nil))
        let encoded = try JSONEncoder().encode(Project.demo())
        #expect(!String(decoding: encoded, as: UTF8.self).contains("instrumentRealism"), "absent in a song that never set it")
    }

    // MARK: Velocity tone, slurs

    @Test func fewVelocityLayersDarkenSoftNotesMore() throws {
        let level = FeelLevel.none
        let oneLayer = Self.chords("harpsichord")
        #expect(TrackFeel.kernelValue(for: oneLayer.tracks[0], level: level, seedOrigin: 0).velocityTone == 0.85)
        #expect(TrackFeel.kernelValue(for: Self.chords("harpsichord", realism: false).tracks[0], level: level, seedOrigin: 0).velocityTone == 0.5)
        #expect(TrackFeel.kernelValue(for: Self.chords("upright-piano").tracks[0], level: level, seedOrigin: 0).velocityTone == 0.7)
        #expect(TrackFeel.kernelValue(for: Self.chords("grand-steinway").tracks[0], level: level, seedOrigin: 0).velocityTone == 0.5)
    }

    @Test func windAndBrassLinesSlur() throws {
        let (flute, index) = try Self.withTrack(.melody, sound: "concert-flute")
        let slurred = InstrumentExpression.kernelValue(for: flute.tracks[index])
        #expect(slurred.mono == 1 && slurred.legatoSeconds == InstrumentExpression.realismLegatoSeconds && slurred.attackSkipSeconds > 0)
        let (old, oldIndex) = try Self.withTrack(.melody, sound: "concert-flute", realism: false)
        #expect(InstrumentExpression.kernelValue(for: old.tracks[oldIndex]).mono == 0, "an older song keeps its notes")
        #expect(InstrumentExpression.kernelValue(for: Self.chords("brass-section").tracks[0]).mono == 0, "chords never go mono")
    }

    // MARK: Articulation

    @Test func aPianoHoldsThePedalUntilTheChordChanges() throws {
        let project = Self.chords("grand-steinway")
        // An arpeggio (each note until the next) and a stab with rests in the second bar.
        let arpeggio = [0, 480, 960, 1440].enumerated().map { Self.note($0.element, 480, [60, 64, 67, 72][$0.offset], track: 0) }
        let stabs = [barTicks, barTicks + 960].map { Self.note($0, 240, 69, track: 0) }
        let played = PartArticulation.apply(arpeggio + stabs, project: project)
        for note in played where note.tick < barTicks { #expect(note.tick + note.duration == barTicks, "held to the chord change") }
        for note in played where note.tick >= barTicks { #expect(note.duration == 240, "a stab stays short") }
        // An older song keeps its notes.
        #expect(PartArticulation.apply(arpeggio + stabs, project: Self.chords("grand-steinway", realism: false)) == arpeggio + stabs)
    }

    @Test func aPianoRollsAChordChangeAndAGuitarStrumsDownAndUp() throws {
        let block = [48, 55, 60, 64].map { Self.note(0, 480, $0, track: 0) }
        let rolled = PartArticulation.apply(block, project: Self.chords("grand-steinway")).sorted { $0.pitch < $1.pitch }
        let perMs = PlaybackFeel.ticks(perMillisecond: 120)
        #expect(rolled.first?.tick == 0 && rolled.map(\.tick) == rolled.map(\.tick).sorted())
        let spread = Double(rolled.last!.tick) / perMs
        #expect((6...14.5).contains(spread), "\(spread) ms")
        let guitar = Self.chords("electric-clean")
        let offbeat = [48, 55, 60, 64].map { Self.note(480, 480, $0, track: 0) }
        let strummed = PartArticulation.apply(block + offbeat, project: guitar)
        let down = strummed.filter { $0.tick < 480 }.sorted { $0.pitch < $1.pitch }
        #expect(down.map(\.tick) == down.map(\.tick).sorted() && down.first?.tick == 0, "down: low to high")
        let downMs = Double(down.last!.tick) / perMs
        #expect((15.5...26.5).contains(downMs), "\(downMs) ms")
        let up = strummed.filter { $0.tick >= 480 }.sorted { $0.pitch < $1.pitch }
        #expect(up.last?.tick == 480 && up.first!.tick > up.last!.tick, "up: high to low")
        #expect(up.first!.velocity < up.last!.velocity, "an up stroke barely reaches the low strings")
        // The same song strums the same way every time.
        #expect(PartArticulation.apply(block + offbeat, project: guitar) == strummed)
    }

    @Test func aBassJoinsAHairsGapAndALineTonguesRepeatsAndLeaps() throws {
        let (bassProject, bass) = try Self.withTrack(.bass, sound: "bass-finger")
        let line = [Self.note(0, 450, 36, track: bass), Self.note(480, 300, 38, track: bass), Self.note(1440, 480, 40, track: bass)]
        let joined = PartArticulation.apply(line, project: bassProject)
        #expect(joined[0].duration == 480, "a hair's gap closes")
        #expect(joined[1].duration == 300, "a rest stays a rest")
        let (flute, index) = try Self.withTrack(.melody, sound: "concert-flute")
        let phrase = [Self.note(0, 480, 72, track: index), Self.note(480, 480, 74, track: index), Self.note(960, 480, 74, track: index),
                      Self.note(1440, 480, 84, track: index), Self.note(1920, 480, 83, track: index)]
        let played = PartArticulation.apply(phrase, project: flute)
        let perMs = PlaybackFeel.ticks(perMillisecond: 120)
        let window = Double(InstrumentExpression.realismLegatoSeconds) * 1000 * perMs
        #expect(played[0].duration == 480, "a step slurs")
        #expect(Double(played[1].tick + 480 - (played[1].tick + played[1].duration)) > window, "a repeated note is tongued")
        #expect(Double(1440 - (played[2].tick + played[2].duration)) > window, "a leap is tongued")
        #expect(played.allSatisfy { $0.duration >= 320 }, "a tongued note loses at most a third")
    }

    @Test func liveAndExportPlayTheSameArticulation() throws {
        var project = Self.chords("electric-clean")
        project.patterns[0].chords = project.patterns[0].chords.map { var chord = $0; chord.duration = barTicks; return chord }
        var cache = MusicCompilationCache()
        let live = cache.performedNotes(project, loopStart: 0)
        let export = PlaybackFeel.performed(project, range: 0..<project.length)
        #expect(live == export)
        #expect(live != Compiler.notes(project), "the guitar strums and lets its chords ring")
        // A change of instrument changes the articulation without a new compilation.
        project.tracks[0].studioSound = "grand-steinway"
        let piano = cache.performedNotes(project, loopStart: 0)
        #expect(piano == PlaybackFeel.performed(project, range: 0..<project.length))
        project.tracks[0].instrumentRealism = nil
        #expect(cache.performedNotes(project, loopStart: 0) == Compiler.notes(project), "an older song plays its notes")
    }

    // MARK: Swells

    @Test func longWindNotesSwell() throws {
        let made = try Self.withTrack(.melody, sound: "concert-flute")
        var flute = made.0
        let index = made.1
        let notes = [Self.note(0, 3840, 72, track: index), Self.note(3840, 240, 74, track: index)]
        let table = flute.kernelNoteCurves(notes)
        #expect(table.curves.count == 1, "only the long note swells")
        let points = table.points[Int(table.curves[0].first)..<Int(table.curves[0].first + table.curves[0].count)]
        #expect(points.first?.gainDB == -3 && points.contains { $0.gainDB > 0 } && points.allSatisfy { $0.cents == 0 })
        flute.tracks[index].instrumentRealism = nil
        #expect(flute.kernelNoteCurves(notes).curves.isEmpty, "an older song sends no curves")
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        flute.tracks[index].instrumentRealism = true
        #expect(flute.applyNoteCurves(to: kernel, notes: notes, revision: 1))
    }

    // MARK: Arranger timbres

    @Test func arrangerTimbresPlayTheirRecordings() {
        #expect(ArrangerTimbre.piano.recording == "grand-steinway")
        #expect(ArrangerTimbre.flute.recording == "concert-flute" && ArrangerTimbre.bansuri.recording == "concert-flute")
        #expect(ArrangerTimbre.gong.recording == "tex-gong")
        #expect(ArrangerTimbre.ambientPad.recording == nil)
        for timbre in [ArrangerTimbre.piano, .flute, .bansuri, .gong] {
            let entry = InstrumentCatalog.entry(timbre.recording)
            #expect(entry?.core != nil, "\(timbre): a recording in the app")
        }
    }
}
