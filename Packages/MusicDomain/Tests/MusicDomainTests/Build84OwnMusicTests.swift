import Foundation
import Testing
@testable import MusicDomain

/// 84 · What is the musician's in a song the app wrote. Somebody locks a track, tunes the song to their handpan, types chords, moves a
/// part or picks a sound, and then asks for the next song, or for more parts, in the same project.
@Suite struct Build84OwnMusicTests {
    static let packs = Set(InstrumentCatalog.all.compactMap { $0.full?.packID })

    /// The next song as the composer screen makes it: opened over this one, with the words in it or without them (from Tools), and no switch
    /// touched. `style` is what is typed on the screen itself.
    static func next(over song: Project, words: String = "", style: String = "", answer: BackingPlan? = nil) throws -> ClaudeBacking.Result {
        var brief = ComposerStart(over: song, words: words).brief(style: style, mood: words)
        brief.installedPacks = packs
        return try ClaudeBacking.candidate(answer ?? RulesBackingComposer.plan(brief, project: song), brief: brief, project: song)
    }

    /// A new project as the app makes it, with what was picked in its sheet.
    static func fresh(bpm: Double = 120, root: Int = 0, minor: Bool = false) throws -> Project {
        var project = try ProjectTemplates.make(name: "Blank", bpm: bpm, root: root, minor: minor, bars: 4, template: .empty)
        SoundDefaults().apply(to: &project, genre: nil)
        AppMusic.record(&project, given: .picked(bpm: bpm, root: root, minor: minor))
        return project
    }

    /// The two songs most of these tests start from, written once: one with a melody, one without.
    private static let written = ["London jazz", "handpan ambient with a soft beat"].map { words in Result { try next(over: fresh(), words: words).project } }
    static func jazz() throws -> Project { try written[0].get() }
    static func ambient() throws -> Project { try written[1].get() }

    /// An answer that knows nothing of the song: another key, another tempo, two long parts.
    static func answer(parts: Int = 2, tempo: Int = 132) -> BackingPlan {
        let part = BackingPlan.Part(name: "Drop", bars: 16, chords: [.init(symbol: "F#m", beats: 4), .init(symbol: "D", beats: 4)],
                                    rhythm: "techno-909", bass: "roots", texture: "stabs", energy: "full")
        return BackingPlan(title: "T", tempo: tempo, key: .init(root: "F#", mode: "minor"), sections: Array(repeating: part, count: parts), explanation: "")
    }

    /// What a track plays, note by note, as playback and export hear it.
    static func heard(_ project: Project, _ id: UUID, until end: Int = .max) -> [String] {
        guard let index = project.tracks.firstIndex(where: { $0.id == id }) else { return [] }
        return Compiler.notes(project).filter { $0.track == index && $0.tick < end }.map { "\($0.tick) \($0.pitch) \($0.duration) \($0.velocity)" }.sorted()
    }

    static func form(_ project: Project) -> [String] { project.sections.map { "\($0.name) \($0.length / barTicks)" } }
    static func chords(_ project: Project) -> [[String]] {
        project.sections.map { BackingEditor.chordSlots(project, sectionID: $0.id).map { "\($0.chord.symbol) \($0.beats)" } }
    }
    static func sound(_ project: Project, _ role: TrackRole) -> String? { project.tracks.first { $0.role == role }?.studioSound }

    // MARK: Locked tracks

