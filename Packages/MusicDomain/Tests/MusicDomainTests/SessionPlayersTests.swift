import Testing
import Foundation
@testable import MusicDomain

/// 60 · Session players 2.0 (group R, architect A7 and B2): intensity raises velocity and density,
/// complexity raises syncopation, fills land only at phrase ends, room for the vocal thins under sung
/// spans and answers in the gaps, the bass locks to the kick, "Make notes" keeps the sound, and every
/// classic or neutral song compiles exactly as before.
@Suite struct SessionPlayersTests {
    static let step = barTicks / 16

    /// D minor, 16 bars in two 8-bar parts, a chord a bar (Dm B♭ F C), a bass track and a one-bar
    /// beat: kick on 1 and 3, snare on 2 and 4, eighth hats.
    static func song(texture: ChordTexture? = nil) throws -> Project {
        var project = Project(name: "Players", bars: 16)
        project.bpm = 96; project.keyRoot = 2; project.minor = true
        project.tracks.append(Track(role: .bass))
        project.sections = [MusicDomain.Section(name: "Verse", start: 0, length: 8 * barTicks), MusicDomain.Section(name: "Chorus", start: 8 * barTicks, length: 8 * barTicks)]
        let chords = [Chord(root: 2, quality: .minor), Chord(root: 10), Chord(root: 5), Chord(root: 0)]
        project.patterns[0].chords = (0..<16).map { ChordEvent(tick: $0 * barTicks, chord: chords[$0 % 4]) }
        for bar in 0..<16 {
            for position in [0, 8] { project.patterns[1].drums.append(DrumEvent(tick: bar * barTicks + position * step, pad: 0, velocity: 110)) }
            for position in [4, 12] { project.patterns[1].drums.append(DrumEvent(tick: bar * barTicks + position * step, pad: 1, velocity: 104)) }
            for position in stride(from: 0, to: 16, by: 2) { project.patterns[1].drums.append(DrumEvent(tick: bar * barTicks + position * step, pad: 2, velocity: 84)) }
        }
        if let texture { for index in project.sections.indices { project.sections[index].backing = SectionBacking(texture: texture) } }
        try project.validate()
        return project
    }

    static func with(_ players: SessionPlayers?, _ project: Project) -> Project {
        var copy = project
        for index in copy.sections.indices {
            var backing = copy.sections[index].backing ?? SectionBacking()
            backing.players = players
            copy.sections[index].backing = backing.stored
        }
        return copy
    }

    static func drums(_ notes: [CompiledNote]) -> [CompiledNote] { notes.filter { $0.track == 1 && $0.pad >= 0 } }
    static func bass(_ notes: [CompiledNote]) -> [CompiledNote] { notes.filter { $0.track == 2 } }
    static func keys(_ notes: [CompiledNote]) -> [CompiledNote] { notes.filter { $0.track == 0 } }
    static func mean(_ notes: [CompiledNote]) -> Double { notes.isEmpty ? 0 : Double(notes.map(\.velocity).reduce(0, +)) / Double(notes.count) }
    /// Kicks and snares off the quarter grid, per onset.
    static func syncopation(_ notes: [CompiledNote]) -> Double {
        let hits = notes.filter { [0, 1].contains($0.pad) && $0.velocity >= 60 }
        return hits.isEmpty ? 0 : Double(hits.filter { $0.tick % (barTicks / 4) != 0 }.count) / Double(hits.count)
    }

    // MARK: Classic

    @Test func classicAndNeutralSongsCompileExactlyAsBefore() throws {
        var songs = try GoldenSongs.templates().map(\.1)
        songs += [try Self.song(), try Self.song(texture: .arpeggio), try GoldenSongs.cycle()]
        songs += try Golden59.songs().map(\.project)
        let neutral = [SessionPlayers(), SessionPlayers(drums: .neutral, bass: .neutral, keys: .neutral),
                       SessionPlayers(vocalSpace: .strong), SessionPlayers(drums: PlayerAxes(room: true))]
        for song in songs {
            let plain = Compiler.notes(song)
            #expect(SessionPlayers.apply(plain, project: song) == plain)
            // Room for the vocal is neutral only where nobody sings (the 59 audio golden has a sung take).
            let sings = !AudioTrackEditing.vocalSpans(song).isEmpty
            for players in neutral where !(sings && (players.vocalSpace == .strong || players.drums?.room == true)) {
                let played = Self.with(players, song)
                #expect(Compiler.notes(played) == plain, "Neutral players play the classic notes")
            }
        }
        // The card's "Some" is classic; nothing neutral is stored.
        #expect(PlayerFillChoice.some.amount == nil && PlayerFillChoice(nil) == .some && PlayerFillChoice(.few) == .some)
        #expect(PlayerFillChoice(FillAmount.none) == .none && PlayerFillChoice.often.amount == .some)
        #expect(SessionPlayers(drums: .neutral).stored == nil && SessionPlayers(vocalSpace: .off).stored == nil)
        #expect(SessionPlayers(bassLocksKick: true).stored != nil)
        #expect(PlayerAxes.detent(0.5) == 3 && PlayerAxes.detent(1) == 5 && PlayerAxes.value(detent: 4) == 0.75 && PlayerAxes.detent(0.3) == 2)
    }

