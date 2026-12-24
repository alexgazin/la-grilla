import Foundation
import Testing
@testable import MusicDomain

/// 84 · What a typed edit is about: "remove everything except the guitar" emptied the whole song, "remove the piano" took the guitar's chords away,
/// "make the piano quieter" added a piano, "from bar 5 to bar 8" and "for two bars" worked on the whole song, "but not the drums" worked on the drums.
@Suite struct Build84EditTargetsTests {
    /// An indie rock song: guitars on the chords, a piano, a bass and a lead.
    static func song() throws -> Project {
        var project = try Build84BandTests.song("indie rock with guitars", offline: true).project
        if !project.tracks.contains(where: { $0.studioSound == "piano-v2" }) {
            var piano = Track(role: .melody)
            piano.name = "Upper part"
            project.tracks.append(piano)
            try project.setInstrument("piano-v2", track: project.tracks.count - 1)
            var pattern = Pattern(length: project.length)
            pattern.notes = (0..<(project.length / barTicks)).map { NoteEvent(tick: $0 * barTicks, duration: ppq, pitch: 72, velocity: 80) }
            project.patterns.append(pattern)
            project.tracks[project.tracks.count - 1].clips = [Clip(patternID: pattern.id, start: 0, length: project.length)]
        }
        return project
    }

    /// Notes of a track in some bars (from 1).
    static func count(_ project: Project, _ index: Int, bars: ClosedRange<Int>? = nil) -> Int {
        Compiler.notes(project).filter { note in note.track == index && bars.map { ($0.lowerBound - 1) * barTicks ..< $0.upperBound * barTicks - 60 ~= note.tick } ?? true }.count
    }
    static func edited(_ words: String, _ song: Project) throws -> Project? {
        let plan = SongEditParser.plan(words, project: song)
        return plan.isApplicable ? try SongEditor.apply(plan, to: song) : nil
    }

