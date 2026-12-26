import Foundation
import Testing
@testable import MusicDomain

/// 68 · Claude's guitar comps like a studio guitarist: real GuitarSet cells (NYU MARL, CC BY 4.0) on the
/// part's chords instead of block chords on a grid.
@Suite struct Build68GuitarPhrasesTests {
    static let library: GuitarPhrases.Library = {
        let url = SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/Phrases/guitar.json")
        return (try? GuitarPhrases.decode(Data(contentsOf: url))) ?? .empty
    }()

    static func plan(chords instrument: String, key: String, mode: String, verse: [(String, Int)], chorus: [(String, Int)],
                     texture: String = "strum", rhythm: String = "none") throws -> BackingPlan {
        func list(_ steps: [(String, Int)]) -> String { steps.map { #"{"symbol": "\#($0.0)", "beats": \#($0.1)}"# }.joined(separator: ", ") }
        let json = #"""
        {"title": "Test", "tempo": 120, "key": {"root": "\#(key)", "mode": "\#(mode)"}, "explanation": "",
         "instruments": {"chords": "\#(instrument)", "bass": "", "melody": "", "drums": ""},
         "sections": [
           {"name": "Verse", "bars": 4, "chords": [\#(list(verse))], "rhythm": "\#(rhythm)", "bass": "held", "texture": "\#(texture)", "energy": "normal"},
           {"name": "Chorus", "bars": 4, "chords": [\#(list(chorus))], "rhythm": "\#(rhythm)", "bass": "held", "texture": "\#(texture)", "energy": "dense"}
         ]}
        """#
        return try JSONDecoder().decode(BackingPlan.self, from: Data(json.utf8))
    }

    struct Case: Sendable {
        let words: String, instrument: String, key: String, mode: String, verse: [(String, Int)], chorus: [(String, Int)]
    }
    static let cases: [Case] = [
        Case(words: "bossa nova", instrument: "nylon-guitar-v2", key: "D", mode: "major",
             verse: [("Dmaj7", 4), ("Em7", 2), ("A7", 2)], chorus: [("Bm7", 4), ("E9", 4)]),
        Case(words: "cool jazz ballad", instrument: "archtop-guitar", key: "Bb", mode: "major",
             verse: [("Cm7", 4), ("F7", 4), ("Bbmaj7", 4), ("Ebmaj7", 4)], chorus: [("Am7b5", 4), ("D7", 4), ("Gm", 8)]),
        Case(words: "classic rock", instrument: "electric-overdrive", key: "E", mode: "major",
             verse: [("E", 4), ("A", 4), ("B", 4), ("A", 4)], chorus: [("C#m", 4), ("A", 4), ("E", 4), ("B7", 4)]),
        Case(words: "funk", instrument: "electric-clean", key: "A", mode: "minor",
             verse: [("Am7", 8), ("D9", 8)], chorus: [("Fmaj7", 4), ("E7#9", 4)]),
    ]

    static func perform(_ c: Case, project: Project = .demo(), library: GuitarPhrases.Library = library) throws -> ClaudeBacking.Result {
        let plan = try Self.plan(chords: c.instrument, key: c.key, mode: c.mode, verse: c.verse, chorus: c.chorus)
        let brief = BackingBrief(style: c.words, keepKeyAndTempo: false, form: .free)
        return try GuitarPhrases.$current.withValue(library) { try ClaudeBacking.candidate(plan, brief: brief, project: project) }
    }

    static func comp(_ project: Project) -> Int? { project.tracks.firstIndex { $0.role == .melody && $0.name == GuitarPhrases.trackName } }

    /// The comping notes of a part, ticks from the part's start.
    static func notes(_ project: Project, track: Int, section: Section) -> [NoteEvent] {
        project.tracks[track].clips.filter { $0.start == section.start }.flatMap { clip in
            (project.patterns.first { $0.id == clip.patternID }?.notes ?? []).filter { $0.tick < clip.length }
        }
    }

    @Test func theLibraryLoadsAndEveryCellIsValid() throws {
        let library = Self.library
        #expect(library.cells.count > 2000, "\(library.cells.count) cells")
        #expect(Set(library.cells.map(\.style)) == ["Rock", "SS", "BN", "Jazz", "Funk"])
        #expect(library.license == "CC-BY-4.0" && library.source.contains("GuitarSet"))
        for (index, cell) in library.cells.enumerated() {
            #expect((0..<12).contains(cell.root) && (1...8).contains(cell.beats) && (0..<6).contains(cell.player), "cell \(index)")
            #expect(cell.quality == "5" || Quality(rawValue: cell.quality) != nil, "cell \(index): \(cell.quality)")
            #expect(cell.notes.count >= 3 && cell.notes.allSatisfy { $0.count == 5 }, "cell \(index)")
            for note in cell.notes {
                #expect(note[0] >= -ppq / 8 && note[0] < cell.length && note[1] > 0 && note[0] + note[1] <= cell.length, "cell \(index): \(note)")
                #expect((0..<6).contains(note[3]) && (1...127).contains(note[4]) && (0...127).contains(36 + cell.root + note[2]), "cell \(index): \(note)")
            }
        }
        for phrase in library.phrases {
            #expect(phrase.cells.allSatisfy { library.cells[$0].player == phrase.player && library.cells[$0].style == phrase.style })
        }
        let shipped = try Data(contentsOf: SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/Phrases/guitar.json"))
        #expect(shipped.count <= 2_200_000)
        let license = try String(contentsOf: SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/Phrases/LICENSE-GuitarSet.txt"), encoding: .utf8)
        #expect(license.contains("CC BY 4.0") && license.contains("Q. Xi, R. Bittner, J. Pauwels, X. Ye, J. P. Bello"))
        let notice = try String(contentsOf: SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/Acknowledgements/GuitarSet-NOTICE.txt"), encoding: .utf8)
        #expect(notice == license, "The app's third-party notices carry the same attribution")
    }

    @Test func realPlayersAreNotOnTheSixteenthGrid() {
        let onsets = Self.library.cells.flatMap { $0.notes.map { $0[0] } }
        let onGrid = onsets.filter { $0 % (ppq / 4) == 0 }.count
        #expect(Double(onGrid) < 0.2 * Double(onsets.count), "\(onGrid) of \(onsets.count) on the grid")
    }

    @Test(arguments: [0, 1, 2, 3]) func aGuitarSongCompsWithChordTonesInEveryPart(_ number: Int) throws {
        let c = Self.cases[number]
        let result = try Self.perform(c)
        let project = result.project
        try project.validate()
        let track = try #require(Self.comp(project), "\(c.words): no comping track")
        let harmony = project.tracks[0]
        // 80: a distorted guitar's riff plays the recorded power chords.
        #expect(project.tracks[track].studioSound == harmony.studioSound
                || (DistortedGuitar.sounds.contains(harmony.studioSound ?? "") && DistortedGuitar.riffSounds.contains(project.tracks[track].studioSound ?? "")))
        let entry = try #require(InstrumentCatalog.entry(project.tracks[track].studioSound))
        #expect(entry.family == .guitar)
        var parts = 0
        for section in project.sections {
            let chords = Arrangement.harmony(project, section: section)
            guard !chords.isEmpty else { continue }
            parts += 1
            #expect(section.backing?.restingTracks?.contains(harmony.id) == true, "\(c.words) \(section.name): the chord track rests")
            let notes = Self.notes(project, track: track, section: section)
            #expect(notes.count >= 8, "\(c.words) \(section.name): \(notes.count) notes")
            for event in chords {
                let inside = notes.filter { $0.tick >= event.tick && $0.tick < event.tick + event.duration }
                #expect(!inside.isEmpty, "\(c.words) \(section.name): nothing on \(event.chord.symbol)")
            }
            func tones(at tick: Int) -> Set<Int> {
                guard let event = chords.last(where: { $0.tick <= tick }) else { return [] }
                return Set(event.chord.effectiveIntervals.map { (event.chord.root + $0) % 12 } + (event.chord.slashBass.map { [$0] } ?? []))
            }
            for note in notes {
                let pc = note.pitch % 12
                // A strum that lands a hair before the change belongs to the next chord.
                #expect(tones(at: note.tick).contains(pc) || tones(at: note.tick + ppq / 8).contains(pc),
                        "\(c.words) \(section.name): \(note.name) at \(note.tick)")
                #expect(entry.range.contains(note.pitch), "\(c.words): \(note.name) outside \(entry.range)")
            }
            // At most six strings sound at once.
            var edges = notes.flatMap { [($0.tick, 1), ($0.tick + $0.duration, -1)] }
            edges.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
            var sounding = 0, most = 0
            for edge in edges { sounding += edge.1; most = max(most, sounding) }
            #expect(most <= 6, "\(c.words) \(section.name): \(most) at once")
            // Played, not quantized. 73: except a distorted guitar, whose power chords and chugs sit on the
            // grid and take the feel at playback (`DistortedGuitar`).
            if !DistortedGuitar.riffSounds.contains(entry.id) { #expect(notes.contains { $0.tick % (ppq / 4) != 0 }, "\(c.words) \(section.name)") }
        }
        #expect(parts == 2)
    }

    @Test func onePlayerPerPartAndTheSameSeedPlaysTheSameTake() throws {
        let c = Self.cases[0]
        let bare = try Self.perform(c, library: .empty).project
        #expect(Self.comp(bare) == nil, "Without the library nothing changes")
        func take(_ seed: UInt64) -> (played: [GuitarPhrases.Played], notes: [[Int]]) {
            var project = bare
            let played = GuitarPhrases.$current.withValue(Self.library) { GuitarPhrases.perform(&project, style: c.words, seed: seed) }
            let track = Self.comp(project)
            let notes = project.sections.flatMap { section in
                track.map { Self.notes(project, track: $0, section: section).map { [section.start + $0.tick, $0.duration, $0.pitch, $0.velocity] } } ?? []
            }
            return (played, notes)
        }
        let first = take(7), again = take(7)
        #expect(first.played.count == 2)
        for part in first.played {
            #expect(part.style == "BN")
            #expect(part.cells.allSatisfy { Self.library.cells[$0].player == part.player && Self.library.cells[$0].style == "BN" })
        }
        #expect(first.played.map(\.cells) == again.played.map(\.cells) && first.notes == again.notes)
        let other = (1...6).map { take(UInt64($0) &* 1_000_003) }
        #expect(other.contains { $0.notes != first.notes }, "Other seeds play other takes")
    }

    @Test func aPianoKeepsItsOwnPath() throws {
        // 84: the words name the piano; an answer's own everyday piano gives way to the guitar a bossa nova stands on.
        let c = Case(words: "bossa nova with a piano", instrument: "piano-v2", key: "D", mode: "major", verse: [("Dmaj7", 4), ("Em7", 4)], chorus: [("Bm7", 8)])
        let result = try Self.perform(c)
        #expect(Self.comp(result.project) == nil)
        let harmony = result.project.tracks[0].id
        #expect(result.project.sections.allSatisfy { !($0.backing?.restingTracks ?? []).contains(harmony) })
    }

    /// 73: GuitarSet plays no metal, so a distorted guitar plays power chords and chugs (`DistortedGuitar`) instead of
    /// the strum of full chords, which turned to mud through the overdrive.
    @Test func aStyleGuitarSetDoesNotPlayGetsPowerChordsNotAStrum() throws {
        let c = Case(words: "metal", instrument: "electric-overdrive", key: "E", mode: "minor", verse: [("E5", 4), ("G5", 4)], chorus: [("C5", 8)])
        #expect(GuitarPhrases.style(words: "heavy metal") == nil && GuitarPhrases.style(words: "trap") == nil)
        let project = try Self.perform(c).project
        let track = try #require(Self.comp(project), "The riff plays on its own track")
        for section in project.sections {
            let notes = Self.notes(project, track: track, section: section)
            #expect(!notes.isEmpty)
            for (_, hit) in Dictionary(grouping: notes, by: \.tick) {
                let low = hit.map(\.pitch).min() ?? 0
                #expect(Set(hit.map { ($0.pitch - low) % 12 }).isSubset(of: [0, 7]), "Power chords only: \(hit.map(\.pitch))")
            }
        }
    }

    @Test func lockedTracksAreLeftAlone() throws {
        let c = Self.cases[2]
        var project = Project.demo()
        project.tracks[0].studioSound = "electric-clean"
        project.tracks[0].locked = true
        let result = try Self.perform(c, project: project)
        #expect(Self.comp(result.project) == nil)
        let harmony = result.project.tracks[0]
        #expect(harmony.locked == true && result.project.sections.allSatisfy { !($0.backing?.restingTracks ?? []).contains(harmony.id) },
                "A locked chord track keeps playing")
        // A comping track the musician locked keeps what it plays.
        var bare = try Self.perform(c, library: .empty).project
        try bare.addMelody(name: GuitarPhrases.trackName)
        let index = try #require(Self.comp(bare))
        bare.tracks[index].locked = true
        let kept = bare
        let played = GuitarPhrases.$current.withValue(Self.library) { GuitarPhrases.perform(&bare, style: c.words, seed: 1) }
        #expect(played.isEmpty && bare == kept)
    }

    @Test func styleWordsMapToGuitarSetStyles() {
        #expect(GuitarPhrases.style(words: "рок") == "Rock")
        #expect(GuitarPhrases.style(words: "indie pop") == "Rock")
        #expect(GuitarPhrases.style(words: "folk ballad") == "SS")
        #expect(GuitarPhrases.style(words: "samba") == "BN")
        #expect(GuitarPhrases.style(words: "neo-soul") == "Jazz")
        #expect(GuitarPhrases.style(words: "London jazz") == "Jazz")
        #expect(GuitarPhrases.style(words: "disco") == "Funk")
        #expect(GuitarPhrases.style(words: "lo-fi house") == nil)
    }
}