    // MARK: Intensity and complexity

    @Test func intensityRaisesVelocityAndDensity() throws {
        let song = try Self.song(texture: .pulse)
        func compile(_ intensity: Double) -> [CompiledNote] {
            Compiler.notes(Self.with(SessionPlayers(drums: PlayerAxes(intensity: intensity), bass: PlayerAxes(intensity: intensity), keys: PlayerAxes(intensity: intensity)), song))
        }
        let soft = compile(0), plain = compile(0.5), hard = compile(1)
        let backbeat = { (notes: [CompiledNote]) in Self.drums(notes).filter { [0, 1].contains($0.pad) } }
        #expect(Self.mean(backbeat(soft)) < Self.mean(backbeat(plain)) && Self.mean(backbeat(plain)) < Self.mean(backbeat(hard)), "Harder kicks and snares")
        #expect(Self.drums(soft).count < Self.drums(plain).count && Self.drums(plain).count < Self.drums(hard).count, "Thinner hats, then sixteenths")
        #expect(Self.mean(Self.bass(soft)) < Self.mean(Self.bass(hard)))
        #expect(Self.keys(soft).count < Self.keys(plain).count && Self.keys(plain).count < Self.keys(hard).count, "Calm and dense versions of the pulse")
        #expect(Self.drums(hard).contains { $0.pad == 9 && $0.tick == 8 * barTicks }, "A crash on the part's start")
        #expect(Self.drums(hard).contains { $0.pad == 3 }, "Open hats on upbeats")
        #expect(Self.bass(hard).count > Self.bass(plain).count, "Octave doubling on downbeats")
    }

    @Test func complexityRaisesSyncopationAndApproachNotes() throws {
        let song = try Self.song()
        func compile(_ complexity: Double) -> [CompiledNote] {
            Compiler.notes(Self.with(SessionPlayers(drums: PlayerAxes(complexity: complexity), bass: PlayerAxes(complexity: complexity), keys: PlayerAxes(complexity: complexity)), song))
        }
        let simple = compile(0), plain = compile(0.5), complex = compile(1)
        #expect(Self.syncopation(simple) <= Self.syncopation(plain) && Self.syncopation(plain) < Self.syncopation(complex))
        let ghosts = Self.drums(complex).filter { $0.pad == 1 && $0.velocity < 60 }
        #expect(!ghosts.isEmpty && ghosts.allSatisfy { (25...45).contains($0.velocity) }, "Ghost snares at 25–45")
        #expect(Self.bass(complex).count > Self.bass(plain).count, "Approach notes into each new root")
        #expect(Self.bass(complex).contains { $0.tick % barTicks == barTicks - barTicks / 8 })
        // Sevenths only in the scale: D minor has C over Dm and A over B♭.
        let scale = song.pitchClasses
        #expect(Self.keys(complex).count > Self.keys(plain).count)
        #expect(Self.keys(complex).allSatisfy { scale.contains($0.pitch % 12) })
        #expect(Self.keys(complex).contains { $0.tick == barTicks - barTicks / 8 }, "An anticipation an eighth before bar 2")
        // At 0 the bass holds one note a bar (one chord a bar here).
        #expect(Self.bass(simple).count == 16 && Self.bass(simple).allSatisfy { $0.tick % barTicks == 0 })
    }

    // MARK: Fills, kit, ghosts, the kick

