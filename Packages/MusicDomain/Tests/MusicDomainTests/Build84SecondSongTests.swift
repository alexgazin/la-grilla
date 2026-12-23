import Foundation
import Testing
@testable import MusicDomain

/// 84 · The second song. A musician asks for a song in words, listens, and asks for another in the same project. Until 84 the app took
/// its own melody for the musician's: the second song kept the first one's parts, chords and length, its band and its master.
@Suite struct Build84SecondSongTests {
    static let styles = ["handpan ambient", "heavy metal like Metallica", "London jazz", "lofi hip hop", "reggaeton", "flamenco with nylon guitar",
                         "techno", "blues", "bossa nova", "rock with distorted guitar"]

    static func blank() throws -> Project {
        var project = try ProjectTemplates.make(name: "Blank", bpm: 120, root: 0, minor: false, bars: 4, template: .empty)
        SoundDefaults().apply(to: &project, genre: nil)
        return project
    }

    static func song(_ style: String, over base: Project, form: BackingBrief.Form = .free) throws -> ClaudeBacking.Result {
        var brief = BackingBrief(style: style, mood: "", keepKeyAndTempo: form != .free, form: form)
        brief.installedPacks = Set(InstrumentCatalog.all.compactMap { $0.full?.packID })
        return try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: base), brief: brief, project: base)
    }

    /// What each track plays, in order.
    static func band(_ project: Project) -> [String] {
        project.tracks.map { track in "\(track.role.rawValue) \(track.studioSound ?? (track.synth == nil ? "-" : "synth"))" }
    }

    static func melody(_ project: Project) -> Int? {
        project.tracks.indices.first { index in
            let used = Set(project.tracks[index].clips.map(\.patternID))
            return project.tracks[index].role == .melody && project.patterns.contains { used.contains($0.id) && !($0.notes ?? []).isEmpty }
        }
    }

    // MARK: Whose music it is

    @Test(arguments: styles) func whatTheAppWroteIsNotTheMusicians(_ style: String) throws {
        let project = try Self.song(style, over: Self.blank()).project
        #expect(!AppMusic.hasOwn(project))
        // The song as saved and opened again knows it too.
        let opened = try ProjectDocument.decode(JSONEncoder().encode(project))
        #expect(!AppMusic.hasOwn(opened))
    }

    @Test func oneChangedNoteMakesTheMelodyTheMusicians() throws {
        var project = try Self.song("handpan ambient", over: Self.blank()).project
        let track = try #require(Self.melody(project)), used = Set(project.tracks[track].clips.map(\.patternID))
        let pattern = try #require(project.patterns.firstIndex { used.contains($0.id) && !($0.notes ?? []).isEmpty })
        project.patterns[pattern].notes?[0].pitch += 1
        #expect(AppMusic.hasOwn(project))
        #expect(AppMusic.cleared(project) == project, "a song with the musician's own notes is left as it is")
    }

    @Test func lyricsARecordingAndAnOlderSongAreTheMusicians() throws {
        let song = try Self.song("handpan ambient", over: Self.blank()).project
        var words = song
        words.sections[0].lyrics = "My own words"
        #expect(AppMusic.hasOwn(words))
        var older = song
        older.appMusic = nil
        #expect(AppMusic.hasOwn(older), "a song from before 84 does not say who wrote it")
        var recorded = song
        _ = try AudioTrackEditing.addTrack(named: "Voice", to: &recorded)
        #expect(AppMusic.hasOwn(recorded))
        #expect(!AppMusic.hasOwn(try Self.blank()), "an empty project holds nobody's music")
    }

    @Test func aBackingUnderTheMusiciansMelodyNeverClaimsIt() throws {
        var mine = try Self.blank()
        try mine.addMelody()
        let track = mine.tracks.count - 1
        let pattern = try #require(mine.patterns.firstIndex { $0.id == mine.tracks[track].clips.first?.patternID })
        mine.patterns[pattern].notes = [NoteEvent(tick: 0, pitch: 62), NoteEvent(tick: ppq, pitch: 65)]
        #expect(AppMusic.hasOwn(mine))
        let backed = try Self.song("London jazz", over: mine, form: .keep).project
        #expect(AppMusic.hasOwn(backed), "the melody is still the musician's after a backing was written under it")
    }

    // MARK: Is the whole song the app's?

    static func pattern(_ role: TrackRole, _ project: Project) throws -> Int {
        let used = Set(try #require(project.tracks.first { $0.role == role }).clips.map(\.patternID))
        return try #require(project.patterns.firstIndex { used.contains($0.id) && (role == .drums ? !$0.drums.isEmpty : !$0.chords.isEmpty) })
    }

    @Test(arguments: ["handpan ambient with a soft beat", "heavy metal like Metallica", "London jazz"]) func aSongLeftAsItWasWrittenNeedsNoKeeping(_ style: String) throws {
        let song = try Self.song(style, over: Self.blank()).project
        #expect(AppMusic.wroteWhole(song) && AppMusic.choseKey(song) && AppMusic.choseTempo(song))
        #expect(AppMusic.wroteWhole(try ProjectDocument.decode(JSONEncoder().encode(song))), "saved and opened again too")
        #expect((song.appMusic ?? []).count <= AppMusic.limit)
        // The mix and the levels are no music.
        var mixed = song
        for index in mixed.tracks.indices { mixed.tracks[index].gain -= 3 }
        mixed.mastering = Mastering(target: .custom, customLUFS: AutoMaster.targetLUFS, glue: .medium, gainDB: 14)
        #expect(AppMusic.wroteWhole(mixed))
        // The next song asked for without words is written on an empty form, and the one after it as well.
        let second = try Self.song("techno", over: song).project
        #expect(AppMusic.wroteWhole(second) && AppMusic.choseKey(second) && AppMusic.choseTempo(second))
    }

    @Test func aChordAHitOrATempoChangedByHandIsTheMusicians() throws {
        let song = try Self.song("London jazz", over: Self.blank()).project
        var chord = song
        let harmony = try Self.pattern(.harmony, chord)
        chord.patterns[harmony].chords[0].chord = try Chord.parse("Ebmaj7")
        #expect(!AppMusic.wroteWhole(chord) && !AppMusic.hasOwn(chord), "the chords are kept, the melody is still the app's")
        var voicing = song
        voicing.patterns[harmony].chords[0].velocity = 41
        #expect(!AppMusic.wroteWhole(voicing))
        var hit = song
        let drums = try Self.pattern(.drums, hit)
        hit.patterns[drums].drums.removeLast()
        #expect(!AppMusic.wroteWhole(hit))
        var tempo = song
        tempo.bpm += 7
        #expect(AppMusic.wroteWhole(tempo) && AppMusic.choseKey(tempo) && !AppMusic.choseTempo(tempo), "a new song, at the tempo they set")
        var moved = song
        moved.keyRoot = (moved.keyRoot + 1) % 12
        #expect(!AppMusic.choseKey(moved) && AppMusic.choseTempo(moved))
        var older = song
        older.appMusic = nil
        #expect(!AppMusic.wroteWhole(older) && !AppMusic.choseKey(older) && !AppMusic.choseTempo(older))
    }

    @Test func chordsOfTheMusicianStayTheirsUnderABacking() throws {
        var mine = try Self.blank()
        #expect(!AppMusic.wroteWhole(mine), "there is nothing in it yet")
        for (bar, symbol) in ["Dm7", "G7", "Cmaj7", "A7"].enumerated() {
            try BackingEditor.setChord(Chord.parse(symbol), atBeat: bar * 4, beats: 4, sectionID: mine.sections[0].id, in: &mine)
        }
        var brief = BackingBrief(style: "London jazz", mood: "", keepKeyAndTempo: true, form: .keep, lockedSections: BackingBrief.lockingWrittenChords(mine))
        brief.installedPacks = Set(InstrumentCatalog.all.compactMap { $0.full?.packID })
        let backed = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: mine), brief: brief, project: mine).project
        #expect(!AppMusic.hasOwn(backed) && !AppMusic.wroteWhole(backed), "so the next one is written under them again")
        #expect(!AppMusic.choseKey(backed) && !AppMusic.choseTempo(backed), "and in their key and tempo")
    }

    /// The composer opened without words over a starter: a song of its own, not the starter's chords with another band.
    @Test(arguments: SongStarter.allCases) func aStarterIsTheAppsSong(_ starter: SongStarter) throws {
        var opened = try SongStarters.make(starter)
        AppMusic.record(&opened)
        #expect(AppMusic.wroteWhole(opened) && AppMusic.choseKey(opened) && AppMusic.choseTempo(opened))
        let quick = try QuickTrack.make(from: Self.blank(), genre: starter.genre, seed: 3).project
        #expect(AppMusic.wroteWhole(quick) && AppMusic.choseKey(quick) && AppMusic.choseTempo(quick))
    }

    // MARK: The second song

    @Test(arguments: styles) func theSecondSongIsWrittenAsOnANewProject(_ style: String) throws {
        let blank = try Self.blank()
        let first = try Self.song(style == "techno" ? "handpan ambient" : "techno", over: blank).project
        let second = try Self.song(style, over: first).project, alone = try Self.song(style, over: blank).project
        #expect(Self.band(second) == Self.band(alone))
        #expect(second.sections.map(\.name) == alone.sections.map(\.name) && second.length == alone.length)
        #expect(second.tracks.map(\.gain) == alone.tracks.map(\.gain), "on a new song's faders, not on the last one's")
        #expect(!AppMusic.hasOwn(second))
        #expect(second.id == first.id && second.revision == first.revision, "one edit of the open song, one Undo")
    }

    /// The first launch opens on a starter, and the first request is usually typed over it: its music is the app's own.
    @Test(arguments: SongStarter.allCases) func aSongAskedForOverAStarterIsWrittenAsOnANewProject(_ starter: SongStarter) throws {
        var opened = try SongStarters.make(starter)
        SoundDefaults().apply(to: &opened, genre: starter.genre)
        SessionPlayers.turnOn(in: &opened)
        AppMusic.record(&opened)
        for index in opened.tracks.indices { opened.tracks[index].gain = [-6.1, 1.3, 6][index] }
        opened.master = 0
        opened.mastering = Mastering(target: .custom, customLUFS: AutoMaster.targetLUFS, glue: .medium, gainDB: 14)
        opened.normalizeSchema()
        try opened.validate()
        #expect(!AppMusic.hasOwn(opened))
        // A new project in the starter's tempo and key: a style plays near the tempo it finds, and its beat and kit follow that.
        var blank = try Self.blank()
        (blank.bpm, blank.keyRoot, blank.minor) = (opened.bpm, opened.keyRoot, opened.minor)
        for style in ["handpan ambient", "heavy metal like Metallica"] {
            let second = try Self.song(style, over: opened).project, alone = try Self.song(style, over: blank).project
            #expect(Self.band(second) == Self.band(alone), "\(style)")
            #expect(second.tracks.map(\.gain) == alone.tracks.map(\.gain) && second.master == alone.master, "\(style)")
            #expect(second.sections.map(\.name) == alone.sections.map(\.name) && second.length == alone.length, "\(style)")
            #expect(AutoMaster.wants(second), "it is levelled like any new song")
        }
    }

    @Test func theSecondSongHasNoMasterOfTheFirst() throws {
        var first = try Self.song("lofi hip hop", over: Self.blank()).project
        first.mastering = Mastering(target: .custom, customLUFS: AutoMaster.targetLUFS, glue: .medium, gainDB: 14)
        first.master = 0
        first.normalizeSchema()
        let second = try Self.song("heavy metal like Metallica", over: first).project
        #expect(second.mastering == nil && second.master == -3)
        #expect(AutoMaster.wants(second), "so it is levelled like the first")
        // A master the musician chose stays.
        first.mastering?.target = .streaming; first.mastering?.customLUFS = nil
        #expect(try Self.song("heavy metal like Metallica", over: first).project.mastering?.target == .streaming)
    }

    @Test func whatTheMusicianChoseStaysInTheSecondSong() throws {
        var first = try Self.song("London jazz", over: Self.blank()).project
        first.tracks[0].studioSound = "hang"; first.tracks[0].instrumentRealism = true
        first.tracks[1].locked = true
        let kept = AppMusic.cleared(first)
        #expect(kept.tracks[0].studioSound == "hang", "a sound the musician picked")
        #expect(kept.tracks[1] == first.tracks[1], "a locked track")
        #expect(!kept.tracks.contains { $0.role == .bass }, "the app's own bass goes with its song")
        // And the finished second song: the hang plays its chords, the locked drums play on hit for hit.
        let second = try Self.song("techno", over: first).project
        #expect(second.tracks[0].studioSound == "hang" && second.tracks[1] == first.tracks[1])
        func hits(_ project: Project) -> [String] {
            Compiler.notes(project).filter { $0.track == 1 }.map { "\($0.tick) \($0.pitch) \($0.velocity)" }.sorted()
        }
        #expect(!hits(first).isEmpty && hits(second) == hits(first))
        #expect(!second.tracks.contains { track in track.role == .bass && first.tracks.contains { $0.id == track.id } }, "its bass is the style's")
    }

    @Test func claudeIsNotToldTheLastSongsBandAndParts() throws {
        let first = try Self.song("London jazz", over: Self.blank()).project
        let brief = BackingBrief(style: "heavy metal", keepKeyAndTempo: false, form: .free)
        let message = ClaudeBacking.userMessage(brief, project: first)
        let part = try #require(first.sections.first)
        #expect(!message.contains("- \(part.name):"), "\(message)")
        #expect(message.contains("Plan a form of up to"))
        let chords = try #require(first.tracks[0].studioSound)
        #expect(!message.contains(chords))
        // The musician's own song is described as before.
        var mine = first
        mine.appMusic = nil
        #expect(ClaudeBacking.userMessage(brief, project: mine).contains("- \(part.name):"))
    }

    /// Claude chose a bass that comes with a pack: another one plays until the pack is there, and then the chosen one. Neither is the
    /// musician's own choice, so the next song starts with a band of its own.
    @Test func aDownloadedInstrumentIsStillTheAppsChoice() throws {
        let plan = try Build67StandInTests.plan(bass: "bass-pick")
        let result = try ClaudeBacking.candidate(plan, brief: BackingBrief(style: "rock", keepKeyAndTempo: false, form: .free), project: Self.blank())
        let pack = try #require(result.upgrades.first { $0.wanted == "bass-pick" }?.packID)
        var song = result.project
        #expect(AppMusic.cleared(song).tracks.count == 2, "\(Self.band(song))")
        #expect(!PackUpgrade.apply(result.upgrades, playing: [pack], to: &song).isEmpty)
        #expect(Self.band(song).contains("bass bass-pick"))
        #expect(AppMusic.cleared(song).tracks.count == 2, "\(Self.band(AppMusic.cleared(song)))")
        // Another bass the musician picked afterwards stays.
        let bass = try #require(song.tracks.firstIndex { $0.role == .bass })
        song.tracks[bass].studioSound = "bass-flatwound"
        #expect(Self.band(AppMusic.cleared(song)).contains("bass bass-flatwound"))
    }

    // MARK: Long descriptions

    @Test func aLongDescriptionReachesClaudeWhole() throws {
        let start = "Slow handpan ambient with a cello. "
        let words = start + String(repeating: "a quiet pad, ", count: (MusicianWords.limit - start.count - 20) / 13) + "and no drums at the end"
        #expect(words.count > 1900 && words.count <= MusicianWords.limit)
        let project = try Self.blank()
        func text(_ content: [ClaudeContent]) -> String {
            content.compactMap { part in if case .text(let text) = part { return text }; return nil }.joined(separator: "\n")
        }
        #expect(ClaudeBacking.userMessage(BackingBrief(style: words, form: .free), project: project).contains(words))
        #expect(ClaudeBacking.userMessage(BackingBrief(mood: words, form: .free), project: project).contains(words))
        #expect(WholeSongBrief(text: words).description == words)
        #expect(text(try BarEditTask.content(.init(project: project, bars: 0...3, text: words, language: "en"))).contains(words))
        #expect(text(try MixWordsTask.content(.init(text: words, project: project, language: "en"))).contains(words))
        #expect(text(try TrackBriefTask.content(.init(text: words, language: "en"))).contains(words))
        #expect(MusicianWords.sent("  " + words + words + "  ").count == MusicianWords.limit)
    }

    // MARK: A backing around the musician's own mix

    @Test func aBackingKeepsTheFadersSomebodySet() throws {
        var first = try Self.song("rock with distorted guitar", over: Self.blank()).project
        first.mastering = Mastering(target: .custom, customLUFS: AutoMaster.targetLUFS, glue: .medium, gainDB: 14)
        for index in first.tracks.indices { first.tracks[index].gain -= 1.5 }
        first.normalizeSchema()
        let result = try Self.song("rock with distorted guitar", over: first, form: .keep)
        let kept = first.tracks.filter { old in result.project.tracks.contains { $0.id == old.id && $0.studioSound == old.studioSound && $0.synth == old.synth } }
        let sounding = AutoMaster.sounding(first)
        #expect(result.held == Set(kept.map(\.id)).intersection(sounding))
        #expect(!result.held.isEmpty)
        // A song nobody mixed is levelled whole.
        #expect(try Self.song("rock with distorted guitar", over: Self.blank(), form: .keep).held.isEmpty)
    }

    @Test func aWholeSongsMelodyAndWordsAreTheApps() throws {
        var project = try Self.song("London jazz", over: Self.blank()).project
        let before = project
        project.sections[0].lyrics = "Words the app wrote"
        AppMusic.record(&project, since: before)
        #expect(!AppMusic.hasOwn(project))
        project.sections[0].lyrics = "Words I wrote"
        #expect(AppMusic.hasOwn(project))
    }
}
