import Foundation
import Testing
@testable import MusicDomain

/// 73 · Phrase dynamics: the loudness of drums, keys, bass and melody gets a shape (the metre, a four-bar arc, a slow
/// breath, a swell into the next part) on the audio paths only, without moving or dropping a note.
struct Build73DynamicsTests {
    static func note(_ tick: Int, track: Int, pitch: Int = 60, pad: Int = -1, velocity: Int = 90) -> CompiledNote {
        CompiledNote(tick: tick, duration: 240, pitch: pitch, velocity: velocity, track: track, pad: pad)
    }

    static let step = barTicks / 16

    @Test func aSongOnTheGridKeepsEveryVelocity() throws {
        for feel in [nil, FeelLevel.none] {
            let project = try PlaybackFeelTests.band(feel: feel)
            let compiled = Compiler.notes(project)
            #expect(PhraseDynamics.apply(compiled, project: project) == compiled)
            #expect(!PhraseDynamics.applies(to: project))
        }
    }

    @Test func nothingMovesOrDisappears() throws {
        for level in [FeelLevel.light, .natural, .loose] {
            let project = try PlaybackFeelTests.band(feel: level)
            let compiled = Compiler.notes(project)
            let shaped = PhraseDynamics.apply(compiled, project: project)
            #expect(shaped.count == compiled.count)
            for (before, after) in zip(compiled, shaped) {
                #expect(before.tick == after.tick && before.duration == after.duration && before.pitch == after.pitch && before.pad == after.pad)
                #expect((1...127).contains(after.velocity))
            }
        }
    }

    @Test func theSameSongIsShapedTheSameWayEveryTime() throws {
        let project = try PlaybackFeelTests.band(feel: .natural)
        let compiled = Compiler.notes(project)
        #expect(PhraseDynamics.apply(compiled, project: project) == PhraseDynamics.apply(compiled, project: project))
        #expect(PhraseDynamics.apply(compiled, project: project) != compiled, "Natural shapes something")
    }

    @Test func theBackbeatLeansInAndTheGhostNoteWhispers() throws {
        let project = try PlaybackFeelTests.band(feel: .natural)
        let drums = 1
        let kick = Self.note(0, track: drums, pad: 0)
        let backbeat = Self.note(4 * Self.step, track: drums, pad: 1)
        let ghost = Self.note(6 * Self.step, track: drums, pad: 1)
        let shaped = PhraseDynamics.apply([kick, backbeat, ghost], project: project)
        #expect(shaped[0].velocity > 90, "The kick on the downbeat leans in: \(shaped[0].velocity)")
        #expect(shaped[1].velocity > 90, "The backbeat leans in: \(shaped[1].velocity)")
        #expect(shaped[2].velocity < 70, "A snare off the backbeat is a ghost note: \(shaped[2].velocity)")
        #expect(shaped[1].velocity - shaped[2].velocity > 30)
    }

    @Test func hatsFollowTheBeat() throws {
        let project = try PlaybackFeelTests.band(feel: .natural)
        let hats = (0..<4).map { Self.note($0 * Self.step, track: 1, pad: 2, velocity: 80) }
        let shaped = PhraseDynamics.apply(hats, project: project)
        #expect(shaped[0].velocity > shaped[2].velocity, "The beat is louder than the off-beat eighth")
        #expect(shaped[2].velocity > shaped[1].velocity, "The off-beat eighth is louder than the odd sixteenth")
        #expect(shaped[0].velocity - shaped[1].velocity >= 8)
    }

    @Test func keysAndBassFollowTheBeatToo() throws {
        let project = try PlaybackFeelTests.band(feel: .natural)
        let keys = [Self.note(0, track: 0), Self.note(8 * Self.step, track: 0), Self.note(3 * Self.step, track: 0)]
        let shaped = PhraseDynamics.apply(keys, project: project)
        #expect(shaped[0].velocity > shaped[2].velocity + 6, "The downbeat is louder than an odd sixteenth")
        #expect(shaped[1].velocity > shaped[2].velocity)
        let bass = [Self.note(0, track: 2, pitch: 36), Self.note(5 * Self.step, track: 2, pitch: 36)]
        let low = PhraseDynamics.apply(bass, project: project)
        #expect(low[0].velocity > low[1].velocity)
    }