    @Test func fillsLandOnlyAtPhraseEnds() throws {
        let song = try Self.song()
        let plain = Self.drums(Compiler.notes(song))
        for (amount, ends) in [(FillAmount.few, [8, 16]), (.some, [4, 8, 12, 16])] {
            let filled = Self.drums(Compiler.notes(Self.with(SessionPlayers(fills: FillSettings(amount: amount, complexity: 0.6)), song)))
            let changed = Set(filled.map { [$0.tick, $0.pad] }).symmetricDifference(Set(plain.map { [$0.tick, $0.pad] }))
            #expect(!changed.isEmpty)
            #expect(changed.allSatisfy { key in ends.contains { end in key[0] >= end * barTicks - barTicks / 4 && key[0] < end * barTicks } }, "\(amount): only the last beat of each phrase")
            #expect(filled.contains { (6...8).contains($0.pad) }, "A tom run at 0.6")
        }
        // "None" also keeps a part's transition from playing its fill.
        var transition = song
        transition.sections[0].transition = SectionTransition(fill: .toms, beats: 2)
        #expect(Self.drums(Compiler.notes(transition)).contains { (6...8).contains($0.pad) })
        let quiet = Self.with(SessionPlayers(fills: FillSettings(amount: FillAmount.none)), transition)
        #expect(!Self.drums(Compiler.notes(quiet)).contains { (6...8).contains($0.pad) })
    }

    @Test func kitPiecesGhostsAndTheKickLock() throws {
        let song = try Self.song()
        let pieces = Self.drums(Compiler.notes(Self.with(SessionPlayers(kitPieces: KitPiece.kick.pads + KitPiece.snare.pads), song)))
        #expect(!pieces.isEmpty && pieces.allSatisfy { [0, 1, 4, 5].contains($0.pad) })
        let ghosts = Self.drums(Compiler.notes(Self.with(SessionPlayers(ghostNotes: true), song)))
        #expect(ghosts.contains { $0.pad == 1 && $0.velocity < 60 })
        // Bass locked to a busier kick: every bass onset is a kick.
        let locked = Compiler.notes(Self.with(SessionPlayers(drums: PlayerAxes(complexity: 1), bassLocksKick: true), song))
        let kicks = Set(Self.drums(locked).filter { $0.pad == 0 }.map(\.tick))
        #expect(!Self.bass(locked).isEmpty && Self.bass(locked).allSatisfy { kicks.contains($0.tick) })
        #expect(Self.bass(locked).count > 16, "More than one bass note a bar, on the kicks")
    }

    // MARK: Room for the vocal

    @Test func roomForTheVocalThinsUnderSungSpansAndAnswersInGaps() throws {
        var song = try Self.song(texture: .pulse)
        song = Self.with(SessionPlayers(drums: PlayerAxes(intensity: 1), vocalSpace: .gentle), song)
        // The voice sings bars 1–3 and 5–6 of the verse (a two-bar gap at bar 4, then bars 7–8 free).
        let spans = [0..<(3 * barTicks), (4 * barTicks)..<(6 * barTicks)]
        let free = SessionPlayers.playedNotes(song, vocalSpans: [])
        let sung = SessionPlayers.playedNotes(song, vocalSpans: spans)
        func hats(_ notes: [CompiledNote], _ range: Range<Int>) -> [CompiledNote] { Self.drums(notes).filter { [2, 3].contains($0.pad) && range.contains($0.tick) } }
        #expect(Self.mean(hats(sung, spans[0])) < Self.mean(hats(free, spans[0])), "Softer hats under the voice")
        #expect(!Self.drums(sung).contains { note in note.pad == 9 && spans.contains { span in span.contains(note.tick) } }, "No crash under the voice")
        #expect(!Self.drums(sung).contains { note in note.pad == 3 && spans.contains { span in span.contains(note.tick) } }, "No open hats under the voice")
        #expect(Self.mean(Self.keys(sung).filter { spans[0].contains($0.tick) }) < Self.mean(Self.keys(free).filter { spans[0].contains($0.tick) }))
        #expect(Self.keys(sung).filter { spans[0].contains($0.tick) }.count < Self.keys(free).filter { spans[0].contains($0.tick) }.count, "One density step down")
        // Answers: keys pick up in the gap after bar 3, drums fill a beat there (gap of a bar).
        let gap = (3 * barTicks)..<(4 * barTicks)
        #expect(Self.keys(sung).filter { gap.contains($0.tick) && $0.duration < barTicks / 8 }.count >= 3, "A keys pickup in the gap")
        #expect(Self.drums(sung).contains { gap.contains($0.tick) && (6...8).contains($0.pad) } && !Self.drums(free).contains { (6...8).contains($0.pad) }, "A one-beat drum answer")
        // Without a voice (V's spans are a stub until then) the hook plays the free version.
        #expect(Self.drums(Compiler.notes(song)).filter { $0.pad == 9 }.count == Self.drums(free).filter { $0.pad == 9 }.count)
    }

    // MARK: Determinism and live = export

