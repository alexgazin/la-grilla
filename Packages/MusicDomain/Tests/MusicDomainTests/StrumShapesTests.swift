import Foundation
import Testing
@testable import MusicDomain

/// 58 · Р2: the strum texture under a feel or a strum hand plays guitar shapes, timed in
/// milliseconds: down strokes across six strings, up strokes across the top three or four.
struct StrumShapesTests {
    /// One bar of E major on the strum texture (an open six-string shape) at a tempo.
    static func strum(_ chord: Chord = Chord(root: 4), bpm: Double, feel: FeelLevel? = .natural, hand: StrumHand? = nil) throws -> Project {
        var project = Project(name: "Strum", bars: 1)
        project.bpm = bpm
        try BackingEditor.writeChords([.init(chord, beats: 4)], sectionID: project.sections[0].id, fill: true, in: &project)
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .strum; $0.strumHand = hand }
        project.feel = feel
        return project
    }

    static func chordNotes(_ project: Project) -> [CompiledNote] { Compiler.notes(project).filter { $0.track == 0 } }

    /// The notes of the stroke starting on a sixteenth step.
    static func stroke(_ notes: [CompiledNote], step: Int) -> [CompiledNote] {
        notes.filter { $0.tick >= step * 240 && $0.tick < step * 240 + 120 }.sorted { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick }
    }

    @Test func aDownStrokeTakes20To45MillisecondsAcrossSixStrings() throws {
        for bpm in [70.0, 90, 120] {
            for hand in StrumHand.allCases {
                let notes = Self.chordNotes(try Self.strum(bpm: bpm, hand: hand))
                let down = Self.stroke(notes, step: 0)
                #expect(down.count == 6, "E major is a six-string shape")
                let ms = Double(down.last!.tick - down.first!.tick) / PlaybackFeel.ticks(perMillisecond: bpm)
                #expect((19.5...45.5).contains(ms), "\(hand) at \(bpm) BPM: \(ms) ms")
                #expect(abs(ms - Double(hand.milliseconds)) <= 1, "\(hand) at \(bpm) BPM: \(ms) ms")
            }
        }
        // Without a hand, a feel strums with the normal hand.
        let natural = Self.stroke(Self.chordNotes(try Self.strum(bpm: 90)), step: 0)
        #expect(abs(Double(natural.last!.tick - natural.first!.tick) / PlaybackFeel.ticks(perMillisecond: 90) - 32) <= 1)
    }

    @Test func downGoesLowToHighAndUpTakesOnlyTheTopStrings() throws {
        let notes = Self.chordNotes(try Self.strum(bpm: 96, hand: .lazy))
        let down = Self.stroke(notes, step: 0)
        #expect(zip(down, down.dropFirst()).allSatisfy { $0.tick <= $1.tick && $0.pitch < $1.pitch }, "Low E first")
        #expect(down.map(\.pitch) == [40, 47, 52, 56, 59, 64], "E major open: E2 B2 E3 G♯3 B3 E4")
        for step in [6, 10, 14] {
            let up = notes.filter { $0.tick >= step * 240 && $0.tick < step * 240 + 120 }.sorted { $0.tick < $1.tick }
            #expect((3...4).contains(up.count), "Up strokes cross three or four strings: \(up.count)")
            #expect(zip(up, up.dropFirst()).allSatisfy { $0.pitch > $1.pitch }, "High e first")
            #expect(up.allSatisfy { $0.pitch >= 52 }, "Only the top strings")
        }
        // A stroke rings until the next one.
        let next = notes.filter { $0.tick >= 4 * 240 }.map(\.tick).min() ?? barTicks
        #expect(down.allSatisfy { $0.tick + $0.duration == next })
    }

    @Test func theHandSpreadsVelocityUnderAFeelAndIsFlatOnTheGrid() throws {
        let song = try Self.strum(bpm: 100, feel: .loose)
        let lively = Self.chordNotes(song)
        let values = lively.map { Double($0.velocity) }
        let mean = values.reduce(0, +) / Double(values.count)
        let sigma = (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot()
        #expect(sigma >= 2, "σ = \(sigma)")
        #expect(Self.chordNotes(song) == lively, "Seeded, the same every time")
        let accented = Self.stroke(lively, step: 0).map(\.velocity)
        #expect(accented.allSatisfy { Double($0) >= 94 * 0.92 * 0.85 - 1 && Double($0) <= 94 * 1.15 + 1 }, "Within ±15 % of the accented stroke's profile: \(accented)")
        // A hand without a feel: timed strum, flat velocity in each stroke.
        let grid = Self.chordNotes(try Self.strum(bpm: 100, feel: nil, hand: .lazy))
        let down = Self.stroke(grid, step: 0)
        #expect(Set(down.map(\.velocity)).count == 1)
        #expect(abs(Double(down.last!.tick - down.first!.tick) / PlaybackFeel.ticks(perMillisecond: 100) - 45) <= 1)
    }

    @Test func onTheGridTheStrumIsTheBuild57One() throws {
        let classic = try Self.strum(bpm: 100, feel: nil, hand: nil)
        let notes = Self.chordNotes(classic)
        let down = Self.stroke(notes, step: 0)
        #expect(down.map(\.pitch) == Chord(root: 4).notes, "Piano notes, as in 57")
        #expect(zip(down, down.dropFirst()).allSatisfy { $1.tick - $0.tick == 18 }, "18 ticks a note, as in 57")
        var handBack = try Self.strum(bpm: 100, feel: nil, hand: .tight)
        try BackingEditor.update([handBack.sections[0].id], in: &handBack) { $0.strumHand = nil }
        #expect(Self.chordNotes(handBack) == notes, "Clearing the hand brings the 57 strum back")
        // A part on the grid inside a song with a feel keeps the 57 strum too.
        var own = try Self.strum(bpm: 100, feel: .natural)
        try BackingEditor.update([own.sections[0].id], in: &own) { $0.feel = FeelLevel.none }
        #expect(Self.chordNotes(own) == notes)
    }

    @Test func everyRootAndShapeFitsOnSixStrings() {
        let families: [Quality] = [.major, .minor, .seventh, .maj7, .m7, .sus2, .sus4, .add9]
        for root in 0..<12 {
            for quality in families {
                let chord = Chord(root: root, quality: quality)
                guard let shape = GuitarShapes.shape(for: chord) else { Issue.record("No shape for \(chord.symbol)"); continue }
                #expect(shape.frets.count == 6, "One fret per string")
                let pitches = shape.pitches
                #expect(pitches.count <= 6 && pitches.count >= 4, "\(chord.symbol): \(shape.frets)")
                #expect(Set(shape.strings.map(\.string)).count == pitches.count, "At most one note per string")
                let classes = Set(pitches.map { $0 % 12 })
                #expect(classes.contains(root), "\(chord.symbol) has its root")
                let third: Set<Int> = quality == .sus2 ? [2] : quality == .sus4 ? [5] : [3, 4]
                #expect(!classes.isDisjoint(with: Set(third.map { ($0 + root) % 12 })), "\(chord.symbol) has its third or suspension: \(shape.frets)")
                #expect(classes.isSubset(of: Set(chord.notes.map { $0 % 12 })), "\(chord.symbol): only chord tones")
                #expect((40...64).contains(pitches.first ?? 0), "\(chord.symbol): the bass between E2 and E4")
                #expect(pitches.first.map { $0 % 12 } == root, "\(chord.symbol): the root in the bass")
                let fretted = shape.frets.compactMap { $0 }.filter { $0 > 0 }
                #expect((fretted.max() ?? 0) - (fretted.min() ?? 0) <= 4, "\(chord.symbol): a playable stretch")
            }
        }
        // Every other quality either has a playable shape of chord tones or keeps its notes.
        for root in 0..<12 {
            for quality in Quality.allCases {
                let chord = Chord(root: root, quality: quality)
                guard let shape = GuitarShapes.shape(for: chord) else { continue }
                #expect(shape.pitches.count <= 6 && Set(shape.strings.map(\.string)).count == shape.pitches.count)
                #expect(Set(shape.pitches.map { $0 % 12 }).isSubset(of: Set(chord.notes.map { $0 % 12 })), "\(chord.symbol)")
                #expect(shape.pitches.contains { $0 % 12 == root }, "\(chord.symbol) keeps its root")
            }
        }
    }

    @Test func aSlashChordTakesItsBassWhenPlayableAndOwnVoicingsStay() {
        let slash = Chord(root: 0, slashBass: 4)
        #expect(GuitarShapes.pitches(for: slash)?.first.map { $0 % 12 } == 4, "C/E with E in the bass")
        var voiced = Chord(root: 0)
        voiced.voicedNotes = [48, 55, 64, 67]
        let style = BackingRender.PartFeel(BackingFeel(song: .natural, bpm: 100, dice: FeelDice(base: 1)), backing: SectionBacking(texture: .strum), texture: .strum, chord: voiced)
        #expect(style.strum?.strings == [48, 55, 64, 67], "The musician's own voicing is strummed as written")
    }
}
