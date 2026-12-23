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
                                    rhythm: "techno-warehouse", bass: "roots", texture: "stabs", energy: "full")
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
        try ScaleEditing.setScale(#require(ScaleCatalog.handpans.first { $0.id == "kurd" }), root: 2, in: &mine)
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

    /// "Add parts after mine" changed the key and the tempo of the parts that were there.
    @Test(arguments: ["", "techno"]) func addedPartsLeaveTheOthersAlone(_ words: String) throws {
        var song = try Self.ambient()
        // Room for more parts.
        while song.length > 24 * barTicks { try SectionEditing.delete(try #require(song.sections.last).id, in: &song) }
        song.normalizeSchema()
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

    @Test func anInstrumentTheWordsNameComesFirst() throws {
        var hang = try Self.jazz()
        try hang.setInstrument("hang", track: 0, chosen: true)
        for (words, id) in [("a rhodes ballad", "rhodes"), ("techno with a piano", "piano-v2"), ("flamenco with nylon guitar", "nylon-guitar-v2")] {
            #expect(Self.sound(try Self.next(over: hang, words: words).project, .harmony) == id, "\(words)")
        }
        #expect(Self.sound(try Self.next(over: hang, words: "jazz, no handpan").project, .harmony) != "hang")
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
