import Foundation
import Testing
@testable import MusicDomain

/// 84 · The rules behind `Build84WhatPlaysTests`: which instruments wait (`NamedPlayers.late`), which find no track, and where a note may lie
/// (`RecordedRange`, `VoiceLeading`).
@Suite struct Build84PlayersTests {
    // MARK: Late

    @Test(arguments: [
        ("late kanun, handpan, tombak", "psaltery"), ("поздний канун, хэндпан, томбак", "psaltery"), ("хэндпан, томбак, поздний канун", "psaltery"), ("a late violin and piano", "violins"),
        ("flute and guitar, the flute enters late", "concert-flute"), ("kanun enters late", "psaltery"), ("kanun, slow, enters late in the song", "psaltery"), ("handpan, cello comes in late", "cellos"),
        ("канун ближе к концу, хэндпан, томбак", "psaltery"), ("sparse kanun near the end, handpan", "psaltery"), ("хэндпан, в конце канун", "psaltery"), ("handpan, strings in the second half", "strings-ensemble"),
        ("хэндпан, скрипка появляется во второй половине", "violins"), ("скрипка вступает поздно, пианино", "violins"), ("пианино, а под конец вступает труба", "trumpet"),
    ])
    func whatEntersLate(_ words: String, _ sound: String) {
        #expect(NamedPlayers.late(words) == [sound], "\(words): \(NamedPlayers.late(words))")
    }

    @Test(arguments: [
        "late night jazz with a saxophone", "piano for a late evening", "поздний вечер, пианино", "late 80s synth pop with a guitar", "only piano at the end, strings and drums", "в конце только пианино, скрипка и барабаны",
        "handpan and cello", "a slow ending with a piano", "piano, no late violin", "half-time groove with a guitar", "guitar solo at the end of the verse", "", "drums enter late, piano",
    ])
    func whatIsNoEntrance(_ words: String) {
        #expect(NamedPlayers.late(words).isEmpty, "\(words): \(NamedPlayers.late(words))")
    }

    // MARK: Without a track

    @Test func aSoundStandsForOneName() throws {
        func missing(_ words: String, _ sounds: [String]) -> [String] { NamedPlayers.missing(NamedPlayers.wanted(words, profile: nil), among: sounds, words: words).map(\.id) }
        #expect(missing("handpan, cello, flute", ["hang", "cellos", "bass-finger"]) == ["concert-flute"])
        #expect(missing("handpan, cello, flute", ["hang", "cellos", "concert-flute"]).isEmpty)
        // Another recording of the same kind stands for it.
        #expect(missing("guitar and flute", ["nylon-guitar-v2", "concert-flute"]).isEmpty)
        // "Metal guitar", read as a steel one, is the style's own.
        #expect(missing("metal guitar", ["electric-overdrive", "bass-vintage"]).isEmpty && missing("nu metal guitar riffs and a cello", ["electric-overdrive"]) == ["cellos"])
        #expect(missing("metal ballad with an acoustic guitar", ["electric-overdrive"]) == ["steel-guitar"])
        // What is refused, played by the musician or a drum is not missing.
        #expect(missing("piano, no flute, cello", ["piano-v2", "cellos"]).isEmpty)
        #expect(missing("piano and cello, I play the flute", ["piano-v2", "cellos"]).isEmpty)
        #expect(missing("piano, cajon", ["piano-v2"]).isEmpty)
        // Nor is what came out wrong; "instead of" alone asks for what follows.
        #expect(missing("piano and flute, вместо этого играла арфа", ["piano-v2", "concert-flute"]).isEmpty)
        #expect(missing("instead of drums, a gothic organ and a flute", ["organ-drawbar"]) == ["concert-flute"] && missing("вместо вокала скрипка и флейта", ["violins"]) == ["concert-flute"])
    }

    @Test func aSecondKindOfDrumsIsNamed() {
        #expect(HandDrums.unheard("drum kit and darbuka", kit: "kit-rock").count == 1 && HandDrums.unheard("cajon and darbuka", kit: HandDrums.kitID).count == 1)
        for (words, kit) in [("darbuka and frame drum", HandDrums.kitID), ("handpan and tombak", HandDrums.kitID), ("congas and bongos", "kit-hand-percussion"), ("rock drums", "kit-rock"), ("drums, no congas", "kit-rock")] {
            #expect(HandDrums.unheard(words, kit: kit).isEmpty, "\(words): \(HandDrums.unheard(words, kit: kit))")
        }
        // Nor what the musician plays.
        #expect(HandDrums.unheard("rock drums, I play the cajon", kit: "kit-rock").isEmpty)
    }

    /// "Drums" under a handpan are a drummer's kit; a soft beat, and a kit the words leave out, are not.
    @Test func whoNamesADrummer() {
        for words in ["handpan with drums", "handpan and drum kit", "хэндпан и ударная установка", "handpan, kick drum and snare", "хэндпан с мощными барабанами"] { #expect(SoftBeats.namesDrummer(words), "\(words)") }
        for words in ["handpan with a soft beat", "handpan, soft drums", "handpan, no kick drum", "хэндпан, без ударной установки", "хэндпан без барабанной установки", "hang drum and cello", "handpan and frame drum", "handpan, hand drums"] {
            #expect(!SoftBeats.namesDrummer(words), "\(words)")
        }
    }

    // MARK: Inside the recordings

    @Test func notesMoveByOctaves() {
        // A whole line keeps its shape.
        #expect(RecordedRange.shift([60, 64, 67], into: 67...88) == 12 && RecordedRange.shift([60, 64, 67], into: 48...72) == 0)
        #expect(RecordedRange.shift([62, 65, 69], into: 30...42) == -24 || RecordedRange.shift([62, 65, 69], into: 30...42) == -36)
        let line = [60, 64, 67, 72].enumerated().map { NoteEvent(tick: $0.offset * 960, duration: 900, pitch: $0.element, velocity: 90) }
        #expect(RecordedRange.fitted(line, into: 67...88).map(\.pitch) == [72, 76, 79, 84])
        #expect(RecordedRange.fitted(line, into: 60...72) == line)
        // Two notes that meet are one.
        let chord = [48, 60, 64].map { NoteEvent(tick: 0, duration: 960, pitch: $0, velocity: 90) }
        #expect(RecordedRange.fitted(chord, into: 60...71).map(\.pitch) == [60, 64])
    }

    /// Every instrument of the library voices the chords of a song where it was recorded; one with room keeps the register of its family.
    @Test func everyInstrumentVoicesItsChordsWhereItWasRecorded() throws {
        let chords = try ["C", "Am", "F", "G7", "Dm7", "Bb", "Em7", "Cmaj7"].map(Chord.parse)
        for entry in InstrumentCatalog.all where !entry.isKit && entry.family != .bass {
            for hasBass in [true, false] {
                let register = VoiceLeading.register(for: entry, hasBass: hasBass)
                #expect(entry.range.contains(register.lowerBound) && entry.range.contains(register.upperBound), "\(entry.id): \(register) of \(entry.range)")
                for style in ChordVoicing.allCases {
                    for voicing in VoiceLeading.voicings(chords, style: style, for: entry, hasBass: hasBass, scale: [0, 2, 4, 5, 7, 9, 11]).compactMap({ $0 }) {
                        #expect(!voicing.isEmpty && voicing.allSatisfy(register.contains), "\(entry.id) \(style): \(voicing) outside \(register)")
                    }
                }
            }
        }
        #expect(VoiceLeading.register(for: InstrumentCatalog.entry("cellos"), hasBass: true) == 45...69)
    }
}