    @Test(arguments: ["remove everything except the guitar", "remove everything but the guitar", "remove everything besides the guitar", "убери все кроме гитары", "убери всё, кроме гитары"])
    func everythingButOneKeepsIt(_ words: String) throws {
        let song = try Self.song(), guitar = try #require(song.tracks.firstIndex { $0.studioSound?.hasPrefix("electric") == true || $0.studioSound?.contains("guitar") == true })
        // A bass that follows the chords cannot go while they stay: then the words are refused with the reason, never half done.
        guard let after = try Self.edited(words, song) else { #expect(!SongEditParser.plan(words, project: song).problems.isEmpty); return }
        #expect(Self.count(after, guitar) > 0 && !Compiler.notes(after).contains { after.tracks[$0.track].role == .drums }, "\(words)")
    }

    @Test(arguments: ["remove all but the drums", "remove all tracks except drums", "убери все, кроме барабанов"])
    func theDrumsStayAlone(_ words: String) throws {
        let song = try Self.song(), after = try #require(try Self.edited(words, song)), drums = try #require(song.tracks.firstIndex { $0.role == .drums })
        #expect(Self.count(after, drums) == Self.count(song, drums) && Set(Compiler.notes(after).map(\.track)) == [drums], "\(words)")
    }

    @Test(arguments: ["remove the piano", "убери пианино", "delete the piano"])
    func aNamedInstrumentIsTheTrackThatPlaysIt(_ words: String) throws {
        let song = try Self.song(), after = try #require(try Self.edited(words, song))
        for index in song.tracks.indices { #expect((Self.count(after, index) == 0) == (song.tracks[index].studioSound == "piano-v2" || Self.count(song, index) == 0), "\(words): \(song.tracks[index].studioSound ?? "-")") }
    }

    /// The bass follows the guitar's chords: the guitar does not take it along without a word.
    @Test(arguments: ["remove the guitar", "убери гитару", "mute the guitar"]) func theBassDoesNotGoWithTheGuitar(_ words: String) throws {
        let plan = SongEditParser.plan(words, project: try Self.song())
        #expect(plan.problems.map(\.reason) == [.derivedBass], "\(plan.operations.count) \(plan.problems)")
    }

    /// An instrument nobody plays is said to be missing; no other track pays for it.
    @Test(arguments: ["remove the accordion", "убери аккордеон", "remove everything except the accordion"]) func anInstrumentNobodyPlaysIsMissing(_ words: String) throws {
        let plan = SongEditParser.plan(words, project: try Self.song())
        #expect(!plan.isApplicable && plan.problems.map(\.reason) == [.missing], "\(plan.problems)")
    }

    @Test(arguments: ["make the piano quieter", "сделай пианино тише", "guitar louder", "гитару долой", "remove the guitar solo"]) func anEditAddsNoInstrument(_ words: String) throws {
        let song = try Self.song()
        if case .ready(let after, _, _, _) = BarEditPlanner.local(words, project: song, bars: 0...3) {
            #expect(after.tracks.count <= song.tracks.count && after.tracks.map(\.studioSound).filter { $0 == "piano-v2" }.count == 1, "\(words): \(after.tracks.map { $0.studioSound ?? "-" })")
        }
    }

    @Test(arguments: ["replace the piano with a violin", "замени пианино на скрипку", "a violin instead of the piano", "скрипка вместо пианино"]) func aReplacementTakesTheTrack(_ words: String) throws {
        let song = try Self.song(), at = try #require(song.tracks.firstIndex { $0.studioSound == "piano-v2" })
        guard case .ready(let after, _, _, _) = BarEditPlanner.local(words, project: song, bars: 0...3) else { return }
        #expect(after.tracks.count == song.tracks.count && after.tracks[at].studioSound.map { ["violins", "violin-solo"].contains($0) } == true, "\(words): \(after.tracks.map { $0.studioSound ?? "-" })")
    }

    @Test(arguments: [("from bar 5 to bar 8 mute the drums", 5...8), ("такты с 5 по 8 без барабанов", 5...8), ("bars 5 to 8 without drums", 5...8), ("с 5 по 8 такт убери барабаны", 5...8)])
    func aRangeOfBarsIsRead(_ words: String, _ bars: ClosedRange<Int>) throws {
        let song = try Self.song(), after = try #require(try Self.edited(words, song), "\(SongEditParser.plan(words, project: song).problems)"), drums = try #require(song.tracks.firstIndex { $0.role == .drums })
        // The fill of bar 4 lands its cymbal on the first beat of bar 5.
        #expect(Self.count(after, drums, bars: bars) <= 1 && Self.count(song, drums, bars: bars) > 8, "\(words)")
        #expect(Self.count(after, drums, bars: 9...16) == Self.count(song, drums, bars: 9...16), "\(words)")
        #expect(SongEditParser.barSpan("bars 5 and 8") == nil && SongEditParser.barSpan("add 3 to 4 notes") == nil)
    }

    /// Two bars somewhere are no whole song.
    @Test(arguments: ["mute the drums for two bars", "заглуши барабаны на два такта"]) func aLengthWithoutAPlaceIsNoEditHere(_ words: String) throws {
        #expect(!SongEditParser.plan(words, project: try Self.song()).isApplicable)
    }

    @Test(arguments: ["don't touch the drums, remove the chords in the intro", "не трогай барабаны, убери аккорды во вступлении"]) func whatIsLeftAloneStays(_ words: String) throws {
        let song = try Self.song(), after = try #require(try Self.edited(words, song), "\(SongEditParser.plan(words, project: song).problems)"), drums = try #require(song.tracks.firstIndex { $0.role == .drums })
        #expect(Self.count(after, drums) == Self.count(song, drums) && Compiler.notes(after).count < Compiler.notes(song).count)
    }

    /// "Delete everything and write a waltz" is a new song; what this iPhone reads of it would leave an empty one.
    @Test(arguments: ["delete everything and write a waltz", "удали всё и напиши вальс"]) func aNewStartEmptiesNothing(_ words: String) throws {
        let song = try Self.song()
        #expect(!SongEditParser.plan(words, project: song).isApplicable)
        #expect(AssistantRoute.route(words, project: song, selectedSectionID: nil) == .composer)
    }

    /// A bass that follows the chords is not left out of the answer in silence.
    @Test(arguments: ["убери барабаны и бас", "remove the drums and the bass"]) func theBassThatFollowsTheChordsIsSaid(_ words: String) throws {
        var song = try SongEditFixture.project(derivedBass: true)
        song.tracks.removeAll { $0.role == .melody && ($0.name ?? "").contains("Bass") }
        #expect(SongEditParser.plan(words, project: song).problems.map(\.reason) == [.derivedBass])
    }

    @Test(arguments: [("remove the crash", [9]), ("убери райд", [10]), ("remove the cymbals", [9, 10])]) func theCrashIsNotTheRide(_ words: String, _ pads: [Int]) throws {
        let edits = SongEditParser.clauses(SongEditParser.tokens(words)).map { SongEditParser.analyse($0, project: nil) }
        #expect(edits.map(\.targets) == [[.pads(pads)]], "\(words)")
    }

    // MARK: 29 · New song or edit

    @Test(arguments: [
        "make a mix of jazz and hip-hop", "сделай микс джаза и хип-хопа", "can you do something in the style of Manu Delago", "compose 16 bars of ambient", "make some kind of waltz", "make a bit of blues", "start over, make a drum and bass track",
        "начни заново, сделай драм-н-бейс", "start again with a reggae track", "play a blues in G", "сыграй вальс", "try a bossa nova", "make a song with louder choruses", "make a slower song for sleeping", "clear the song and write a ballad", "another song, but reggae",
    ]) func aNewSongInOtherWords(_ words: String) throws { #expect(AssistantRoute.route(words, project: try Self.song(), selectedSectionID: nil) == .composer) }

    @Test(arguments: [
        "start over", "начни заново", "начни песню с баса", "start the song with the bass", "свинг 60% на барабаны", "swing 60% on the drums", "new track for violin", "a bit of swing in the hats", "немного свинга в хэты",
        "make a mix of the drums and bass", "make the song about school faster", "make a longer song", "play the chorus twice", "убери все, кроме пианино", "remove everything but the piano",
    ]) func anEditInOtherWords(_ words: String) throws { #expect(AssistantRoute.route(words, project: try Self.song(), selectedSectionID: nil) != .composer) }

    // MARK: 23 · The Track Builder

    /// The draft of a description, and what it misses of its expectations (`Build84PlainWordsTests`).
    @Test(arguments: [
        "reggae || d:yes b:yes t:60-95", "регги || d:yes b:yes t:60-95", "фанк || d:yes b:yes t:90-125", "trap || d:yes b:yes t:130-150", "drum and bass || d:yes b:yes t:160-180", "techno || d:yes b:yes t:120-140 four", "блюз || d:yes b:yes t:60-130",
        "bossa nova || w:nylon d:yes b:yes", "country || w:guitar|banjo d:yes", "synthwave || w:synth d:yes b:yes t:80-120", "рок-песня с гитарами || w:guitar d:yes b:yes", "панк || w:guitar d:yes t:150-190", "рок в темпе 90 || t:90 d:yes",
        "chords: Am F C G, piano || w:piano", "a song about my old house, acoustic guitar || w:acguitar n:synth", "not house, jazz with piano || w:piano d:yes", "handpan and flute || w:hang w:flute d:no n:synth", "a warehouse at night, techno || d:yes four",
        "Cm house 124 || k:Cm t:124 four", "a-moll, piano || k:Am w:piano n:synth", "Чистый грув || d:yes b:yes n:keys n:guitar", "pure groove, 95 BPM || d:yes b:yes t:95 n:keys", "only drums and bass, 100 bpm || d:yes b:yes t:100 n:keys",
    ]) func theTrackBuilderReadsTheComposersStyles(_ line: String) throws {
        let cut = try #require(line.range(of: " || ")), words = String(line[..<cut.lowerBound]), wants = String(line[cut.upperBound...])
        for seed in [UInt32(1), 4, 6] {
            var brief = TrackBrief(); brief.seed = seed
            let draft = try PreparedTrackDraft.arrangedProject(brief: brief.suggesting(words), name: "Draft", sourcePrompt: words)
            let missed = Build84PlainWordsTests.misses(wants, ClaudeBacking.Result(project: draft, changes: [], repairs: []))
            // A groove alone is the kit and the bass.
            if words.contains("грув") || words.contains("groove") || words.contains("only") { #expect(draft.tracks.filter { !$0.mute && $0.role != .drums }.count == 1, "\(words): \(draft.tracks.map { $0.studioSound ?? "-" })") }
            #expect(missed.isEmpty, "\(words), \(seed): \(missed) in \(draft.tracks.map { $0.studioSound ?? "-" }), \(Int(draft.bpm)) BPM")
        }
    }

    @Test(arguments: ["без грува", "no groove", "warehouse", "make it nicer"]) func wordsWithoutMusicAreNoIdea(_ words: String) {
        #expect(throws: TrackBriefError.self) { try TrackBrief().suggesting(words) }
    }
}
