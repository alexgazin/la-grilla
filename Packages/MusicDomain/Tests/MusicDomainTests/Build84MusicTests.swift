import Foundation
import Testing
@testable import MusicDomain

/// 84 · What a generated song plays: the drummers' beats and levels, the figures of the chords and the bass, the lead's line, the end.
/// Both languages and all eight variations of "Try again".
@Suite struct Build84MusicTests {
    /// Each song is composed once for all the tests that look at it.
    private actor Songs {
        static let shared = Songs()
        private var made: [String: Project] = [:]
        func song(_ words: String, _ variation: Int) throws -> Project {
            if let known = made["\(words)/\(variation)"] { return known }
            let project = try Build84MusicTests.song(words, variation, plan: nil)
            made["\(words)/\(variation)"] = project
            return project
        }
    }

    static func song(_ words: String, _ variation: Int = 0) async throws -> Project { try await Songs.shared.song(words, variation) }

    static func song(_ words: String, _ variation: Int, plan: BackingPlan?) throws -> Project {
        var brief = BackingBrief(style: words, keepKeyAndTempo: false, form: .free)
        brief.variation = variation
        brief.installedPacks = Set(InstrumentCatalog.all.compactMap { $0.full?.packID })
        let blank = Project(name: "Blank")
        return try DrumPhrases.$current.withValue(Build68DrumPhrasesTests.library) {
            try ClaudeBacking.candidate(plan ?? RulesBackingComposer.plan(brief, project: blank), brief: brief, project: blank).project
        }
    }

    /// The notes of a role as the song plays them, without held layers and recorded guitar phrases.
    static func notes(_ project: Project, _ role: TrackRole) -> [CompiledNote] {
        let tracks = Set(project.tracks.indices.filter { project.tracks[$0].role == role && !Texture.isBed(project.tracks[$0]) && project.tracks[$0].name != GuitarPhrases.trackName })
        return Compiler.notes(project).filter { tracks.contains($0.track) }
    }

    static func bars(_ notes: [CompiledNote]) -> [Int: [CompiledNote]] { Dictionary(grouping: notes) { ($0.tick + 120) / barTicks } }
    static func step(_ note: CompiledNote) -> Int { ((note.tick + 120) / 240) % 16 }
    static func median(_ values: [Int]) -> Int { values.isEmpty ? 0 : values.sorted()[values.count / 2] }

    // MARK: Drums

    private static func offbeatShare(_ project: Project) -> Double {
        let drums = bars(notes(project, .drums))
        let off = drums.values.filter { bar in
            let snare = Set(bar.filter { [1, 4, 5].contains($0.pad) && $0.velocity >= 60 }.map(step))
            return snare.intersection([2, 6, 10, 14]).count >= 2 && snare.isDisjoint(with: [4, 12])
        }
        return Double(off.count) / Double(max(1, drums.count))
    }

    @Test(arguments: ["piano ballad", "ballad with violin", "new age", "баллада", "эмбиент", "calm acoustic song"]) func aSlowSongKeepsASlowBeat(_ words: String) async throws {
        for variation in 0..<8 {
            // 85: the beat is its main strokes. The quiet ones between them (`DrumTouch`) came later, a musician asked for them in slow songs as well.
            let project = try await Self.song(words, variation), drums = Self.notes(project, .drums).filter { !$0.isGhost }
            guard !drums.isEmpty else { continue }
            #expect(Self.offbeatShare(project) <= 0.1, "\(words) \(variation)")
            #expect(Double(drums.count) / Double(Self.bars(drums).count) <= 16, "\(words) \(variation): \(drums.count) strokes")
        }
    }