    @Test func aPhraseBuildsAcrossFourBars() {
        let dice = FeelDice(base: 7)
        let part = PhraseDynamics.Part(start: 0, bars: 8, level: .natural, energy: 1, nextEnergy: nil)
        let arcs = (0..<4).map { bar in
            PhraseDynamics.shape(role: .chord, pad: -1, tick: bar * barTicks, part: part, dice: dice).phrase
        }
        #expect(arcs == arcs.sorted(), "Quiet at the start, fullest at the end: \(arcs)")
        #expect(arcs.last! > arcs.first! + 5)
        let again = PhraseDynamics.shape(role: .chord, pad: -1, tick: 4 * barTicks, part: part, dice: dice).phrase
        #expect(again == arcs[0], "The arc starts over every four bars")
    }

    @Test func theLastBarSwellsIntoALouderPartAndFallsAwayBeforeAQuieterOne() {
        let dice = FeelDice(base: 9)
        func edge(next: Int?, energy: Int = 1, slot: Int) -> Double {
            let part = PhraseDynamics.Part(start: 0, bars: 4, level: .natural, energy: energy, nextEnergy: next)
            return PhraseDynamics.shape(role: .chord, pad: -1, tick: 3 * barTicks + slot * Self.step, part: part, dice: dice).edge
        }
        #expect(edge(next: 2, slot: 0) < edge(next: 2, slot: 14), "A swell that grows through the bar")
        #expect(edge(next: 2, slot: 14) > 5)
        #expect(edge(next: 0, slot: 14) < -4, "A fall before a quieter part")
        #expect(edge(next: nil, slot: 14) == 0, "The last part has no next one")
        let early = PhraseDynamics.Part(start: 0, bars: 4, level: .natural, energy: 1, nextEnergy: 2)
        #expect(PhraseDynamics.shape(role: .chord, pad: -1, tick: barTicks, part: early, dice: dice).edge == 0, "Only the last bar swells")
    }

    @Test func aCrashOnTheFirstBeatOfAPartLandsHard() {
        let dice = FeelDice(base: 3)
        let part = PhraseDynamics.Part(start: 4 * barTicks, bars: 4, level: .natural, energy: 1, nextEnergy: nil)
        let first = PhraseDynamics.shape(role: .drum, pad: 9, tick: 4 * barTicks, part: part, dice: dice).metre
        let later = PhraseDynamics.shape(role: .drum, pad: 9, tick: 6 * barTicks, part: part, dice: dice).metre
        #expect(first > 6 && later == 0)
    }

    @Test func deeperFeelsShapeMoreAndNeverBeyondTheReach() throws {
        var spread: [FeelLevel: Double] = [:]
        for level in [FeelLevel.light, .natural, .loose] {
            let project = try PlaybackFeelTests.band(feel: level)
            let compiled = Compiler.notes(project)
            let shaped = PhraseDynamics.apply(compiled, project: project)
            var total = 0.0
            for (before, after) in zip(compiled, shaped) {
                let role = PlaybackFeel.role(of: before, track: project.tracks[before.track].role)
                if role == .behind { continue }
                let delta = abs(after.velocity - before.velocity)
                #expect(Double(delta) <= Double(PhraseDynamics.reach) * PhraseDynamics.depth(level) + 1, "\(level): \(delta)")
                total += Double(delta)
            }
            spread[level] = total / Double(compiled.count)
        }
        #expect(spread[.light]! < spread[.natural]! && spread[.natural]! < spread[.loose]!, "\(spread)")
    }

    @Test func everyTrackBreathesDifferently() throws {
        let project = try PlaybackFeelTests.band(feel: .natural)
        var other = project
        other.tracks[0].id = UUID()
        let keys = (0..<8).map { Self.note($0 * barTicks + 5 * Self.step, track: 0) }
        #expect(PhraseDynamics.apply(keys, project: project) != PhraseDynamics.apply(keys, project: other))
    }

    @Test func theClickTrackStaysFlat() throws {
        var project = try PlaybackFeelTests.band(feel: .natural)
        project.tracks.append(Track(role: .drums))
        project.tracks[project.tracks.count - 1].id = ClickTrack.id
        let click = project.tracks.count - 1
        let notes = (0..<4).map { Self.note($0 * 4 * Self.step, track: click, pad: 2, velocity: 100) }
        #expect(PhraseDynamics.apply(notes, project: project) == notes)
    }