    @Test func playersAreDeterministicAndFragmentsMatch() throws {
        let song = Self.with(SessionPlayers(drums: PlayerAxes(complexity: 1, intensity: 0.75), bass: PlayerAxes(complexity: 0.75), keys: PlayerAxes(complexity: 1, intensity: 0.25),
                                            fills: FillSettings(amount: .many), ghostNotes: true, bassLocksKick: true), try Self.song(texture: .broken))
        let first = Compiler.notes(song), second = Compiler.notes(song)
        #expect(first == second)
        let range = (5 * barTicks)..<(11 * barTicks)
        let fragment = Compiler.notes(song, range: range)
        let cropped = first.compactMap { note -> CompiledNote? in
            let start = max(note.tick, range.lowerBound), end = min(note.tick + note.duration, range.upperBound)
            guard end > start else { return nil }
            var n = note; n.tick = start - range.lowerBound; n.duration = end - start; return n
        }.sorted { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick }
        #expect(fragment == cropped, "An exported fragment plays what the song plays there")
        // A copy of the song with new track ids plays its own dice, the same on every run.
        #expect(try ProjectDocument.decode(JSONEncoder().encode(song)) == song)
    }

    // MARK: Make notes

    @Test func makeNotesKeepsTheSound() throws {
        let base = try Self.song(texture: .arpeggio)
        let song = Self.with(SessionPlayers(drums: PlayerAxes(complexity: 1, intensity: 0.75), bass: PlayerAxes(complexity: 1), keys: PlayerAxes(complexity: 0.75),
                                            fills: FillSettings(amount: .some), bassLocksKick: true), base)
        let before = Compiler.notes(song)
        let ids = song.sections.map(\.id)
        var drums = song
        #expect(try SessionPlayers.freeze(.drums, sectionIDs: ids, in: &drums) == nil)
        #expect(Self.drums(Compiler.notes(drums)) == Self.drums(before), "The drum track now holds the drummer's notes")
        #expect(drums.sections.allSatisfy { $0.backing?.players?.drums == nil && $0.backing?.players?.fills == nil })
        var bass = drums
        let track = try #require(try SessionPlayers.freeze(.bass, sectionIDs: ids, in: &bass, trackName: "Bass · notes"))
        let index = try #require(bass.tracks.firstIndex { $0.id == track })
        let after = Compiler.notes(bass)
        #expect(Self.bass(after).isEmpty, "The bassist no longer plays from the chords")
        let key = { (note: CompiledNote) in [note.tick, note.pitch, note.velocity, note.duration] }
        let moved = after.filter { $0.track == index }.map(key).sorted { $0.lexicographicallyPrecedes($1) }
        #expect(moved == Self.bass(before).map(key).sorted { $0.lexicographicallyPrecedes($1) }, "The same notes on the note track")
        #expect(bass.sections.allSatisfy { $0.backing?.players?.frozen == [.bass] } && bass.tracks[index].name == "Bass · notes")
        var keys = bass
        _ = try SessionPlayers.freeze(.harmony, sectionIDs: [ids[0]], in: &keys)
        #expect(Self.keys(Compiler.notes(keys)).allSatisfy { $0.tick >= 8 * barTicks }, "The verse's keys are notes now; the chorus still plays")
        try keys.validate()
        // Nothing to freeze in an empty song.
        var empty = Project(name: "Empty", bars: 4)
        #expect(throws: PlayerFreezeError.nothingToPlay) { try SessionPlayers.freeze(.harmony, sectionIDs: empty.sections.map(\.id), in: &empty) }
    }

    // MARK: Turning them on

    @Test func wholeSongTurnsThePlayersOn() throws {
        var song = try Self.song()
        #expect(song.sections.allSatisfy { $0.backing?.players == nil }, "New songs are classic (D8)")
        #expect(SessionPlayers.turnOn(in: &song) == 2)
        try song.validate()
        #expect(song.sections.allSatisfy { $0.backing?.players == .band })
        #expect(SessionPlayers.band.makesRoom(.harmony) && SessionPlayers.band.fillAmount(.drums) == .few)
        #expect(song.requiredSchemaVersion == Project.currentSchemaVersion, "Players need no schema change")
        try SessionPlayers.update([song.sections[0].id], in: &song) { $0 = SessionPlayers() }
        #expect(song.sections[0].backing == nil, "Back to classic: nothing stored")
        var room = SessionPlayers()
        room.setRoom(true, for: .bass)
        #expect(room.makesRoom(.bass) && !room.makesRoom(.drums) && room.roomStrength(.bass) == .gentle)
        room.setFillAmount(.many, for: .harmony)
        #expect(room.fillAmount(.harmony) == .many && room.fillAmount(.drums) == nil)
    }
}