    /// "Locked parts stay exactly as they are": the next song used to keep the sound of a locked track and lose every note.
    @Test(arguments: [TrackRole.harmony, .drums, .bass, .melody], ["", "techno", "flamenco with nylon guitar"])
    func aLockedTrackPlaysOnInTheNextSong(_ role: TrackRole, _ words: String) throws {
        let first = try Self.ambient()
        var locked = first
        let index = try #require(locked.tracks.firstIndex { $0.role == role })
        locked.tracks[index].locked = true
        let track = locked.tracks[index], before = Self.heard(locked, track.id)
        #expect(!before.isEmpty)
        let song = try Self.next(over: locked, words: words, style: words.isEmpty ? "techno" : "").project
        #expect(song.tracks.first { $0.id == track.id } == track, "its sound, its faders and its clips")
        #expect(Self.heard(song, track.id) == before, "every note of it")
        #expect(Self.form(song) == Self.form(first), "it lies on the parts of its song")
        if role != .drums { #expect(Self.chords(song) == Self.chords(first) && song.keyName == first.keyName, "what plays pitches brings its chords") }
        #expect(first.tracks.contains { $0.id != track.id && Self.heard(song, $0.id) != Self.heard(first, $0.id) }, "the rest is written anew")
        // The musician locked it, the app wrote the rest: the song after this one is written around it again.
        #expect(AppMusic.wroteWhole(song) && ComposerStart(over: song).form == .free)
    }

    @Test func claudeReadsWhatIsLocked() throws {
        let first = try Self.jazz()
        func message(_ role: TrackRole) throws -> String {
            var locked = first
            locked.tracks[try #require(locked.tracks.firstIndex { $0.role == role })].locked = true
            return ClaudeBacking.userMessage(ComposerStart(over: locked, words: "techno").brief(mood: "techno"), project: locked)
        }
        let chords = try message(.harmony), drums = try message(.drums)
        #expect(chords.contains("Locked, and playing on exactly as now: chords.") && chords.contains("answer with exactly \(first.sections.count) parts"))
        #expect(chords.components(separatedBy: "keep chords exactly:").count == first.sections.count + 1)
        #expect(chords.contains("Keep the key \(ClaudeBacking.roots[first.keyRoot])"), "\(chords)")
        #expect(drums.contains("Locked, and playing on exactly as now: drums.") && !drums.contains("keep chords exactly:"))
        #expect(drums.contains("choose the key the request suits"), "\(drums)")
    }

    @Test(arguments: [TrackRole.harmony, .drums]) func anAnswerThatDoesNotListenLeavesTheLockedTrackAlone(_ role: TrackRole) throws {
        var locked = try Self.jazz()
        let index = try #require(locked.tracks.firstIndex { $0.role == role })
        locked.tracks[index].locked = true
        let id = locked.tracks[index].id, first = locked
        let result = try Self.next(over: locked, words: "techno at 132 BPM", answer: Self.answer()), song = result.project
        #expect(Self.heard(song, id) == Self.heard(first, id))
        #expect(Self.form(song) == Self.form(first), "its two parts are laid over the ones that are there")
        #expect(song.keyName == (role == .drums ? "F♯ minor" : first.keyName))
        #expect(song.bpm == 132, "a tempo the words name counts")
        #expect(result.repairs.contains { $0.hasPrefix("The locked tracks") }, "\(result.repairs)")
        #expect(!result.repairs.contains { $0.contains("unknown beat") } && BeatPreset.preset("techno-909") != nil, "the beat of the answer is one the app knows")
        if role == .harmony {
            let drums = try #require(first.tracks.first { $0.role == .drums })
            #expect(!Self.heard(song, drums.id).isEmpty && Self.heard(song, drums.id) != Self.heard(first, drums.id), "and it plays")
        }
    }

    /// "Solo tabla" over locked drums ended in an error, and the answer was lost.
    @Test(arguments: ["solo tabla", "соло на дарбуке"], [true, false]) func drumsAskedForAloneOverLockedOnes(_ words: String, _ written: Bool) throws {
        var locked = try written ? Self.jazz() : Self.fresh()
        locked.tracks[1].locked = true
        for plan in [nil, Self.answer()] {
            let result = try Self.next(over: locked, words: words, answer: plan), song = result.project
            #expect(Self.heard(song, locked.tracks[1].id) == Self.heard(locked, locked.tracks[1].id) && song.tracks[1].studioSound == locked.tracks[1].studioSound)
            #expect(result.repairs.filter { $0.hasPrefix("The drums track is locked") }.count == 1, "\(result.repairs)")
            #expect(song.tracks.contains { !$0.mute && $0.role != .drums && !Self.heard(song, $0.id).isEmpty }, "there is something new to hear")
        }
    }

    /// Chords are voiced over a bass, or down to their own low root where there is none: locked ones moved when the bass left the song or came to it.
    @Test(arguments: [("London jazz", ["drums only", "solo tabla", "calm piano without bass and drums"]), ("jazz without bass", ["rock", "techno", "drums only"])])
    func lockedChordsKeepTheirVoicing(_ first: String, _ next: [String]) throws {
        var song = try Self.next(over: Self.fresh(), words: first).project
        song.tracks[0].locked = true
        let id = song.tracks[0].id, before = Self.heard(song, id)
        for words in next {
            let other = try Self.next(over: song, words: words).project
            #expect(Self.heard(other, id) == before, "\(words)")
            // Saved, sent to somebody, and in the song after it.
            #expect(Self.heard(try ProjectDocument.decode(JSONEncoder().encode(other)), id) == before)
            #expect(Self.heard(try Self.next(over: other, words: "bossa nova").project, id) == before, "\(words), then a bossa nova")
            // Unlocked, the next song is written as over any other.
            var open = other
            open.tracks[0].locked = nil
            #expect(try Self.next(over: open, words: "bossa nova").project.tracks[0].overBass == nil)
        }
        // A song sent as a link or merged with somebody's copy keeps it as well.
        var small = try Self.short(song, bars: 8)
        small.tracks[0].overBass = false
        small.appMusic = nil
        #expect(try RemixLink.project(from: RemixLink.payload(small, author: nil)).tracks[0].overBass == false)
        #expect(try ProjectMerge.merge(base: song, mine: song, theirs: { var other = song; other.tracks[0].overBass = false; return other }()).project.tracks[0].overBass == false)
        #expect(try song.tracks[0].overBass == nil && !String(decoding: JSONEncoder().encode(song), as: UTF8.self).contains("overBass"), "nothing new is written into other songs")
    }

    /// Locked before anything was written on it: it keeps its sound and holds up nothing.
    @Test func aLockedTrackWithoutMusicHoldsNothing() throws {
        var mine = try Self.fresh()
        try mine.addMelody()
        mine.tracks[mine.tracks.count - 1].locked = true
        let track = mine.tracks[mine.tracks.count - 1]
        #expect(ComposerStart(over: mine, words: "techno") == ComposerStart(form: .free, keepsKey: false, keepsTempo: false))
        let song = try Self.next(over: mine, words: "techno").project
        #expect(song.length > mine.length && Self.heard(song, track.id).isEmpty)
        #expect(song.tracks.first { $0.id == track.id }?.studioSound == track.studioSound)
    }

    @Test func wordsForANewFormGoOnThePartsUnderALockedTrack() throws {
        let words = "Down by the water\nWhere nobody goes\n\nHold the line\nHold the line"
        var song = try Self.jazz()
        song.tracks[0].locked = true
        let input = LyricsFormTask.Input(text: words, project: song, mode: .replace, language: "en")
        let result = try LyricsForm.candidate(#require(LyricsFormTask.offlinePlan(input)), text: words, project: song, mode: .replace)
        #expect(Self.form(result.project).count == song.sections.count && Self.heard(result.project, song.tracks[0].id) == Self.heard(song, song.tracks[0].id))
        #expect(result.project.sections.contains { $0.lyrics?.contains("Hold the line") == true })
        #expect(result.repairs.contains { $0.hasPrefix("The song has locked tracks") }, "\(result.repairs)")
        let asked = try LyricsFormTask.content(input).compactMap { part in if case .text(let text) = part { return text }; return nil }.joined()
        #expect(asked.contains("The song keeps its \(song.sections.count) parts"))
    }

    // MARK: The musician's handpan

    static func pan() throws -> Project {
        var mine = try fresh(root: 2, minor: true)
        try ScaleEditing.setScale(ScaleCatalog.kind("kurd"), root: 2, in: &mine)
        return mine
    }

    /// Every next song moved the pan to its own key: the notes of the song were not on the instrument any more.
    @Test(arguments: ["", "techno", "London jazz", "bossa nova in A minor"]) func aSongOnAHandpanStaysOnIt(_ words: String) throws {
        let first = try Self.next(over: Self.pan(), words: "handpan ambient").project
        let result = try Self.next(over: first, words: words, style: words.isEmpty ? "techno" : ""), song = result.project
        #expect(song.scale == first.scale && song.keyName == "D minor" && song.scale != nil)
        #expect(song.bpm != first.bpm, "the tempo is the style's own")
        #expect(song.patterns.flatMap(\.chords).allSatisfy { song.pitchClasses.contains($0.chord.root) })
        #expect(result.repairs.contains { $0.hasPrefix("The song stays in D minor") } == words.contains("A minor"), "\(result.repairs)")
        // The chords keep a recorded instrument where the style's band leaves them alone.
        #expect(Self.sound(song, .harmony) != nil)
    }

    @Test func anAnswerInAnotherKeyIsPlayedOnThePan() throws {
        let first = try Self.next(over: Self.pan(), words: "handpan ambient").project
        let brief = ComposerStart(over: first, words: "a calm song").brief(mood: "a calm song")
        let message = ClaudeBacking.userMessage(brief, project: first)
        #expect(message.contains("Keep the key D minor.") && message.contains("BPM is a placeholder: choose the tempo"), "\(message)")
        #expect(!message.contains("choose the key") && !message.contains("Unless the words name a key"))
        let song = try Self.next(over: first, words: "a calm song", answer: Self.answer(tempo: 88)).project
        #expect(song.keyName == "D minor" && song.bpm == 88 && song.scale == first.scale)
        let tones = song.patterns.flatMap(\.chords).flatMap { ChordTones.pitchClasses($0.chord).tones }
        #expect(!tones.isEmpty && tones.allSatisfy(song.pitchClasses.contains), "F♯m and D became chords of the pan")
    }

    /// A mode picked in the song's settings stays too, but it is no instrument: a key the words name comes first.
    @Test func aScaleThatIsNoInstrumentGivesWayToANamedKey() throws {
        var first = try Self.jazz()
        try ScaleEditing.setScale(ScaleCatalog.kind("dorian"), root: 2, in: &first)
        let stays = try Self.next(over: first, words: "techno", answer: Self.answer()).project
        #expect(stays.keyRoot == 2 && stays.scale?.kind == "dorian", "an answer in F♯ minor")
        let words = "techno in F# minor", moved = try Self.next(over: first, words: words, answer: Self.answer())
        #expect(moved.project.keyRoot == 6 && moved.project.minor && moved.project.scale == nil && !moved.repairs.contains { $0.hasPrefix("The song stays in") })
        #expect(!ClaudeBacking.userMessage(ComposerStart(over: first, words: words).brief(mood: words), project: first).contains("Scale:"))
        // Chords written out are the ones that play: F♯m D A E became F Dm Am Em. Those the mode holds leave it as it is.
        let written = try Self.next(over: first, words: "techno, chords: F#m D A E").project
        #expect(written.scale == nil && written.keyName == "F♯ minor" && Set(written.patterns.flatMap(\.chords).map(\.chord.symbol)) == ["F♯m", "D", "A", "E"])
        let held = try Self.next(over: first, words: "a waltz with chords Am F C G").project
        #expect(held.scale?.kind == "dorian" && Set(held.patterns.flatMap(\.chords).map(\.chord.symbol)) == ["Am", "F", "C", "G"])
        #expect(BackingBrief.staysInKey(try Self.pan(), form: .free, lockedSections: [], words: "techno, chords: F#m D A E"), "the pan has no F♯")
        // The key it is in already is no other key.
        for words in ["funk in D minor", "фанк в ре миноре"] {
            let same = try Self.next(over: first, words: words).project
            #expect(same.scale?.kind == "dorian" && same.keyRoot == 2, "\(words)")
        }
        // Without words that name one it stays, whatever the switch says; the handpan stays whatever they name.
        #expect(BackingBrief.staysInKey(first, form: .free, lockedSections: []) && !BackingBrief.staysInKey(first, form: .free, lockedSections: [], words: words))
        #expect(BackingBrief.staysInKey(try Self.pan(), form: .free, lockedSections: [], words: words))
    }

    // MARK: What the musician typed and picked

    /// The song of the track builder, as the finished draft remembers it.
    static func built(_ brief: TrackBrief, _ prompt: String = "") throws -> Project {
        var song = try PreparedTrackDraft.arrangedProject(brief: brief, name: "Draft", sourcePrompt: prompt)
        AppMusic.record(&song, given: brief.given(in: song, prompt: prompt))
        return song
    }

    @Test func whatIsTypedInTheBuilderStays() throws {
        var preset = TrackBrief()
        preset.usePreset(.hipHop)
        // A preset as it is: the app's song from the first bar to the last.
        #expect(ComposerStart(over: try Self.built(preset)) == ComposerStart(form: .free, keepsKey: false, keepsTempo: false))
        var typed = preset
        (typed.root, typed.minor, typed.tempo, typed.chordText) = (10, false, 96, "Bbmaj7, Gm9, Ebmaj7, F13")
        typed.mark([.chords, .key, .tempo])
        let mine = try Self.built(typed)
        #expect(ComposerStart(over: mine) == .keepingAll(mine))
        let next = try Self.next(over: mine, style: "techno").project
        #expect(Self.chords(next) == Self.chords(mine) && Self.form(next) == Self.form(mine) && next.keyName == mine.keyName && next.bpm == 96)
        // Asked for in words it is another song, as before.
        #expect(ComposerStart(over: mine, words: "techno") == ComposerStart(form: .free, keepsKey: false, keepsTempo: false))
        // One of them alone.
        var key = preset
        (key.root, key.minor) = (6, true)
        key.mark(.key)
        let inKey = try Self.next(over: Self.built(key), style: "techno").project
        #expect(inKey.keyName == "F♯ minor" && inKey.bpm != Double(preset.tempo) && inKey.length > 0)
        var tempo = preset
        tempo.tempo = 97
        tempo.mark(.tempo)
        let inTempo = try Self.next(over: Self.built(tempo), style: "techno").project
        #expect(inTempo.bpm == 97)
    }

    @Test func theBuilderTellsWhatIsTypedFromWhatItProposed() {
        var typed = TrackBrief()
        typed.tempo = 96
        typed.mark(.tempo)
        typed.chordText = "Am, F"
        typed.mark(.chords)
        // A preset brings its own tempo; the chords came through.
        var preset = typed
        preset.tempo = 140
        preset.typed = nil
        #expect(preset.following(typed).typed == .chords)
        #expect(preset.following(typed).matches(preset), "a preset picked by hand is still that preset")
        typed.mark(.chords, typed: false)
        #expect(typed.typed == .tempo)
        typed.mark(.tempo, typed: false)
        #expect(typed.typed == nil, "and nothing is written into the recipe")
    }

    @Test func chordsWrittenInThePartsTableStay() throws {
        var table = TrackBrief()
        table.usePreset(.hipHop)
        (table.root, table.minor, table.tempo) = (2, true, 92)
        table.songForm = .starter(keyRoot: 2, minor: true)
        #expect(ComposerStart(over: try Self.built(table)).form == .free, "a table nobody filled in is the app's proposal")
        var written = table
        written.songForm?.parts[0].chordText = "Dm, Bb, Gm, A"
        written.songForm?.parts[0].proposedChords = nil
        let mine = try Self.built(written), next = try Self.next(over: mine, style: "techno").project
        #expect(Self.chords(next) == Self.chords(mine) && Self.form(next) == Self.form(mine) && next.keyName == "D minor" && next.bpm == 92)
        // The parts laid out by hand over the proposed chords.
        var longer = table
        longer.songForm?.parts[1].bars = 4
        longer.songForm?.setOrder([0, 1, 0, 1])
        let laid = try Self.built(longer)
        #expect(!AppMusic.wroteWhole(laid) && ComposerStart(over: laid) == .keepingAll(laid))
        // Another key picked after the table was opened: its chords are still the proposal of the last one.
        var moved = table
        (moved.root, moved.minor) = (6, true)
        moved.mark(.key)
        let inKey = try Self.built(moved)
        #expect(ComposerStart(over: inKey) == ComposerStart(form: .free, keepsKey: true, keepsTempo: false) && inKey.keyName == "F♯ minor")
        // A part added to the table repeats the proposal and stays one.
        var added = table
        added.songForm?.addPart()
        #expect(added.songForm?.parts.last?.proposedChords == true)
    }

    @Test func theKeyAndTheTempoOfTheNewSongSheetStay() throws {
        for (bpm, root, minor) in [(120.0, 0, false), (120, 2, true), (92, 0, false), (92, 2, true)] {
            let sheet = try Self.fresh(bpm: bpm, root: root, minor: minor)
            #expect(sheet.appMusic?.isEmpty == false && !AppMusic.wroteWhole(sheet))
            let first = try Self.next(over: sheet, words: "techno").project
            let next = try Self.next(over: first, style: "London jazz").project
            for song in [first, next] {
                if root == 2 { #expect(song.keyName == "D minor", "\(bpm)") }
                if bpm == 92 { #expect(song.bpm == 92, "\(root)") } else { #expect(song.bpm != 120, "\(root)") }
            }
            #expect(ComposerStart(over: first).form == .free, "its chords and its form are the app's")
            // Words for another song choose their own.
            #expect(ComposerStart(over: first, words: "bossa nova") == ComposerStart(form: .free, keepsKey: false, keepsTempo: false))
        }
        // "A track in a minute" in the key of the sheet.
        var quick = try QuickTrack.make(from: Self.fresh(bpm: QuickTrack.tempo(for: .lofi, seed: 3), root: 6, minor: true), genre: .lofi, seed: 3).project
        #expect(AppMusic.wroteWhole(quick))
        AppMusic.giveBack(.key, in: &quick)
        #expect(ComposerStart(over: quick) == ComposerStart(form: .free, keepsKey: true, keepsTempo: false))
    }

    @Test func aKeyAndATempoNamedInTheWordsStayForTheNextSong() throws {
        let first = try Self.next(over: Self.fresh(), words: "techno in A minor, 128 BPM").project
        #expect(first.keyName == "A minor" && first.bpm == 128)
        #expect(ComposerStart(over: first) == ComposerStart(form: .free, keepsKey: true, keepsTempo: true))
        let next = try Self.next(over: first, style: "London jazz").project
        #expect(next.keyName == "A minor" && next.bpm == 128 && Self.form(next) != Self.form(first))
        // The words of the request count: they name neither.
        #expect(ComposerStart(over: first, words: "London jazz") == ComposerStart(form: .free, keepsKey: false, keepsTempo: false))
    }

    /// The song keeps its key or its tempo although the words name another: the answer says so.
    @Test func aKeyOrATempoThatCannotBeMetIsSaid() throws {
        var recorded = try Self.jazz()
        recorded.tracks[0].locked = true
        var brief = ComposerStart(over: recorded, words: "techno").brief(mood: "techno in F# minor at 131 BPM")
        brief.keepsTempo = true
        let result = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: recorded), brief: brief, project: recorded)
        #expect(result.project.keyName == recorded.keyName && result.project.bpm == recorded.bpm)
        #expect(result.repairs.contains("The song stays in \(recorded.keyName).") && result.repairs.contains("The song stays at \(Int(recorded.bpm)) BPM."), "\(result.repairs)")
        let plain = try Self.next(over: Self.fresh(), words: "techno in F# minor at 131 BPM")
        #expect(!plain.repairs.contains { $0.hasPrefix("The song stays") })
    }

    // MARK: The arrangement made by hand

    static let byHand: [String: @Sendable (inout Project) throws -> Void] = [
        "a part twice": { try $0.duplicateSection(try #require($0.sections.last).id, name: "Chorus 3") },
        "a part cut": { try SectionEditing.delete($0.sections[0].id, in: &$0) },
        "the parts in another order": { try $0.moveSection($0.sections[1].id, by: 2) },
        "a part renamed": { $0.sections[2].name = "My chorus" },
        "a part a tone up": { $0.sections[2].transpose = 2 },
        "another transition": { $0.sections[1].transition = SectionTransition(fill: .toms, beats: 2, stop: .band) },
        "another texture": { let now = $0.sections[1].backing?.texture; $0.sections[1].backing?.texture = now == .pad ? .pulse : .pad },
        "a track that rests in a part": { $0.sections[1].backing?.restingTracks = [$0.tracks[0].id] },
        "a chord clip muted": { $0.tracks[0].clips[0].muted = true },
        "a drum clip muted": { song in
            let played = Set(song.patterns.filter { !$0.drums.isEmpty }.map(\.id))
            let drums = try #require(song.tracks.firstIndex { $0.role == .drums })
            let clip = try #require(song.tracks[drums].clips.firstIndex { played.contains($0.patternID) })
            song.tracks[drums].clips[clip].muted = true
        },
        "a clip moved": { $0.tracks[0].clips[1].start += barTicks; $0.tracks[0].clips[1].length -= barTicks },
        "a pad muted": { $0.tracks[1].mutedPads = [2] },
        "a fade drawn": { $0.tracks[1].automation = [AutomationLane(parameter: .level, points: [.init(tick: 0, value: -20), .init(tick: barTicks, value: 0)])] },
        "a marker with a note": { _ = try MarkerEditing.add("sing the second verse here", at: 4 * barTicks, in: &$0) },
        "a note for the others on a part": { $0.notes = [ProjectNote(author: "A", text: "sing softer here", sectionID: $0.sections[1].id)] },
        "a ratchet": { $0.patterns[try Build84SecondSongTests.pattern(.drums, $0)].drums[0].ratchet = 3 },
        "a chance on a step": { $0.patterns[try Build84SecondSongTests.pattern(.drums, $0)].drums[0].probability = 50 },
    ]

    /// One change of the arrangement makes the song the musician's: from Tools a backing goes under it instead of over it.
    @Test(arguments: byHand.keys.sorted()) func anArrangementMadeByHandStays(_ name: String) throws {
        let change = try #require(Self.byHand[name])
        let written = try Self.jazz()
        #expect(AppMusic.wroteWhole(written))
        var mine = written
        try change(&mine)
        mine.normalizeSchema()
        try mine.validate()
        #expect(mine != written)
        #expect(!AppMusic.wroteWhole(mine) && !AppMusic.hasOwn(mine))
        #expect(ComposerStart(over: mine) == .keepingAll(mine))
        // A song asked for in words is another song all the same.
        #expect(ComposerStart(over: mine, words: "techno").form == .free)
        // Saved, opened again and written under: still theirs.
        let opened = try ProjectDocument.decode(JSONEncoder().encode(mine))
        #expect(!AppMusic.wroteWhole(opened))
        #expect(!AppMusic.wroteWhole(try Self.next(over: opened).project))
    }

    @Test func aPartMovedByHandIsStillThereAfterTheNextBacking() throws {
        var mine = try Self.jazz()
        try mine.moveSection(mine.sections[1].id, by: 2)
        try mine.duplicateSection(try #require(mine.sections.last).id, name: "Chorus 3")
        mine.sections[2].transpose = 2
        let next = try Self.next(over: mine, style: "techno").project
        #expect(Self.form(next) == Self.form(mine) && next.sections.map(\.transpose) == mine.sections.map(\.transpose))
        #expect(Self.chords(next) == Self.chords(mine) && next.keyName == mine.keyName && next.bpm == mine.bpm)
    }

    /// Bends, vibrato and syllables are drawn on a melody by hand.
    /// Parts laid out before there is any music in them were replaced by the style's own form.
    @Test func anEmptyFormLaidOutByHandIsFilled() throws {
        var mine = try Self.fresh()
        #expect(ComposerStart(over: mine).form == .free, "a new project's one part is no form")
        mine.sections[0].name = "Intro"
        for (name, bars) in [("Verse", 8), ("Chorus", 12), ("Outro", 2)] { try SectionEditing.append(name: name, bars: bars, to: &mine) }
        #expect(ComposerStart(over: mine) == ComposerStart(form: .keep, keepsKey: false, keepsTempo: false))
        let song = try Self.next(over: mine, style: "London jazz").project
        #expect(Self.form(song) == ["Intro 4", "Verse 8", "Chorus 12", "Outro 2"] && song.bpm != 120)
        #expect(Self.chords(song).allSatisfy { !$0.isEmpty } && song.tracks.contains { $0.role == .bass })
        // The app filled it; the form is still the musician's in the song after it.
        #expect(!AppMusic.choseForm(song) && ComposerStart(over: song).form == .keep)
        #expect(Self.form(try Self.next(over: song, style: "techno").project) == Self.form(song))
        // Words that ask for a song bring its form.
        #expect(ComposerStart(over: mine, words: "London jazz").form == .free)
        var older = mine
        older.appMusic = nil
        #expect(ComposerStart(over: older).form == .free, "as before the app remembered anything")
    }

    @Test func aNoteThatIsSettledSaysNothing() throws {
        var song = try Self.jazz()
        song.notes = [ProjectNote(author: "A", text: "the whole song is lovely"), ProjectNote(author: "A", text: "sing softer", sectionID: song.sections[1].id)]
        #expect(!AppMusic.wroteWhole(song))
        song.notes?[1].resolved = true
        #expect(AppMusic.wroteWhole(song))
    }

    @Test func bendsAndSyllablesMakeTheMelodyTheMusicians() throws {
        let song = try Self.next(over: Self.fresh(), words: "bossa nova").project
        let track = try #require(Build84SecondSongTests.melody(song)), used = Set(song.tracks[track].clips.map(\.patternID))
        let pattern = try #require(song.patterns.firstIndex { used.contains($0.id) && !($0.notes ?? []).isEmpty })
        #expect(!AppMusic.hasOwn(song))
        var bent = song
        bent.patterns[pattern].notes?[0].expression = NoteExpression(vibrato: Vibrato(rateHz: 5, depthCents: 40, delayTicks: 0))
        var sung = song
        sung.patterns[pattern].notes?[0].syllable = "la"
        #expect(AppMusic.hasOwn(bent) && AppMusic.hasOwn(sung))
        // The song asked for in words goes under it.
        #expect(ComposerStart(over: bent, words: "techno").form == .keep)
        let next = try Self.next(over: bent, words: "techno").project
        #expect(next.patterns.contains { $0.notes == bent.patterns[pattern].notes })
    }

    /// What is no music: the mixer, a colour, a name, an instrument that has finished loading, the levels, the master.
    @Test func theMixIsNoArrangement() throws {
        let song = try Self.jazz()
        var mixed = song
        for index in mixed.tracks.indices {
            mixed.tracks[index].gain -= 4; mixed.tracks[index].pan = 0.3; mixed.tracks[index].color = 3; mixed.tracks[index].name = "Take \(index)"
            mixed.tracks[index].dynamics = TrackDynamics(); mixed.tracks[index].dynamics?.reverbSend = 0.5
            mixed.tracks[index].levelMatched = true
        }
        mixed.tracks[0].solo = true
        mixed.name = "Another name"
        mixed.mastering = Mastering(target: .custom, customLUFS: AutoMaster.targetLUFS, glue: .medium, gainDB: 14)
        mixed.studioMix?.room = .spacious
        mixed.revision += 1
        mixed.normalizeSchema()
        try mixed.validate()
        #expect(AppMusic.wroteWhole(mixed))
        #expect(ComposerStart(over: mixed) == ComposerStart(form: .free, keepsKey: false, keepsTempo: false))
        // A clip or a part that nobody hears a change of.
        var empty = song
        try empty.addMelody()
        #expect(AppMusic.wroteWhole(empty), "a new track without a note in it")
    }

    /// Files of builds 82 and 83 remember nothing, and a list may miss what a later build adds to it: nothing of such a song is lost.
    @Test func aSongThatDoesNotSayWhoWroteItIsKept() throws {
        let song = try Self.ambient()
        var old = song
        old.appMusic = nil
        var partly = song
        partly.appMusic?.removeAll { $0 == AppMusic.arrangement(song) }
        for project in [old, partly] {
            #expect(!AppMusic.wroteWhole(project) && ComposerStart(over: project) == .keepingAll(project))
            let next = try Self.next(over: project, style: "techno").project
            #expect(Self.form(next) == Self.form(project) && Self.chords(next) == Self.chords(project) && next.bpm == project.bpm)
        }
        #expect(ComposerStart(over: old, words: "techno").form == .keep, "its melody counts as the musician's, as before")
        #expect(AppMusic.cleared(old) == old)
    }

    /// The app cannot tell who picked the sounds of a song from builds 82 and 83. After one backing under such a song its whole band counted as
    /// picked by hand and played in every song after it.
    @Test(arguments: ["rock", "hip hop beat"]) func aSongOfAnOlderBuildTakesTheBandOfTheNextStyle(_ words: String) throws {
        var brief = ComposerStart(over: try Self.fresh(), words: words).brief(style: words)
        (brief.accompanimentOnly, brief.addsLead, brief.installedPacks) = (true, false, Self.packs)
        var old = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: try Self.fresh()), brief: brief, project: try Self.fresh()).project
        for track in old.tracks where track.role == .melody { try old.deleteTrack(track.id) }
        old.appMusic = nil
        func band(_ song: Project) -> [String] { [TrackRole.harmony, .bass, .drums].map { role in
            song.tracks.first { $0.role == role }.map { track in track.studioSound ?? SynthPatch.presets.first { $0.patch == track.synth }?.name ?? "-" } ?? "none"
        } }
        let backing = try Self.next(over: old).project
        #expect(band(backing) == band(old), "a backing under it plays on what is there")
        var added = BackingBrief(form: .append)
        added.installedPacks = Self.packs
        let longer = try ClaudeBacking.candidate(RulesBackingComposer.plan(added, project: old), brief: added, project: old).project
        for song in [backing, longer, try Self.next(over: old, words: "techno").project, try Self.next(over: backing, words: "techno").project] {
            #expect(!AppMusic.isPicked(song.tracks[1], in: song))
            #expect(band(try Self.next(over: song, words: "flamenco").project) == ["nylon-guitar-v2", "upright-pizz", "kit-cajon"], "\(band(song))")
        }
        #expect(Array(band(try Self.next(over: backing, words: "techno").project).prefix(2)) == ["Warm pad", "Synth bass"])
        // Picked from now on, a sound is the musician's as in any other song.
        var picked = backing
        try picked.setInstrument("hang", track: 0, chosen: true)
        #expect(Self.sound(try Self.next(over: picked, words: "flamenco").project, .harmony) == "hang")
    }

    /// Two people in a room: what either of them changed is theirs in the song that comes out.
    @Test func aSongMergedInARoomLosesNothing() throws {
        let base = try Self.jazz()
        var mine = base, theirs = base
        mine.sections[1].transpose = 2
        theirs.patterns[try Build84SecondSongTests.pattern(.drums, theirs)].drums.removeLast()
        #expect(AppMusic.wroteWhole(try ProjectMerge.merge(base: base, mine: base, theirs: base).project), "nobody touched it")
        for (one, other) in [(mine, base), (base, theirs), (mine, theirs), (theirs, mine)] {
            let merged = try ProjectMerge.merge(base: base, mine: one, theirs: other).project
            #expect(!AppMusic.wroteWhole(merged) && (merged.appMusic ?? []).count <= AppMusic.limit)
            #expect(ComposerStart(over: merged) == .keepingAll(merged))
        }
    }

    @Test func theListStaysWithinItsLimit() throws {
        var song = try Self.jazz()
        try song.addMelody()
        let track = song.tracks.count - 1
        for index in 0..<300 {
            var pattern = Pattern(length: 480)
            pattern.notes = [NoteEvent(tick: 0, duration: 100 + index, pitch: 40 + index % 40)]
            song.patterns.append(pattern)
            song.tracks[track].clips.append(Clip(patternID: pattern.id, start: 0, length: 480))
        }
        AppMusic.record(&song)
        #expect(song.appMusic?.count == AppMusic.limit)
        #expect(AppMusic.hasOwn(song) && !AppMusic.wroteWhole(song), "what finds no room counts as the musician's")
        #expect(ComposerStart(over: song).form == .keep)
    }

    // MARK: Parts after mine

    /// The beginning of a song, with room for more parts.
    static func short(_ song: Project, bars: Int) throws -> Project {
        var song = song
        while song.length > bars * barTicks { try SectionEditing.delete(try #require(song.sections.last).id, in: &song) }
        song.normalizeSchema()
        return song
    }

    /// "Add parts after mine" changed the key and the tempo of the parts that were there.
    @Test(arguments: ["", "techno"]) func addedPartsLeaveTheOthersAlone(_ words: String) throws {
        let song = try Self.short(Self.ambient(), bars: 24)
        var brief = ComposerStart(over: song, words: words).choosing(.append, over: song, opening: ComposerStart(over: song, words: words)).brief(mood: words)
        brief.installedPacks = Self.packs
        // Whatever the switches say.
        (brief.keepsKey, brief.keepsTempo) = (false, false)
        let message = ClaudeBacking.userMessage(brief, project: song)
        #expect(message.contains("Keep the key \(ClaudeBacking.roots[song.keyRoot])") && message.contains("and the tempo \(Int(song.bpm)) BPM."), "\(message)")
        for plan in [RulesBackingComposer.plan(brief, project: song), Self.answer(parts: 1)] {
            let longer = try ClaudeBacking.candidate(plan, brief: brief, project: song).project
            #expect(longer.keyName == song.keyName && longer.bpm == song.bpm && longer.sections.count > song.sections.count)
            #expect(Array(longer.sections.prefix(song.sections.count)).map(\.name) == song.sections.map(\.name))
            for track in song.tracks {
                #expect(longer.tracks.first { $0.id == track.id }?.studioSound == track.studioSound && longer.tracks.first { $0.id == track.id }?.synth == track.synth)
                // The bass of the last bar leads into the part that follows now.
                let end = song.length - barTicks
                #expect(Self.heard(longer, track.id, until: end) == Self.heard(song, track.id, until: end), "\(track.role)")
            }
            for track in longer.tracks where !song.tracks.contains(where: { $0.id == track.id }) {
                #expect(Self.heard(longer, track.id, until: song.length).isEmpty, "a new \(track.role) plays in the new parts only")
            }
        }
    }

    /// "A chorus with a Rhodes" put the Rhodes into the parts that were there; "only bass and drums" muted their chords.
    @Test(arguments: ["a chorus with a rhodes", "a chorus with a trumpet", "a chorus with a synth bass", "a chorus with a cajon", "a part with only bass and drums",
                      "a chorus without hi-hats", "a loud chorus with distorted guitars", "буду играть на рояле"])
    func whatIsAskedForTheNewPartsStaysInThem(_ words: String) throws {
        let song = try Self.short(Self.jazz(), bars: 32)
        var brief = ComposerStart.keepingAll(song).brief(mood: words)
        brief.form = .append; brief.installedPacks = Self.packs
        let result = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: song), brief: brief, project: song), longer = result.project
        #expect(longer.length > song.length)
        for track in song.tracks {
            var now = try #require(longer.tracks.first { $0.id == track.id })
            #expect(Self.heard(longer, track.id, until: song.length - barTicks) == Self.heard(song, track.id, until: song.length - barTicks), "\(words): \(track.role)")
            now.clips = track.clips
            #expect(now == track, "\(words): the sound, the fader and the switches of the \(track.role)")
        }
        /// The tracks that play in the new parts, as `Build84SecondSongTests.band` names them.
        func new(_ project: Project) -> Set<String> {
            Set(zip(project.tracks, Build84SecondSongTests.band(project)).filter { track, _ in Self.heard(project, track.id).count > Self.heard(project, track.id, until: song.length).count }.map(\.1))
        }
        for track in longer.tracks where !song.tracks.contains(where: { $0.id == track.id }) { #expect(Self.heard(longer, track.id, until: song.length).isEmpty, "\(words)") }
        let kit = "drums \(Self.sound(song, .drums) ?? "-")", band = new(longer)
        switch words {
        case "a chorus with a rhodes": #expect(band.contains("melody rhodes") && !band.contains("harmony grand-steinway"), "\(band)")
        case "a chorus with a trumpet": #expect(band.contains("melody trumpet") && !band.contains("melody sax-tenor"), "\(band)")
        case "a chorus with a synth bass": #expect(band.contains("melody synth") && !band.contains { $0.hasPrefix("bass") }, "\(band)")
        case "a chorus with a cajon": #expect(band.contains(kit) && result.repairs.contains { $0.hasPrefix("A song has one drum kit") }, "\(band) \(result.repairs)")
        case "a part with only bass and drums": #expect(band.count == 2 && band.contains(kit) && band.contains { $0.hasPrefix("bass") }, "\(band)")
        case "буду играть на рояле": #expect(!band.contains { $0.contains("piano") || $0.contains("steinway") }, "\(band)")
        default: #expect(band.contains(kit), "\(band)")
        }
        // The musician's own choice of a sound stays theirs, and the new track is the app's.
        #expect(AppMusic.wroteWhole(longer) || AppMusic.hasOwn(song) || !AppMusic.wroteWhole(song))
    }

    /// A song on the built-in sounds: they are its sounds too, although nobody picked them.
    @Test(arguments: ["", "rock", "a chorus with an upright bass", "jazz with brushes", "припев с роялем", "techno bridge"])
    func partsAddedToASongOnTheBuiltInSounds(_ words: String) throws {
        var song = Project(name: "Own", bars: 8)
        (song.bpm, song.keyRoot, song.minor) = (100, 9, true)
        try BackingEditor.writeChords(["Am", "F", "C", "G"].map { .init(try Chord.parse($0), beats: 4) }, sectionID: song.sections[0].id, fill: true, in: &song)
        var beat = Pattern(length: song.length)
        beat.drums = stride(from: 0, to: song.length, by: 480).map { DrumEvent(tick: $0, pad: ($0 / 480) % 2, velocity: 100) }
        song.patterns.append(beat)
        song.tracks[1].clips = [Clip(patternID: beat.id, start: 0, length: song.length)]
        song.sections[0].backing = SectionBacking(bass: .eighths)
        if !song.tracks.contains(where: { $0.role == .bass }) { song.tracks.append(Track(role: .bass)) }
        song.removeUnusedPatterns()
        for remembers in [false, true] {
            if remembers { song.appMusic = [] }
            var brief = BackingBrief(style: words, form: .append)
            brief.installedPacks = Self.packs
            let result = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: song), brief: brief, project: song), longer = result.project
            for track in song.tracks {
                var now = try #require(longer.tracks.first { $0.id == track.id })
                #expect(Self.heard(longer, track.id, until: song.length - barTicks) == Self.heard(song, track.id, until: song.length - barTicks), "\(words): \(track.role)")
                now.clips = track.clips
                #expect(now == track, "\(words): the \(track.role)")
            }
            let bass = try #require(song.tracks.first { $0.role == .bass }?.id), low = longer.tracks.first { $0.role == .melody && $0.studioSound == "upright-pizz" }
            if words == "a chorus with an upright bass" {
                #expect(low.map { !Self.heard(longer, $0.id).isEmpty && Self.heard(longer, $0.id, until: song.length).isEmpty } == true, "the bass that was asked for plays the new part")
                #expect(Self.heard(longer, bass).count == Self.heard(longer, bass, until: song.length).count)
            } else if words != "jazz with brushes" {
                #expect(low == nil && Self.heard(longer, bass).count > Self.heard(song, bass).count, "\(words): nobody asked for another bass")
            }
            #expect(result.repairs.contains { $0.hasPrefix("A song has one drum kit") } == (words == "jazz with brushes"), "\(words): \(result.repairs)")
        }
    }

    /// A bass that comes with the new parts leaves the chords of the others where they were.
    @Test func aBassInTheNewPartsLeavesTheOldChords() throws {
        let song = try Self.short(Self.next(over: Self.fresh(), words: "jazz without bass").project, bars: 24), chords = song.tracks[0].id
        #expect(!StyleBand.hasBass(song))
        var brief = BackingBrief(style: "a chorus with an upright bass", form: .append)
        brief.installedPacks = Self.packs
        let longer = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: song), brief: brief, project: song).project
        #expect(StyleBand.hasBass(longer) && Self.heard(longer, chords, until: song.length - barTicks) == Self.heard(song, chords, until: song.length - barTicks))
    }

    @Test func anotherFormInTheComposerKeepsWhatIsThere() throws {
        let song = try Self.jazz()
        let opening = ComposerStart(over: song)
        #expect(opening == ComposerStart(form: .free, keepsKey: false, keepsTempo: false))
        let kept = opening.choosing(.keep, over: song, opening: opening)
        #expect(kept == .keepingAll(song) && kept.lockedSections == BackingBrief.lockingWrittenChords(song) && !kept.lockedSections.isEmpty)
        let added = opening.choosing(.append, over: song, opening: opening)
        #expect(added.form == .append && added.keepsKey && added.keepsTempo)
        #expect(added.choosing(.free, over: song, opening: opening) == opening, "and back")
        // Over a song of the musician's own the other way round.
        var mine = song
        mine.sections[1].transpose = 2
        let theirs = ComposerStart(over: mine)
        #expect(theirs == .keepingAll(mine) && theirs.choosing(.free, over: mine, opening: theirs).form == .free)
        #expect(theirs.choosing(.free, over: mine, opening: theirs).choosing(.keep, over: mine, opening: theirs) == theirs)
    }

    // MARK: A sound picked by hand

    /// The words count first, then the sound picked by hand, then the band of the style.
    @Test(arguments: [(TrackRole.harmony, "hang"), (.bass, "bass-flatwound"), (.melody, "violin-solo"), (.drums, "kit-lofi")])
    func aSoundPickedByHandPlaysTheNextSong(_ role: TrackRole, _ id: String) throws {
        let first = try Self.next(over: Self.fresh(), words: "a calm song with a flute").project
        var picked = first
        let index = try #require(picked.tracks.firstIndex { $0.role == role })
        if role == .drums { try picked.setKit(id) } else { try picked.setInstrument(id, track: index, chosen: true) }
        #expect(picked.tracks[index].studioSound == id)
        for words in ["", "London jazz", "techno", "bossa nova"] {
            let song = try Self.next(over: picked, words: words, style: words.isEmpty ? "funk" : "").project
            #expect(song.tracks.first { $0.id == picked.tracks[index].id }?.studioSound == id, "\(words): \(Build84SecondSongTests.band(song))")
            #expect(!Self.heard(song, picked.tracks[index].id).isEmpty, "\(words): and it plays")
            // The rest of the band is the style's, as after a song nobody touched.
            let untouched = try Self.next(over: first, words: words, style: words.isEmpty ? "funk" : "").project
            for other in [TrackRole.harmony, .bass, .drums] where other != role {
                #expect(Self.sound(song, other) == Self.sound(untouched, other), "\(words): \(other)")
            }
        }
    }

    /// A kit that came with a beat or a loop is nobody's choice: "London jazz" played on the lo-fi kit of the beat before it.
    @Test func aKitThatCameWithABeatIsNotPicked() throws {
        func kit(_ song: Project, _ words: String) throws -> String? { Self.sound(try Self.next(over: song, words: words).project, .drums) }
        for id in ["lofi-chill", "rock-straight"].compactMap({ BeatPreset.preset($0)?.id }) + BeatPreset.Genre.allCases.compactMap({ BeatPreset.presets($0).first?.id }) {
            let preset = try #require(BeatPreset.preset(id))
            var song = try Self.fresh()
            try BackingEditor.placeRhythm(preset, at: .init(sectionID: song.sections[0].id), in: &song, recordedKit: true)
            #expect(try !AppMusic.isPicked(song.tracks[1], in: song) && kit(song, "London jazz") == "kit-studio" && kit(song, "flamenco") == "kit-cajon", "\(id)")
        }
        // The beat machine puts its kit on; there it can be picked as well.
        let lofi = try #require(BeatPreset.presets(.lofi).first)
        let pads = Dictionary(uniqueKeysWithValues: try PaletteEngine.kit(lofi.kit).map { ($0.pad, $0.asset) })
        var draft = BeatDraft(lofi, recordedKits: true)
        #expect(draft.recordedKit == "kit-lofi")
        let beat = try BeatMachine.candidate(Self.fresh(), draft: draft, scope: .song, kit: pads, bass: nil)
        #expect(try Self.sound(beat, .drums) == "kit-lofi" && kit(beat, "London jazz") == "kit-studio")
        draft.recordedKit = "kit-brushes"
        #expect(try kit(BeatMachine.candidate(Self.fresh(), draft: draft, scope: .song, kit: pads, bass: nil), "flamenco") == "kit-brushes")
        // The machine opens on the kit the drums have: a new beat on it leaves it whose it was.
        var song = try Self.next(over: Self.fresh(), words: "rock").project
        draft.recordedKit = song.tracks[1].studioSound
        #expect(try kit(BeatMachine.candidate(song, draft: draft, scope: .song, kit: pads, bass: nil), "flamenco") == "kit-cajon")
        try song.setKit("kit-brushes")
        draft.recordedKit = "kit-brushes"
        #expect(try kit(BeatMachine.candidate(song, draft: draft, scope: .song, kit: pads, bass: nil), "flamenco") == "kit-brushes")
        // A loop of drums.
        let loop = try #require(LoopLibraryTests.shipped().loops.first { $0.family == .drums && InstrumentCatalog.entry($0.instrument)?.isKit == true })
        var looped = try Self.fresh()
        try LoopLibrary.insert(loop, LoopInsertion(bar: 0), in: &looped)
        #expect(try Self.sound(looped, .drums) == loop.instrument && kit(looped, "flamenco") == "kit-cajon" && kit(looped, "London jazz") == "kit-studio")
    }

    @Test func anInstrumentTheWordsNameComesFirst() throws {
        var hang = try Self.jazz()
        try hang.setInstrument("hang", track: 0, chosen: true)
        for (words, id) in [("a rhodes ballad", "rhodes"), ("techno with a piano", "piano-v2"), ("flamenco with nylon guitar", "nylon-guitar-v2")] {
            #expect(Self.sound(try Self.next(over: hang, words: words).project, .harmony) == id, "\(words)")
        }
        #expect(Self.sound(try Self.next(over: hang, words: "jazz, no handpan").project, .harmony) != "hang")
    }

    /// A synthesizer or a drum machine picked by hand goes where the words refuse one.
    @Test func aRefusedSoundGoesWhoeverPickedIt() throws {
        let first = try Self.jazz()
        var synth = first
        let keys = try #require(synth.tracks.firstIndex { $0.role == .harmony })
        synth.tracks[keys].studioSound = nil; synth.tracks[keys].synth = SynthPatch(cutoff: 0.42)
        #expect(try Self.next(over: synth, words: "a warm ballad").project.tracks[keys].synth == synth.tracks[keys].synth, "picked by hand, and nobody refuses it")
        for words in ["a warm ballad, no synths", "тёплая баллада без синтезаторов"] {
            let song = try Self.next(over: synth, words: words).project
            #expect(song.tracks[keys].synth == nil && Self.sound(song, .harmony) != nil, "\(words)")
        }
        var machine = first
        let drums = try #require(machine.tracks.firstIndex { $0.role == .drums })
        var bare = Track(role: .drums)
        bare.id = machine.tracks[drums].id; bare.clips = machine.tracks[drums].clips
        machine.tracks[drums] = bare
        #expect(try RecordedKits.addMachine(to: &machine, fallback: .classic808).count == 16)
        #expect(try Self.next(over: machine, words: "indie rock").project.tracks[drums].padSamples == machine.tracks[drums].padSamples)
        for words in ["indie rock, no synth drums", "инди-рок без электронных барабанов"] {
            let song = try Self.next(over: machine, words: words).project
            #expect((song.tracks[drums].padSamples ?? [:]).isEmpty && InstrumentCatalog.entry(song.tracks[drums].studioSound)?.isKit == true, "\(words)")
        }
    }

    /// A picked sound that gives way to the words leaves nothing behind: the next song is the one that would follow a song nobody touched. The
    /// trumpet took the violin's emptied track and had no notes, and the picked kit stayed under "no drum kit".
    @Test(arguments: [(TrackRole.melody, "violin-solo", "jazz with a trumpet"), (.melody, "violin-solo", "techno with a synth lead"), (.bass, "bass-flatwound", "jazz with a synth bass"),
                      (.drums, "kit-rock", "rock, no drum kit, only percussion"), (.drums, "kit-rock", "рок без ударной установки, только перкуссия"),
                      (.harmony, "hang", "jazz with a rhodes"), (.harmony, "hang", "подложка под хэндпан")])
    func aSoundThatGivesWayLeavesNothingBehind(_ role: TrackRole, _ id: String, _ words: String) throws {
        let first = try Self.next(over: Self.fresh(), words: "a calm song with a flute").project
        var picked = first
        if role == .drums { try picked.setKit(id) } else { try picked.setInstrument(id, track: try #require(picked.tracks.firstIndex { $0.role == role }), chosen: true) }
        let song = try Self.next(over: picked, words: words).project, untouched = try Self.next(over: first, words: words).project
        #expect(Build84SecondSongTests.band(song) == Build84SecondSongTests.band(untouched) && !song.tracks.contains { $0.studioSound == id })
        for (mine, theirs) in zip(song.tracks, untouched.tracks) {
            #expect(mine.gain == theirs.gain && Self.heard(song, mine.id).isEmpty == Self.heard(untouched, theirs.id).isEmpty, "\(mine.displayName)")
        }
        if role == .melody { #expect(song.tracks.contains { $0.role == .melody && !Self.heard(song, $0.id).isEmpty }, "somebody leads") }
        #expect(AppMusic.wroteWhole(song), "what plays there now is the app's choice")
    }

    /// An empty melody track in a song that keeps its parts is the musician's to fill.
    @Test func anEmptyTrackOfTheMusiciansStaysEmpty() throws {
        var mine = try Self.ambient()
        mine.sections[1].transpose = 2
        try mine.addMelody()
        try mine.setInstrument("violin-solo", track: mine.tracks.count - 1, chosen: true)
        let violin = try #require(mine.tracks.last)
        #expect(ComposerStart(over: mine).form == .keep)
        let song = try Self.next(over: mine, style: "techno").project
        #expect(song.tracks.first { $0.id == violin.id }?.studioSound == "violin-solo" && Self.heard(song, violin.id).isEmpty)
        // In a new song it plays the lead.
        #expect(!Self.heard(try Self.next(over: mine, words: "techno").project, violin.id).isEmpty)
    }

    /// "The same instruments" asks for the last song's band, whoever chose it.
    @Test func theSameInstrumentsAreTheLastSongs() throws {
        let first = try Self.jazz()
        let same = try Self.next(over: first, words: "a slow song with the same instruments").project
        for role in [TrackRole.harmony, .bass, .drums] { #expect(Self.sound(same, role) == Self.sound(first, role), "\(role)") }
        #expect(Self.chords(same) != Self.chords(first), "another song")
        // They are still the app's choice: the song after it gets a band of its own.
        let third = try Self.next(over: same, words: "techno").project
        #expect(Build84SecondSongTests.band(third) == Build84SecondSongTests.band(try Self.next(over: Self.fresh(), words: "techno").project))
    }

    // MARK: A whole song

    @Test func aWholeSongIsTheAppsButForWhatItsWordsName() throws {
        let song = try #require(try WholeSongPipeline.run(WholeSongBrief(text: "warm indie pop about the sea"), mode: .rules).draft).project
        #expect(AppMusic.wroteWhole(song) && AppMusic.choseKey(song) && AppMusic.choseTempo(song))
        #expect(ComposerStart(over: song) == ComposerStart(form: .free, keepsKey: false, keepsTempo: false))
        let named = try #require(try WholeSongPipeline.run(WholeSongBrief(text: "warm indie pop at 97 BPM"), mode: .rules).draft).project
        #expect(named.bpm == 97 && AppMusic.wroteWhole(named) && !AppMusic.choseTempo(named))
        #expect(ComposerStart(over: named).keepsTempo)
    }
}