    @Test(arguments: ["heavy metal", "метал", "grunge", "nu metal", "gospel", "госпел"]) func theSnareOfABandIsOnTheBackbeat(_ words: String) async throws {
        for variation in 0..<8 { #expect(Self.offbeatShare(try await Self.song(words, variation)) <= 0.1, "\(words) \(variation)") }
    }

    @Test func theDrummersAreLevelAndInTime() {
        let library = Build68DrumPhrasesTests.library
        var far: [String] = []
        for phrase in library.phrases where phrase.style != "jazz" {
            let kick = phrase.hits.filter { $0.pad == 0 }.map(\.velocity), snare = phrase.hits.filter { $0.pad == 1 && $0.velocity >= 60 }.map(\.velocity)
            guard kick.count > 4, snare.count > 4, Self.median(snare) - Self.median(kick) > 16 else { continue }
            far.append("\(phrase.id): kick \(Self.median(kick)), snare \(Self.median(snare))")
            #expect(Self.median(snare) - Self.median(kick) < 35, "\(phrase.id)")
        }
        // A few phrases have snare rolls around the 60 that counts as a stroke.
        #expect(far.count <= 5, "\(far)")
        for (drummer, phrases) in Dictionary(grouping: library.phrases.filter { $0.kind == .beat }, by: { "\($0.style):\($0.drummer)" }) {
            let hits = phrases.flatMap(\.hits)
            #expect(Double(hits.filter { $0.velocity >= 127 }.count) <= 0.06 * Double(hits.count), "\(drummer) is cut off at 127")
        }
        var doubled: [String] = []
        for phrase in library.phrases {
            let tick = 60_000 / Double(phrase.bpm) / Double(ppq)
            for (_, hits) in Dictionary(grouping: phrase.hits, by: \.pad) {
                let sorted = hits.sorted { $0.tick < $1.tick }
                for (first, second) in zip(sorted, sorted.dropFirst()) where Double(second.tick - first.tick) * tick < 17 { doubled.append("\(phrase.id) pad \(first.pad)") }
            }
        }
        #expect(doubled.isEmpty, "\(doubled.count): \(doubled.prefix(5))")
    }

    @Test(arguments: ["epic film music", "музыка для фильма", "horror soundtrack", "sad cinematic piano"]) func filmMusicHasNoHats(_ words: String) async throws {
        for variation in 0..<8 {
            let project = try await Self.song(words, variation)
            // A cymbal may swell into the climax; the beats themselves have none.
            let drums = Set(project.tracks.filter { $0.role == .drums }.flatMap(\.clips).map(\.patternID))
            #expect(!project.patterns.contains { drums.contains($0.id) && $0.drums.contains { [2, 3].contains($0.pad) } }, "\(words) \(variation)")
            #expect(project.sections.allSatisfy { FilmBeats.ids.contains($0.backing?.rhythm ?? "film-pulse") || $0.backing?.rhythm == "none" }, "\(words): \(project.sections.compactMap { $0.backing?.rhythm })")
        }
        #expect(FilmBeats.turn(MusicStyleProfile.resolve(words: "epic trap"), words: "epic trap", variation: 0) == nil)
    }

    // MARK: The chords and the bass

    /// The commonest bar of the first verse, in sixteenths.
    private static func rhythm(_ project: Project, _ role: TrackRole) -> [Int]? {
        guard let verse = project.sections.first(where: { StyleForms.letter($0.name) == "v" }) ?? project.sections.dropFirst().first else { return nil }
        let bars = bars(notes(project, role).filter { $0.tick >= verse.start && $0.tick < verse.start + verse.length && $0.velocity > 40 }).values.map { Set($0.map(step)).sorted() }
        return Dictionary(grouping: bars) { $0 }.max { $0.value.count == $1.value.count ? $0.key.count < $1.key.count : $0.value.count < $1.value.count }?.key
    }

    @Test(arguments: ["pop song", "рок-баллада", "funk", "bossa nova", "регги", "waltz", "house", "шансон", "reggaeton", "gospel"]) func tryAgainPlaysOtherFigures(_ words: String) async throws {
        var songs: [Project] = []
        for variation in 0..<8 { songs.append(try await Self.song(words, variation)) }
        #expect(Set(songs.compactMap { Self.rhythm($0, .bass) }).count >= 3, "\(words): \(songs.map { Self.rhythm($0, .bass) ?? [] })")
        if songs[0].tracks.contains(where: { $0.role == .harmony && $0.name != GuitarPhrases.trackName }), !songs[0].tracks.contains(where: { $0.name == GuitarPhrases.trackName }) {
            #expect(Set(songs.compactMap { Self.rhythm($0, .harmony) }).count >= 4, "\(words): \(songs.map { Self.rhythm($0, .harmony) ?? [] })")
        }
    }

    @Test(arguments: ["neoclassical piano", "waltz", "lullaby", "шансон", "happy ukulele song", "christmas song", "reggae", "ska", "pop song"]) func noChordOnEverySixteenth(_ words: String) async throws {
        for variation in 0..<8 {
            for (bar, notes) in Self.bars(Self.notes(try await Self.song(words, variation), .harmony)) {
                let full = Dictionary(grouping: notes, by: Self.step).values.filter { Set($0.map(\.pitch)).count >= 3 }.count
                #expect(full < 12, "\(words) \(variation), bar \(bar): \(full) full chords")
            }
        }
    }

    @Test(arguments: ["funk", "«Чистый грув»", "фанк"]) func funkPlaysTheOne(_ words: String) async throws {
        for variation in [0, 4] {
            let project = try await Self.song(words, variation), chorus = try #require(project.sections.first { $0.backing?.texture == .offbeat })
            let bars = Self.bars(Self.notes(project, .harmony).filter { $0.tick >= chorus.start && $0.tick < chorus.start + chorus.length })
            #expect(!bars.isEmpty && bars.values.allSatisfy { $0.contains { Self.step($0) == 0 } }, "\(words) \(variation)")
            #expect(chorus.backing?.manner == .comping)
        }
    }

    @Test func eachStyleHasItsHand() async throws {
        for words in ["bossa nova", "босса-нова", "samba", "самба"] {
            for variation in 0..<4 {
                let project = try await Self.song(words, variation), bass = Self.notes(project, .bass)
                let dotted = Self.bars(bass).values.filter { bar in bar.contains { [6, 14].contains(Self.step($0)) } && !bar.contains { [4, 12].contains(Self.step($0)) } }
                #expect(dotted.count * 2 > Self.bars(bass).count, "\(words) \(variation)")
            }
        }
        for words in ["reggae", "регги"] {
            let chords = Self.notes(try await Self.song(words), .harmony), onTwoAndFour = chords.filter { [4, 5, 6, 12, 13, 14].contains(Self.step($0)) }
            #expect(onTwoAndFour.count * 10 > chords.count * 7, "\(words)")
        }
        #expect(BackingManner.of("ska", family: .reggae, genre: nil) == nil && BackingManner.of("disco", family: .funk, genre: .funk) == nil)
    }

    @Test(arguments: ["blues", "блюз", "swing jazz", "джаз с трубой", "jazz trio"]) func theBandSwingsWithItsDrummer(_ words: String) async throws {
        for variation in 0..<4 {
            let project = try await Self.song(words, variation)
            func offbeat(_ notes: [CompiledNote]) -> Double? {
                let places = notes.map { Double($0.tick % ppq) / Double(ppq) }.filter { $0 > 0.4 && $0 < 0.75 }.sorted()
                return places.count < 20 ? nil : places[places.count / 2]
            }
            guard let drums = offbeat(Self.notes(project, .drums).filter { [2, 3, 10].contains($0.pad) }), let band = offbeat(Self.notes(project, .harmony) + Self.notes(project, .bass) + Self.notes(project, .melody)) else { continue }
            #expect(abs(drums - band) < 0.09, "\(words) \(variation): drums \(drums), band \(band)")
        }
        #expect(BackingRender.swung(ppq / 2, ratio: 2.0 / 3) == ppq * 2 / 3 && BackingRender.swung(ppq, ratio: 0.66) == ppq && BackingRender.swung(ppq / 4, ratio: 2.0 / 3) == ppq / 3)
    }

    @Test func aWalkingBassStepsIntoTheNextChord() async throws {
        for words in ["jazz trio", "swing jazz", "big band"] {
            let project = try await Self.song(words), bass = Self.notes(project, .bass).sorted { $0.tick < $1.tick }
            var steps = 0, leaps = 0
            for (last, first) in zip(bass, bass.dropFirst()) where Self.step(first) == 0 && Self.step(last) >= 12 && last.velocity > 40 && project.sections.contains(where: { $0.start <= last.tick && last.tick < $0.start + $0.length && $0.backing?.bass == .walking }) {
                let distance = abs(first.pitch - last.pitch)
                if (1...2).contains(distance) { steps += 1 } else if first.pitch != last.pitch { leaps += 1 }
            }
            #expect(steps > 3 * leaps, "\(words): \(steps) steps, \(leaps) leaps")
        }
    }

    @Test func chordsStayOnTheirInstrument() {
        #expect(BackingRender.fitted([40, 52, 59, 64], reach: 57...74, root: 4, hasBass: true).allSatisfy { (57...74).contains($0) })
        // The third below C3 goes up; the root an octave and a semitone above the seventh stays out.
        #expect(BackingRender.fitted([36, 40, 55, 60], reach: 28...96, root: 0, hasBass: true) == [36, 52, 55, 60])
        #expect(BackingRender.fitted([47, 52, 55, 60], reach: 28...96, root: 0, hasBass: true).contains(60) == false)
    }

    // MARK: The lead

    /// Low, bowed and backing lines stay inside what is recorded, and keys that strum have no thirds in the mud.
    @Test(arguments: ["soul", "блюз", "blues", "ballad with violin", "рок-баллада", "lullaby"]) func everyNoteIsOneTheInstrumentHas(_ words: String) async throws {
        for variation in 0..<8 {
            let project = try await Self.song(words, variation), notes = Compiler.notes(project)
            for (index, track) in project.tracks.enumerated() where track.role != .drums {
                guard let entry = InstrumentCatalog.entry(track.studioSound), !entry.isKit else { continue }
                let line = notes.filter { $0.track == index }, outside = line.filter { !entry.range.contains($0.pitch) }
                #expect(outside.isEmpty, "\(words) \(variation): \(entry.id) \(Set(outside.map(\.pitch)))")
                guard track.role == .harmony, PartArticulation.kind(of: track) != .strum else { continue }
                let muddy = Dictionary(grouping: line.filter { $0.duration >= ppq / 2 }) { $0.tick / 60 }.values.filter { chord in
                    let pitches = Set(chord.map(\.pitch)).sorted()
                    return zip(pitches, pitches.dropFirst()).contains { $0 < 48 && $1 - $0 <= 4 }
                }
                #expect(muddy.count == 0, "\(words) \(variation): \(entry.id) \(muddy.count) thirds below C3, \(muddy.first?.map(\.pitch).sorted() ?? [])")
            }
        }
    }

    @Test(arguments: ["soul with saxophone", "соул с саксофоном", "джаз с трубой", "ballad with violin", "rock ballad", "pop song with a flute"]) func theLeadIsAMelody(_ words: String) async throws {
        for variation in 0..<8 {
            let project = try await Self.song(words, variation)
            guard let track = InstrumentTargets.melodies(project).first(where: { !Texture.isBed(project.tracks[$0]) && project.tracks[$0].name != GuitarPhrases.trackName }) else { continue }
            let line = Compiler.notes(project).filter { $0.track == track }.sorted { $0.tick < $1.tick }
            guard line.count > 20 else { continue }
            let lengths = Set(line.map { $0.duration / (ppq / 2) }), family = InstrumentCatalog.entry(project.tracks[track].studioSound)?.family
            #expect(lengths.count >= 3, "\(words) \(variation): lengths \(lengths)")
            let rests = zip(line, line.dropFirst()).filter { $1.tick - ($0.tick + $0.duration) >= ppq * 9 / 10 }.count
            #expect(rests * 6 >= Set(line.map { $0.tick / barTicks }).count, "\(words) \(variation): \(rests) rests")
            if [.brass, .woodwinds, .strings].contains(family), !Texture.isSection(InstrumentCatalog.entry(project.tracks[track].studioSound)) {
                #expect(Dictionary(grouping: line, by: \.tick).values.allSatisfy { $0.count == 1 }, "\(words) \(variation): \(project.tracks[track].studioSound ?? "") plays a chord")
            }
            if let entry = InstrumentCatalog.entry(project.tracks[track].studioSound) { #expect(line.allSatisfy { entry.range.contains($0.pitch) }, "\(words): \(entry.id)") }
        }
    }

    @Test func aPartThatReturnsPlaysItsTheme() throws {
        var project = Project(name: "Song")
        project.sections = [("Verse", 8), ("Chorus", 8), ("Verse", 8), ("Chorus", 8)].enumerated().map { Section(name: $1.0, start: $0 * 8 * barTicks, length: $1.1 * barTicks) }
        for section in project.sections { try BackingEditor.writeChords([.init(try Chord.parse("Am"), beats: 4), .init(try Chord.parse("F"), beats: 4), .init(try Chord.parse("C"), beats: 4), .init(try Chord.parse("G"), beats: 4)], sectionID: section.id, fill: true, in: &project) }
        try project.addMelody()
        let track = project.tracks.count - 1
        MelodyWriting.fillSilent(track, in: &project)
        let line = MelodyWriting.notes(project, track: track, bars: 0...31)
        func part(_ bar: Int, _ count: Int = 8) -> [[Int]] { line.filter { $0.tick >= bar * barTicks && $0.tick < (bar + count) * barTicks }.map { [$0.tick - bar * barTicks, $0.duration, $0.pitch] } }
        #expect(part(0) == part(16) && part(8) == part(24) && part(0) != part(8))
        #expect(part(0, 1).map { [$0[0], $0[1]] } == part(2, 1).map { [$0[0], $0[1]] }, "the motif comes back")
        let chords = MelodyWriting.chords(project, bars: 0...31)
        for note in line where note.tick % (barTicks / 2) == 0 {
            let chord = try #require(chords.last { $0.tick <= note.tick })
            #expect(chord.chord.notes.contains { ($0 - note.pitch) % 12 == 0 }, "tick \(note.tick)")
        }
    }

    @Test func aMelodyClaudeWroteIsPlayed() throws {
        for words in ["pop song", "поп-песня", "хаус", "heavy metal", "drum and bass"] {
            var brief = BackingBrief(style: words, keepKeyAndTempo: false, form: .free)
            brief.variation = 1
            var plan = RulesBackingComposer.plan(brief, project: Project(name: "Blank"))
            plan.instruments = nil
            let name = try #require(plan.sections.first { StyleForms.letter($0.name) == "c" }?.name ?? plan.sections.dropFirst().first?.name)
            plan.hook = HookPlan(track: "lead", bars: 2, notes: "E4:0:1 G4:1:1 A4:2:2 G4:4:1 E4:5:1 D4:6:2", parts: [name])
            let project = try Self.song(words, 1, plan: plan)
            #expect(!Self.notes(project, .melody).isEmpty, "\(words)")
        }
        // The musician named the trio: its piano plays the melody, no saxophone joins.
        for words in ["piano trio: felt piano, double bass and drums", "трио: пианино, контрабас и барабаны", "jazz trio, no brushes", "джазовое трио"] {
            var brief = BackingBrief(style: words, keepKeyAndTempo: false, form: .free)
            brief.variation = 1
            var plan = RulesBackingComposer.plan(brief, project: Project(name: "Blank"))
            plan.instruments = nil
            plan.hook = HookPlan(track: "lead", bars: 2, notes: "E4:0:1 G4:1:1 A4:2:2 G4:4:1 E4:5:1 D4:6:2", parts: plan.sections.map(\.name))
            let project = try Self.song(words, 1, plan: plan), melody = project.tracks.filter { $0.role == .melody }
            #expect(!melody.isEmpty && melody.allSatisfy { InstrumentCatalog.entry($0.studioSound)?.family == .keys }, "\(words): \(melody.map { $0.studioSound ?? "-" })")
        }
    }

    // MARK: The song

    @Test func everyFormHasAnEnd() async throws {
        for family in StyleHarmony.Family.allCases {
            for template in StyleForms.templates(family, sub: nil) {
                #expect(template.parts.last?.kind == .outro, "\(template.id)")
                #expect(template.parts.reduce(0) { $0 + $1.bars } <= 64, "\(template.id)")
            }
        }
        for words in ["rock song", "drum and bass", "поп-песня", "swing jazz", "фанк"] {
            for variation in 0..<8 {
                let project = try await Self.song(words, variation), bar = project.length - barTicks
                let late = (Self.notes(project, .drums) + Self.notes(project, .bass) + Self.notes(project, .harmony)).filter { $0.tick >= bar + ppq }
                #expect(late.isEmpty, "\(words) \(variation): \(late.count) notes after the last chord")
                #expect(Self.notes(project, .harmony).contains { $0.tick <= bar + 120 && $0.tick + $0.duration >= project.length - ppq } || (project.sections.last?.backing?.restingTracks ?? []).isEmpty == false, "\(words) \(variation)")
            }
        }
    }

    @Test(arguments: [("waltz", 84...110), ("вальс", 84...110), ("шансон", 90...115), ("народная песня", 84...116), ("танцевальная музыка", 118...128), ("neoclassical piano", 66...84),
                      ("happy ukulele song", 92...120), ("«Чистый грув»", 96...112), ("christmas song", 92...124), ("two guitars in the desert", 84...110)]) func everyVariationHasItsTempo(_ words: String, _ range: ClosedRange<Int>) throws {
        let tempi = (0..<8).map { variation in
            var brief = BackingBrief(style: words, keepKeyAndTempo: false, form: .free)
            brief.variation = variation
            return RulesBackingComposer.plan(brief, project: Project(name: "Blank")).tempo
        }
        #expect(Set(tempi).count >= 4 && tempi.allSatisfy(range.contains), "\(words): \(tempi)")
    }

    @Test func aFirstSongIsNotAlwaysInC() async throws {
        var roots: Set<Int> = []
        for words in ["pop song", "рок-баллада", "funk", "bossa nova", "house"] { roots.insert(try await Self.song(words).keyRoot) }
        #expect(roots.count >= 3, "\(roots)")
        #expect(try await Self.song("a pop song in G major", 3).keyRoot == 7)
    }

    /// Songs saved before play what they played.
    @Test func anOlderSongKeepsItsFigures() throws {
        for texture in ChordTexture.allCases { for energy in SectionEnergy.allCases { #expect(BackingRender.figure(texture, energy, seed: 0) == BackingRender.figure(texture, energy)) } }
        #expect(BackingVariety.variant(nil) == nil && BackingVariety.variant(77) == nil && BackingVariety.variant(BackingVariety.value(words: "pop", variation: 3, part: "Chorus")) != nil)
        let data = Data(#"{"texture":"pulse","energy":"dense","variety":12}"#.utf8), old = try JSONDecoder().decode(SectionBacking.self, from: data)
        #expect(old.manner == nil && old.swing == nil && old.closes == nil)
    }
}