    @Test func exportsAndLivePlaybackHearTheSameShape() throws {
        let project = try PlaybackFeelTests.band(feel: .loose)
        let exported = PlaybackFeel.performed(project, range: 0..<project.length)
        var cache = MusicCompilationCache()
        let live = cache.performedNotes(project)
        #expect(exported == live, "One path for every output")
        let feelOnly = PlaybackFeel.apply(Compiler.notes(project), project: project, end: project.length)
        #expect(exported.map(\.velocity) != feelOnly.map(\.velocity), "The shape is on top of the feel")
    }
    // MARK: The line of a melody

    @Test func aMelodyPhraseSwellsAndFallsAndLeansOnLongNotesAndLeaps() throws {
        let project = try PlaybackFeelTests.band(feel: .natural)
        let melody = try #require(project.tracks.firstIndex { $0.role == .melody })
        // One phrase of seven eighths, a rest of a bar, then a second phrase.
        let pitches = [72, 74, 76, 79, 77, 76, 74]
        var notes = pitches.enumerated().map { Self.note($0.offset * (ppq / 2), track: melody, pitch: $0.element, velocity: 90) }
        notes[3].duration = ppq   // a long note
        var second: [CompiledNote] = pitches.enumerated().map { Self.note(2 * barTicks + $0.offset * (ppq / 2), track: melody, pitch: $0.element, velocity: 90) }
        second[3].duration = ppq
        notes += second
        let lines = PhraseDynamics.lineShapes(notes, project: project, origin: 0)
        #expect(lines.count == 14, "Both phrases are shaped")
        let first = (0..<7).map { lines[$0] ?? 0 }
        #expect(first[3] > first[0] && first[3] > first[6], "The peak is in the middle: \(first)")
        #expect(first[6] < first[5], "The phrase ends softer: \(first)")
        #expect(first[3] - first[2] >= 3, "The long note after a leap up leans in: \(first)")
        #expect(first.allSatisfy { abs($0) <= 12 })
        // The second phrase is shaped like the first.
        let secondShape: [Double] = (7..<14).map { lines[$0] ?? 0 }
        for offset in 0..<7 {
            let difference: Double = abs(secondShape[offset] - first[offset])
            #expect(difference < 0.01, "Position \(offset): \(secondShape[offset]) against \(first[offset])")
        }
    }

    @Test func aRiffTrackIsNotPhrasedLikeAMelody() throws {
        var project = try PlaybackFeelTests.band(feel: .natural)
        try project.addMelody(name: GuitarPhrases.trackName)
        let riff = project.tracks.count - 1
        let notes = (0..<8).map { Self.note($0 * (ppq / 2), track: riff, pitch: 40 + $0 % 3 * 7, velocity: 90) }
        #expect(PhraseDynamics.lineShapes(notes, project: project, origin: 0).isEmpty)
        var named = project
        named.tracks[riff].name = "Lead guitar"
        #expect(!PhraseDynamics.lineShapes(notes, project: named, origin: 0).isEmpty, "A lead line is phrased")
    }

    @Test func aMelodyKeepsMoreRangeThanBefore() throws {
        let project = try PlaybackFeelTests.band(feel: .natural)
        let melody = try #require(project.tracks.firstIndex { $0.role == .melody })
        var notes: [CompiledNote] = []
        for position in 0..<24 {
            let tick: Int = position * (ppq / 2) + (position / 8) * ppq
            let pitch: Int = 70 + (position * 5) % 9
            notes.append(Self.note(tick, track: melody, pitch: pitch, velocity: 100))
        }
        let shaped: [Double] = PhraseDynamics.apply(notes, project: project).map { Double($0.velocity) }
        let mean: Double = shaped.reduce(0, +) / Double(shaped.count)
        var squares = 0.0
        for value in shaped { squares += (value - mean) * (value - mean) }
        let deviation: Double = (squares / Double(shaped.count)).squareRoot()
        #expect(deviation >= 4, "A melody of one velocity is shaped into a line: σ \(deviation)")
    }
}
