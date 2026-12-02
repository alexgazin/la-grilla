import Foundation
import Testing
@testable import MusicDomain

/// 58 · Р3: under a feel the keyboard textures lead their voices smoothly, chords the musician
/// shaped stay exactly as written, and broken chords, arpeggios and the ripple ring on a pedal
/// until the chord changes.
struct VoiceLeadingTests {
    static let loop = [Chord(root: 0), Chord(root: 7), Chord(root: 9, quality: .minor), Chord(root: 5)]

    static func song(_ chords: [Chord], texture: ChordTexture? = nil, feel: FeelLevel? = .natural, bass: Bool = true) throws -> Project {
        var project = Project(name: "Voices", bars: chords.count)
        if bass { project.tracks.append(Track(role: .bass)) }
        try BackingEditor.writeChords(chords.map { .init($0, beats: 4) }, sectionID: project.sections[0].id, fill: false, in: &project)
        if let texture { try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = texture } }
        project.feel = feel
        return project
    }

    /// The chord track's pitches of each bar.
    static func bars(_ project: Project) -> [[Int]] {
        let notes = Compiler.notes(project).filter { $0.track == 0 }
        return (0..<(project.length / barTicks)).map { bar in notes.filter { $0.tick / barTicks == bar }.map(\.pitch).sorted() }
    }

    @Test func cGAmFMovesAtMostTwoAndAHalfSemitonesPerVoice() throws {
        let written = VoiceLeading.movement(Self.loop.map(\.notes))
        #expect(written > 4, "As written it jumps about 4.3 semitones per voice: \(written)")
        let voiced = VoiceLeading.voicings(Self.loop).compactMap { $0 }
        #expect(voiced.count == 4)
        #expect(VoiceLeading.movement(voiced) <= 2.5, "\(voiced)")
        #expect(voiced.allSatisfy { $0.allSatisfy { (VoiceLeading.low...VoiceLeading.high).contains($0) } }, "Inside E3–G5")
        // The same through the compiler, on held chords with a bass track.
        let heard = Self.bars(try Self.song(Self.loop))
        #expect(VoiceLeading.movement(heard) <= 2.5, "\(heard)")
        #expect(Self.bars(try Self.song(Self.loop, feel: nil)) == Self.loop.map { $0.notes.sorted() }, "On the grid: the written notes")
        for texture in [ChordTexture.pad, .pulse, .offbeat] {
            let notes = Compiler.notes(try Self.song(Self.loop, texture: texture)).filter { $0.track == 0 }
            #expect(!notes.isEmpty && notes.allSatisfy { (VoiceLeading.low...VoiceLeading.high + 12).contains($0.pitch) }, "\(texture)")
        }
    }

    @Test func theLoopLeadsBackIntoItsFirstChord() throws {
        var project = Project(name: "Loop", bars: 8)
        project.tracks.append(Track(role: .bass))
        project.patterns[0].length = 4 * barTicks
        project.patterns[0].chords = Self.loop.enumerated().map { ChordEvent(tick: $0.offset * barTicks, chord: $0.element) }
        project.feel = .natural
        try project.validate()
        let bars = Self.bars(project)
        #expect(Array(bars[0..<4]) == Array(bars[4..<8]), "Every pass of the loop sounds the same")
        let voiced = VoiceLeading.voicings(Self.loop).compactMap { $0 }
        let wrap = zip(voiced[3].sorted(), voiced[0].sorted()).map { abs($0 - $1) }.reduce(0, +)
        #expect(Double(wrap) / Double(voiced[0].count) <= 2.5, "F leads back into C smoothly")
    }

    @Test func chordsTheMusicianShapedStayByteForByte() throws {
        var voiced = Chord(root: 2, quality: .minor)
        voiced.voicedNotes = [50, 57, 62, 65]
        let shaped = [Chord(root: 4, quality: .minor, inversion: 1), voiced, Chord(root: 7, slashBass: 11), { var c = Chord(root: 9); c.octave = 1; return c }()]
        let withFeel = Compiler.notes(try Self.song(shaped)).filter { $0.track == 0 }
        let without = Compiler.notes(try Self.song(shaped, feel: nil)).filter { $0.track == 0 }
        #expect(withFeel == without)
        for chord in shaped { #expect(!VoiceLeading.isFree(chord)) }
        #expect(VoiceLeading.voicings(shaped).allSatisfy { $0 == nil })
    }

    @Test func withoutABassTrackTheLeftHandPlaysTheRoot() throws {
        let bars = Self.bars(try Self.song(Self.loop, bass: false))
        for (bar, chord) in zip(bars, Self.loop) {
            let low = try #require(bar.first)
            #expect(low % 12 == chord.root && low < VoiceLeading.low, "A root under the chord: \(bar)")
        }
    }

    @Test func thePedalHoldsUntilTheChordChanges() throws {
        for texture in [ChordTexture.broken, .arpeggio, .handpan] {
            let project = try Self.song(Self.loop, texture: texture)
            let pedalled = Compiler.notes(project).filter { $0.track == 0 }
            let dry = Compiler.notes(try Self.song(Self.loop, texture: texture, feel: nil)).filter { $0.track == 0 }
            #expect(pedalled.count == dry.count, "\(texture): the pedal adds no notes")
            #expect(pedalled.allSatisfy { ($0.tick / barTicks + 1) * barTicks >= $0.tick + $0.duration }, "\(texture): nothing rings past the chord change")
            #expect(pedalled.map(\.duration).reduce(0, +) > dry.map(\.duration).reduce(0, +), "\(texture): notes ring longer")
            for tick in stride(from: 0, to: project.length, by: 60) {
                let sounding = pedalled.filter { $0.tick <= tick && tick < $0.tick + $0.duration }
                #expect(sounding.count <= VoiceLeading.pedalVoices, "\(texture): at most eight voices")
                #expect(Set(sounding.map(\.pitch)).count == sounding.count, "\(texture): a repeated pitch lifts the earlier one")
            }
        }
        // Below C3 nothing is pedalled.
        let low = [CompiledNote(tick: 0, duration: 100, pitch: 45, velocity: 90, track: 0), CompiledNote(tick: 0, duration: 100, pitch: 60, velocity: 90, track: 0)]
        let held = VoiceLeading.pedal(low, until: barTicks)
        #expect(held[0].duration == 100 && held[1].duration == barTicks)
    }
}
