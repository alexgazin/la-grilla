import Foundation
import Testing
@testable import MusicDomain

/// 85 · Andrey, a handpan player and teacher: "The most important point is ghost notes, quiet strokes between the main ones. Swing must apply to
/// them and to the hi-hat too. A way to move the snare a little ahead of or behind the grid." The song's `DrumTouch` plays all three.
@Suite struct Build85GhostNotesTests {
    typealias Songs = Build84HandDrumsTests

    /// The offline composer's song for the words, on a new project.
    static func song(_ words: String, variation: Int = 0) throws -> Project { try Songs.song(words, variation: variation, packs: Songs.allPacks).project }

    /// Two bars of `beat` on its recorded kit over the demo's chords, with ids that never change.
    static func beat(_ name: String, touch: DrumTouch? = nil, kit: String? = nil) throws -> Project {
        let preset = try #require(BeatPreset.preset(name))
        var song = Project.demo()
        for index in song.tracks.indices { song.tracks[index].id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index + 1))! }
        song.feel = .natural
        song.sections[0].backing = SectionBacking()
        song.sections[0].backing?.swing = name.hasPrefix("jazz") ? 0.64 : nil
        song.patterns[1].drums = BeatDraft(preset, recordedKits: false).drumEvents()
        song.tracks[1].studioSound = kit ?? RecordedKits.kit(for: preset)
        song.drumTouch = touch
        return song
    }
    static func drums(_ project: Project, _ notes: [CompiledNote]? = nil) -> [CompiledNote] {
        let track = project.tracks.firstIndex { $0.role == .drums } ?? -1
        return (notes ?? Compiler.notes(project)).filter { $0.track == track && $0.pad >= 0 }
    }
    static func ghosts(_ project: Project, _ notes: [CompiledNote]? = nil) -> [CompiledNote] { drums(project, notes).filter(\.isGhost) }
    static func performed(_ project: Project) -> [CompiledNote] { PlaybackFeel.performed(project, range: 0..<project.length) }

    /// The share of sixteenths (or triplets) no stroke falls on and the quiet strokes a bar, in the parts of this energy.
    static func life(_ project: Project, _ energy: SectionEnergy = .normal) -> (empty: Double, soft: Double)? {
        let all = drums(project, performed(project)), kit = KitLoudness.of(HandDrums.kit(of: project))
        let grooves = DrumTouchPlayer.Grooves(drums(project), drums: project.tracks.firstIndex { $0.role == .drums } ?? -1, project: project)
        var steps = 0, places = 0, bars = 0, soft = 0
        for (index, section) in project.sections.enumerated() where section.backing?.resolvedEnergy == energy {
            // A groove of triplets has twelve places in a bar.
            let place = grooves.triplet[index] ? 320 : 240
            let hits = all.filter { $0.tick >= section.start - 30 && $0.tick < section.start + section.length - 30 }
            guard !hits.isEmpty else { continue }
            let levels = hits.map { kit.level($0.pad, $0.velocity)[0] }, loud = levels.sorted()[levels.count * 4 / 5]
            bars += section.length / barTicks; places += section.length / place; steps += Set(hits.map { ($0.tick - section.start + place / 2) / place }).count; soft += levels.filter { $0 < loud - 8 }.count
        }
        return bars == 0 ? nil : (1 - Double(steps) / Double(places), Double(soft) / Double(bars))
    }

    static func hash(_ notes: [CompiledNote]) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for n in notes { for value in [n.tick, n.duration, n.pitch, n.velocity, n.track, n.pad] { hash = (hash ^ UInt64(bitPattern: Int64(value))) &* 0x100_0000_01b3 } }
        return hash
    }

    // MARK: Old songs

    /// Written down from the build before this change: the compiled and the performed notes.
    @Test(arguments: [
        ("rock-beat", 12276784524775485876, 12223647941152106585), ("live-funk-1", 5808411630938318599, 4039269428590781838),
        ("world-maqsum", 9265484148825267802, 14003753472491100133), ("tabla-keherwa", 6087315307009653032, 2395467399631552977),
        ("acoustic-cajon-pop", 268638720821367871, 245790973943647482), ("jazz-brushes", 2667132021138328874, 2990238917493403389),
        ("house-classic", 8623212789846681242, 5347553522226893158), ("trap-dark", 4650436101825453024, 5681077634607804829),
        ("live-latin-1", 5384131773552903687, 6278533908784940114), ("boombap-classic", 14218469751885853189, 10822568257365136547),
    ] as [(String, UInt64, UInt64)])
    func aSongWithoutATouchPlaysAsBefore(_ name: String, _ written: UInt64, _ heard: UInt64) throws {
        let song = try Self.beat(name)
        #expect(Self.hash(Compiler.notes(song)) == written && Self.hash(Self.performed(song)) == heard, "\(name)")
        // A touch that asks for nothing is none, and one taken back leaves nothing behind.
        var touched = song
        touched.drumTouch = DrumTouch(snareOffset: 0)
        #expect(Compiler.notes(touched) == Compiler.notes(song))
        touched.drumTouch = DrumTouch(ghosts: 0.8, swing: 0.6, snareOffset: 12)
        #expect(Compiler.notes(touched) != Compiler.notes(song) && touched.patterns == song.patterns)
        touched.drumTouch = nil
        #expect(Compiler.notes(touched) == Compiler.notes(song) && Self.performed(touched) == Self.performed(song))
    }

    // MARK: Ghosts

    @Test(arguments: [
        ("live-funk-1", "kit-studio"), ("rock-beat", "kit-rock"), ("boombap-classic", "kit-lofi"), ("jazz-brushes", "kit-brushes"), ("acoustic-cajon-pop", "kit-cajon"),
        ("live-latin-1", "kit-hand-percussion"), ("live-latin-1", "kit-african"), ("world-maqsum", "kit-frame-drums"), ("tabla-keherwa", "kit-tabla"), ("rock-beat", "kit-guitar-body"),
    ])
    func ghostsLieUnderTheAccentsOfEveryKit(_ name: String, _ kit: String) throws {
        let song = try Self.beat(name, touch: DrumTouch(ghosts: 0.8), kit: kit), heard = Self.performed(song), loudness = KitLoudness.of(kit)
        let pads = try #require(InstrumentCatalog.entry(kit)?.kitPads), ghosts = Self.ghosts(song, heard), hands = GhostHands.on(kit, playing: Set(Self.drums(song).map(\.pad)))
        // The snare of a drummer; the slaps and open strokes of a hand.
        let main = Self.drums(song, heard).filter { note in !note.isGhost && (hands.map { !$0.low.contains(note.pad) && !$0.time.contains(note.pad) } ?? (note.pad == 1)) }
        #expect(ghosts.count >= 4 && !main.isEmpty && ghosts.allSatisfy { pads.contains($0.pad) && $0.pad != 4 || hands != nil && pads.contains($0.pad) }, "\(kit)")
        let loud = main.map { loudness.level($0.pad, $0.velocity) }
        for (recording, table) in loudness.levels.enumerated() {
            let accents = loud.map { $0[recording] }.sorted(), accent = accents[accents.count * 4 / 5]
            let depths = ghosts.filter { hands != nil || $0.pad == 1 }.map { accent - table[$0.pad][$0.velocity] }.sorted()
            guard !depths.isEmpty else { continue }
            #expect(depths[0] > 3 && (8...22).contains(depths[depths.count / 2]) && depths[depths.count - 1] < 30, "\(kit), recording \(recording): \(depths.map { ($0 * 10).rounded() / 10 })")
        }
        // Softer in the MIDI file as well.
        #expect((ghosts.map(\.velocity).max() ?? 127) < (main.map(\.velocity).max() ?? 0), "\(kit)")
    }

    @Test func theAmountChangesHowManyPlacesAreFilled() throws {
        for name in ["world-maqsum", "acoustic-cajon-pop", "rock-beat", "live-latin-1", "tabla-tintal"] {
            let counts = try [0.0, 0.3, 0.6, 1].map { Self.ghosts(try Self.beat(name, touch: DrumTouch(ghosts: $0))).count }
            #expect(counts[0] == 0 && counts[1] < counts[2] && counts[2] <= counts[3] && counts[3] > counts[1], "\(name): \(counts)")
        }
    }

    @Test func theSameSongPlaysTheSameAndNoTwoBarsDo() throws {
        let song = try Self.song("darbuka and oud")
        #expect(Compiler.notes(song) == Compiler.notes(song) && Self.performed(song) == Self.performed(song))
        let copy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(song))
        #expect(Compiler.notes(copy) == Compiler.notes(song))
        // The app never records a bar twice: the ghosts of a part differ from bar to bar.
        let bars = Dictionary(grouping: Self.ghosts(song)) { $0.tick / barTicks }.values.map { $0.map { "\($0.tick % barTicks):\($0.pad):\($0.velocity)" }.joined(separator: " ") }
        #expect(bars.count > 8 && Set(bars).count == bars.count)
    }

    @Test func nothingIsAddedWhereTheDrumsRest() throws {
        for words in ["rock", "cajon and guitar", "congas and handpan", "darbuka and oud"] {
            let song = try Self.song(words)
            var plain = song; plain.drumTouch = nil
            let written = Self.drums(plain).map(\.tick).sorted(), ghosts = Self.ghosts(song).map(\.tick)
            #expect(!ghosts.isEmpty && ghosts.allSatisfy { $0 > written[0] - 60 && $0 < written[written.count - 1] + 60 }, "\(words)")
            // No ghost in a silence of half a bar and more, a fill or a stop.
            for (one, next) in zip(written, written.dropFirst()) where next - one >= 9 * 240 { #expect(!ghosts.contains { $0 > one + 60 && $0 < next - 60 }, "\(words): \(one)") }
            for section in song.sections { if let transition = section.transition, transition.fill != nil || transition.stop != nil {
                let end = section.start + section.length
                #expect(!Self.ghosts(song).contains { $0.nudge == 0 && $0.tick >= end - transition.window * ppq && $0.tick < end - 30 }, "\(words): \(section.name)")
            } }
        }
    }

    /// The app's own choice leaves the strokes the musician programmed or played alone; an amount the musician sets is for all of them.
    @Test func yourOwnStrokesStayYours() throws {
        var song = try Self.song("cajon and guitar")
        #expect(AppMusic.choseGhosts(song))
        let track = try #require(song.tracks.firstIndex { $0.role == .drums }), section = try #require(song.sections.first { $0.length >= 4 * barTicks && $0.start > 0 })
        var mine = Pattern(length: section.length)
        mine.drums = (0..<section.length / 960).map { DrumEvent(tick: $0 * 960, pad: $0 % 2, velocity: 104) }
        BeatMachine.place(mine, on: track, section: section, in: &song)
        func ghosts() -> Int { Self.ghosts(song).filter { $0.tick >= section.start && $0.tick < section.start + section.length - 960 }.count }
        #expect(ghosts() == 0)
        // A copy opened from a link knows it too: ghosts in the app's parts, none in yours.
        let copy = try RemixLink.project(from: RemixLink.payload(song, author: nil)), theirs = Self.ghosts(copy)
        #expect(AppMusic.choseGhosts(copy) && !theirs.isEmpty && !theirs.contains { $0.tick >= section.start && $0.tick < section.start + section.length - 960 })
        song.drumTouch?.ghosts = 0.7
        #expect(!AppMusic.choseGhosts(song) && ghosts() > 0)
    }

    /// The one-tap track and the track builder write their beats themselves: they are the app's, and get the ghosts.
    @Test func quickTracksAndTheBuilderPlayThemToo() throws {
        let quick = try QuickTrack.make(from: ProjectTemplates.make(name: "Quick", bpm: QuickTrack.tempo(for: .funk, seed: 0), root: 0, minor: false, bars: QuickTrack.sectionBars, template: .empty), genre: .funk, seed: 0).project
        #expect(AppMusic.choseGhosts(quick) == (quick.drumTouch?.ghosts != nil) && AppMusic.ownBeats(quick).isEmpty)
        let draft = try PreparedTrackDraft.arrangedProject(brief: try TrackBrief().suggesting("cajon and acoustic guitar song"), name: "Draft")
        #expect(draft.drumTouch?.ghosts == 0.8 && !Self.ghosts(draft).isEmpty, "\(String(describing: draft.drumTouch))")
    }

    // MARK: The requests of the measurement

    /// Kits played by hand: the hand keeps moving. Before: 35 to 52 % of the sixteenths empty with 1.4 to 2.9 quiet strokes a bar (tabla 30 %).
    @Test(arguments: ["handpan ambient with frame drum", "darbuka and oud", "tabla and sitar", "cajon and guitar", "congas and handpan", "ethnic percussion, handpan, slow"])
    func aHandNeverStops(_ words: String) throws {
        let still = words.contains("ambient")
        for variation in 0..<3 {
            let song = try Self.song(words, variation: variation)
            #expect(song.drumTouch?.ghosts == (still ? 0.6 : 0.8), "\(words): \(String(describing: song.drumTouch))")
            for energy in [SectionEnergy.normal, .dense] {
                // Quiet music breathes: a third of the hands' places stays free.
                guard let life = Self.life(song, energy) else { continue }
                #expect(life.empty < (still ? 0.3 : 0.2) && life.soft >= 4, "\(words) \(variation) \(energy): \(life)")
            }
            var plain = song; plain.drumTouch = nil
            if let calm = Self.life(song, .calm), let written = Self.life(plain, .calm) { #expect(calm.empty < written.empty && calm.empty < 0.5, "\(words) \(variation), calm: \(calm), written \(written)") }
        }
    }

    /// A drummer with sticks taps between the back beats; how much is the style's.
    @Test(arguments: ["funk", "neo soul", "hip-hop, boom bap", "rock", "pop", "London jazz", "R&B", "reggae"])
    func aDrummerTapsBetweenTheBackbeats(_ words: String) throws {
        for variation in 0..<3 {
            let song = try Self.song(words, variation: variation)
            guard let life = Self.life(song) else { continue }
            var plain = song; plain.drumTouch = nil
            let before = try #require(Self.life(plain))
            #expect((0.1...0.6).contains(song.drumTouch?.ghosts ?? -1) && life.empty <= before.empty + 0.03 && (!Self.ghosts(song).isEmpty || before.soft > 8), "\(words) \(variation): \(before) -> \(life)")
            // A one drop and a rock beat of plain eighths live from their rests; the others keep a third of a bar at most.
            if words != "reggae" { #expect(life.empty < (words == "rock" ? 0.45 : 0.36), "\(words) \(variation): \(before) -> \(life)") }
        }
    }

    @Test(arguments: ["techno", "house", "trap", "drum and bass", "boom bap on an MPC", "synthwave", "хаус", "808 drum machine pop"])
    func machinesPlayNone(_ words: String) throws {
        for variation in 0..<2 {
            let song = try Self.song(words, variation: variation)
            #expect(song.drumTouch == nil && Self.ghosts(song).isEmpty, "\(words): \(String(describing: song.drumTouch)) on \(Songs.kit(song) ?? "-")")
        }
    }

    // MARK: Swing

    /// One ratio for the main strokes, the ghosts and the hats; on a beat already swung it is not applied twice.
    @Test(arguments: ["rock-beat", "live-funk-1", "acoustic-cajon-pop", "world-maqsum", "boombap-classic"], [0.5, 0.58, 0.66])
    func swingMovesGhostsAndHatsAlike(_ name: String, _ ratio: Double) throws {
        let song = try Self.beat(name, touch: DrumTouch(ghosts: 0.8, swing: ratio))
        func median(_ notes: [CompiledNote]) -> Double? {
            let off = notes.map { $0.tick % 480 }.filter { $0 > 190 && $0 < 380 }.sorted()
            return off.count < 3 ? nil : Double(off[off.count / 2]) / 480
        }
        let notes = Self.drums(song), hats = median(notes.filter { !$0.isGhost && $0.pad == 2 }), ghosts = median(notes.filter(\.isGhost)), main = median(notes.filter { !$0.isGhost })
        for place in [hats, ghosts, main].compactMap({ $0 }) { #expect(abs(place - ratio) < 0.035, "\(name) at \(ratio): \(place)") }
        #expect(ghosts != nil, "\(name)")
        // The beats stay where they are.
        var straight = song; straight.drumTouch?.swing = nil
        #expect(notes.filter { $0.tick % ppq == 0 }.count == Self.drums(straight).filter { $0.tick % ppq == 0 }.count)
    }

    @Test func theBandSwingsWithTheDrummer() throws {
        var song = try Self.beat("rock-beat", touch: DrumTouch(swing: 0.62))
        song.patterns[0].chords = [ChordEvent(tick: 0, duration: 240, chord: Chord(root: 0)), ChordEvent(tick: 240, duration: 720, chord: Chord(root: 7))]
        let chord = Compiler.notes(song).filter { $0.track == 0 && $0.tick > 0 && $0.tick < 480 }
        #expect(!chord.isEmpty && chord.allSatisfy { $0.tick == 298 }, "\(chord.map(\.tick))")
    }

    /// The feel leaves strokes alone that stand off the grid: a ghost goes with the hat beside it.
    @Test func theFeelMovesNoGhostAwayFromItsHat() throws {
        let song = try Self.beat("live-funk-1", touch: DrumTouch(ghosts: 1, swing: 0.6)), heard = Self.drums(song, Self.performed(song))
        for ghost in heard where ghost.isGhost && ghost.pad == 1 {
            if let hat = heard.filter({ $0.pad == 2 && abs($0.tick - ghost.tick) < 100 }).min(by: { abs($0.tick - ghost.tick) < abs($1.tick - ghost.tick) }) {
                #expect(abs(hat.tick - ghost.tick) <= 45, "\(ghost.tick) and \(hat.tick)")
            }
        }
    }

    // MARK: The snare

    @Test(arguments: [70.0, 120, 174], [-20.0, 15, 30])
    func theSnareMovesByMilliseconds(_ bpm: Double, _ offset: Double) throws {
        var song = try Self.beat("rock-beat"); song.bpm = bpm
        func snares(_ notes: [CompiledNote]) -> [CompiledNote] { Self.drums(song, notes).filter { $0.pad == 1 } }
        let before = snares(Compiler.notes(song)), heard = snares(Self.performed(song)), others = Self.drums(song).filter { $0.pad != 1 }
        song.drumTouch = DrumTouch(snareOffset: offset)
        let after = snares(Compiler.notes(song)), played = snares(Self.performed(song))
        #expect(!before.isEmpty && before.count == after.count && heard.count == played.count)
        func milliseconds(_ ticks: Int) -> Double { Double(ticks) / bpm / 960 * 60_000 }
        for (one, two) in zip(before, after) { #expect(abs(milliseconds(two.tick - one.tick) - offset) < 0.5, "\(bpm)") }
        // On top of the feel, which chose its place first.
        for (one, two) in zip(heard, played) { #expect(abs(milliseconds(two.tick - one.tick) - offset) < 0.5 && one.velocity == two.velocity, "\(bpm)") }
        #expect(Self.drums(song).filter { $0.pad != 1 } == others)
    }

    @Test func aSnareAheadOfTheStartPlaysOnIt() throws {
        var song = try Self.beat("rock-beat")
        song.patterns[1].drums = [DrumEvent(tick: 0, pad: 1, velocity: 110), DrumEvent(tick: 960, pad: 1, velocity: 110), DrumEvent(tick: barTicks, pad: 1, velocity: 110)]
        song.drumTouch = DrumTouch(snareOffset: -30)
        #expect(Self.drums(song).allSatisfy { $0.tick >= 0 } && Self.drums(song).contains { $0.pad == 1 && $0.tick == 0 })
        // A loop from the second bar: its first snare plays on the start, not before it and not never.
        let loop = PlaybackFeel.performed(song, range: barTicks..<song.length).filter { $0.track == 1 && $0.pad == 1 }
        #expect(loop.contains { $0.tick >= 0 && $0.tick < 40 } && loop.allSatisfy { $0.tick >= 0 }, "\(loop.map(\.tick))")
        var cache = MusicCompilationCache()
        #expect(cache.performedNotes(song).filter { $0.track == 1 }.count == Self.drums(song, Self.performed(song)).count)
    }

    // MARK: Playback, export, storage

    @Test func playbackAndEveryExportAgree() throws {
        for name in ["rock-beat", "world-maqsum", "acoustic-cajon-pop"] {
            let song = try Self.beat(name, touch: DrumTouch(ghosts: 0.7, swing: 0.6, snareOffset: 18))
            var cache = MusicCompilationCache()
            #expect(cache.notes(song) == Compiler.notes(song) && cache.performedNotes(song) == Self.performed(song), "\(name)")
            // The cache plays a new touch at once.
            var other = song; other.drumTouch?.ghosts = 0.2
            #expect(cache.notes(other) == Compiler.notes(other) && cache.notes(other) != cache.notes(song), "\(name)")
            other = song; other.drumTouch?.snareOffset = -10
            #expect(cache.notes(other) == Compiler.notes(other), "\(name)")
            // The MIDI file holds the ghosts, the swing and the snare where they play.
            let read = try MIDIFileImport.read(MIDIExporter.data(song)).project
            let imported = Compiler.notes(read).filter { note in read.tracks[note.track].role == .drums }.count
            #expect(imported == Self.drums(song).count, "\(name): \(imported)")
        }
    }

    @Test func theSettingTravelsWithTheSong() throws {
        let touch = DrumTouch(ghosts: 0.5, swing: 0.6, snareOffset: -12), song = try Self.beat("rock-beat", touch: touch), plain = try Self.beat("rock-beat")
        try song.validate()
        #expect(try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(song)).drumTouch == touch)
        // An old file has no such key, and none is written.
        #expect(!String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("drumTouch"))
        #expect(try RemixLink.project(from: RemixLink.payload(song, author: nil)).drumTouch == touch)
        #expect(try ProjectMerge.merge(base: plain, mine: plain, theirs: song).project.drumTouch == touch)
        #expect(RoomSchema.unregisteredKeys.isEmpty)
        #expect(try RoomApply.apply(RoomDiff.ops(from: plain, to: song), to: plain).project.drumTouch == touch)
        for wrong in [DrumTouch(ghosts: 1.2), DrumTouch(swing: 0.4), DrumTouch(swing: 0.8), DrumTouch(snareOffset: 31), DrumTouch(ghosts: .nan)] {
            var bad = plain; bad.drumTouch = wrong
            #expect(throws: (any Error).self) { try bad.validate() }
        }
        var history = History(), edited = plain
        try history.apply(&edited) { $0.drumTouch = touch }
        #expect(edited.drumTouch == touch && history.canUndo)
        history.undo(&edited)
        #expect(edited.drumTouch == nil && Compiler.notes(edited) == Compiler.notes(plain))
    }

    // MARK: Words

    @Test(arguments: [
        ("funk with ghost notes", DrumTouchWords.Ghosts.some), ("rock, no ghost notes", .none), ("lots of ghost notes on the snare", .many), ("a few ghost notes", .few),
        ("фанк с гоуст-нотами", .some), ("призрачные ноты на малом", .some), ("рок без призрачных нот", .none), ("без гоустов", .none), ("больше гоустов", .many), ("убери призрачные удары", .none),
    ])
    func theWordsNameTheGhosts(_ words: String, _ wish: DrumTouchWords.Ghosts) { #expect(DrumTouchWords(words).ghosts == wish, "\(words): \(DrumTouchWords(words))") }

    @Test(arguments: ["a song about a ghost", "ghost town, dark pop", "песня о призраке", "ambient, no drums", "straight-ahead jazz", "laid back pop", "swing jazz", "push the tempo", "расслабленный поп", "госпел"])
    func otherWordsNameNoTouch(_ words: String) { #expect(DrumTouchWords(words).isEmpty, "\(words): \(DrumTouchWords(words))") }

    @Test(arguments: [("laid back snare", 15.0), ("снейр с оттяжкой", 15), ("снэр чуть вперёд", -8), ("snare slightly behind the beat", 8), ("snare 20 ms late", 20), ("малый барабан на 12 мс раньше", -12), ("push the snare", -15)])
    func theWordsMoveTheSnare(_ words: String, _ offset: Double) { #expect(DrumTouchWords(words).snareOffset == offset, "\(words): \(DrumTouchWords(words))") }

    @Test func theWordsSetTheSwing() throws {
        #expect(DrumTouchWords("more swing").swing == .more && DrumTouchWords("больше свинга").swing == .more && DrumTouchWords("no swing").swing == .straight)
        #expect(DrumTouchWords("straight sixteenths").swing == .straight && DrumTouchWords("ровный бит").swing == .straight && DrumTouchWords("swing 62%").swing == .ratio(0.62))
        let song = try Self.song("funk with ghost notes, more swing, laid back snare")
        #expect((song.drumTouch?.ghosts ?? 0) >= 0.6 && (song.drumTouch?.swing ?? 0) >= 0.6 && song.drumTouch?.snareOffset == 15)
        #expect(try Self.song("cajon and guitar, no ghost notes").drumTouch == DrumTouch(ghosts: 0))
        #expect(try Self.song("кахон и гитара, без гоустов").drumTouch == DrumTouch(ghosts: 0))
        #expect((try Self.song("house with ghost notes").drumTouch?.ghosts ?? 0) >= 0.6)
    }

    /// The same words typed for an open song change its touch and nothing else, in one step that Undo takes back.
    @Test(arguments: [("add ghost notes", DrumTouch(ghosts: 0.6)), ("добавь гоусты", DrumTouch(ghosts: 0.6)), ("снейр с оттяжкой", DrumTouch(snareOffset: 15)), ("snare slightly ahead", DrumTouch(snareOffset: -8)),
                      ("no ghost notes and snare 10 ms late", DrumTouch(ghosts: 0, snareOffset: 10))])
    func typedForAnOpenSong(_ words: String, _ touch: DrumTouch) throws {
        let song = try Self.beat("rock-beat")
        #expect(AssistantRoute.route(words, project: song, selectedSectionID: nil) == .claudeMix, "\(words)")
        let input = MixWordsTask.Input(text: words, project: song, language: "en")
        let plan = try #require(MixWordsTask.offlinePlan(input)), result = try MixWordsTask.result(plan, input: input).output
        #expect(result.project.drumTouch == touch && result.project.patterns == song.patterns && result.project.tracks == song.tracks, "\(words): \(String(describing: result.project.drumTouch))")
        #expect(plan.actions.allSatisfy { $0.kind == "setDrumTouch" && !$0.describe(in: song).contains("setDrumTouch") })
    }

    /// A song that goes on keeps the touch the musician set; a new one gets its own.
    @Test func theNextSongGetsItsOwnTouch() throws {
        var first = try Self.song("darbuka and oud")
        first.drumTouch = DrumTouch(ghosts: 0.3, swing: 0.6, snareOffset: 9)
        var brief = BackingBrief(style: "techno", mood: "", keepKeyAndTempo: false, form: .free); brief.installedPacks = Songs.allPacks
        let next = try DrumPhrases.$current.withValue(try Build80SoundTests.phrases()) { try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: first), brief: brief, project: first) }.project
        #expect(next.drumTouch == nil, "\(String(describing: next.drumTouch))")
    }

    // MARK: The controls

    /// The swing control starts where the drums are, and the search field opens the controls by their names.
    @Test func theControlsStartFromTheSongAndAreFound() throws {
        #expect(try DrumTouch.writtenSwing(of: Self.beat("house-classic")) == 0.5)
        let shuffled = try #require(try DrumTouch.writtenSwing(of: Self.beat("jazz-brushes")))
        #expect((0.6...0.7).contains(shuffled), "\(shuffled)")
        // A beat of swung sixteenths, as the beat machine writes it.
        var draft = BeatDraft(try #require(BeatPreset.preset("house-classic")), recordedKits: false)
        for step in 0..<16 { draft.set(pad: 2, step: step, .normal) }
        draft.swing = 0.58
        var song = try Self.beat("house-classic")
        song.patterns[1].drums = draft.drumEvents()
        #expect(abs((DrumTouch.writtenSwing(of: song) ?? 0) - 0.58) < 0.02, "\(String(describing: DrumTouch.writtenSwing(of: song)))")
        song.patterns[1].drums = []
        #expect(DrumTouch.writtenSwing(of: song) == nil, "No drums")
        for words in ["ghost notes", "призрачные ноты", "swing", "свинг", "снейр", "snare"] { #expect(CommandMatcher.rank(words).first?.command == .drumTouch, "\(words)") }
        #expect(CommandMatcher.rank("грув").first?.command == .grooves && CommandMatcher.rank("human feel").first?.command == .backingFeel)
    }

    // MARK: The independent check of the first version

    /// Four bars of kick, back beat and straight eighths; `more` is added to them.
    static func eighths(kit: String = "kit-rock", backbeat: [Int] = [104, 104], _ more: [DrumEvent] = [], touch: DrumTouch? = nil) throws -> Project {
        var song = try beat("rock-beat", touch: touch, kit: kit)
        let bars = song.patterns[1].length / barTicks
        var hits = more
        for bar in 0..<bars {
            let start = bar * barTicks
            for n in 0..<2 {
                hits.append(DrumEvent(tick: start + n * 1920, pad: 0, velocity: 104))
                hits.append(DrumEvent(tick: start + 960 + n * 1920, pad: 1, velocity: backbeat[(bar * 2 + n) % backbeat.count]))
            }
            for n in 0..<8 { hits.append(DrumEvent(tick: start + n * 480, pad: 2, velocity: 92)) }
        }
        song.patterns[1].drums = hits.sorted { $0.tick < $1.tick }
        return song
    }

    /// A flam, a pick-up or one turn in triplets does not swing the ghosts of a straight part.
    @Test func strayStrokesSwingNoGhost() throws {
        let flam = [DrumEvent(tick: 850, pad: 1, velocity: 70)], turn: [DrumEvent] = [160, 320, 640, 800].map { DrumEvent(tick: barTicks + $0, pad: 6, velocity: 90) }
        for stray in [flam, turn] {
            let ghosts = Self.ghosts(try Self.eighths(stray, touch: DrumTouch(ghosts: 1))), off = ghosts.map { $0.tick % 480 }.filter { $0 > 120 && $0 < 400 }
            #expect(off.count > 5 && off.allSatisfy { abs($0 - 240) < 30 }, "\(off)")
        }
        #expect(DrumTouchPlayer.Grooves.settled([370], of: 104, span: 480) == nil && DrumTouchPlayer.Grooves.settled([210, 250, 310, 360], of: 20, span: 480) == nil)
        #expect(DrumTouchPlayer.Grooves.settled([285, 290, 280, 288, 360], of: 40, span: 480) == 288.0 / 480)
        // The control stands at "Straight" there too.
        #expect(DrumTouch.writtenSwing(of: try Self.eighths([DrumEvent(tick: 850, pad: 1, velocity: 70)])) == 0.5)
        for words in ["конги и бас", "джембе и маримба", "classic rock 120 bpm"] {
            let song = try Self.song(words)
            var plain = song; plain.drumTouch = nil
            for section in song.sections {
                func inside(_ notes: [CompiledNote]) -> [Int] { notes.filter { $0.tick >= section.start && $0.tick < section.start + section.length }.map { $0.tick % 480 }.filter { $0 > 200 && $0 < 380 } }
                let written = inside(Self.drums(plain)), count = Self.drums(plain).filter { $0.tick >= section.start && $0.tick < section.start + section.length }.count
                guard section.backing?.swing == nil, written.count * 12 < count, written.filter({ $0 > 270 }).count < 4 else { continue }
                let late = inside(Self.ghosts(song)).filter { Double($0 - 240) / 960 * 60_000 / song.bpm > 20 }
                #expect(late.count < 2, "\(words) \(section.name): \(late)")
            }
        }
    }

    /// Every tap lies clearly under the ordinary back beats of its part, not only under the loudest hits.
    @Test(arguments: ["kit-studio", "kit-rock", "kit-brushes", "kit-lofi"], [[86, 86, 86, 112], [96, 90], [104, 118]])
    func theBackbeatStandsOut(_ kit: String, _ backbeat: [Int]) throws {
        let song = try Self.eighths(kit: kit, backbeat: backbeat, touch: DrumTouch(ghosts: 0.8)), heard = Self.drums(song, Self.performed(song)), loudness = KitLoudness.of(kit)
        let main = heard.filter { $0.pad == 1 && !$0.isGhost }, ghosts = heard.filter { $0.pad == 1 && $0.isGhost }
        #expect(ghosts.count >= 3)
        for table in loudness.levels {
            let accents = main.map { table[1][$0.velocity] }.sorted(), near = ghosts.map { accents[accents.count / 2] - table[1][$0.velocity] }.min() ?? 0
            #expect(near >= 6, "\(kit) \(backbeat): \(near) dB")
        }
    }

    @Test(arguments: ["classic rock 120 bpm", "soft rock ballad", "swing ballad 72 bpm", "соул, снейр с оттяжкой"])
    func theBackbeatStandsOutInSongs(_ words: String) throws {
        let song = try Self.song(words), loudness = KitLoudness.of(HandDrums.kit(of: song)), heard = Self.drums(song, Self.performed(song)).filter { $0.pad == 1 }
        var close = 0, all = 0
        for section in song.sections {
            let inside = heard.filter { $0.tick >= section.start - 30 && $0.tick < section.start + section.length - 30 }
            let main = inside.filter { !$0.isGhost && [4, 12].contains(($0.tick + 60) / 240 % 16) }.map { loudness.level(1, $0.velocity)[0] }.sorted()
            guard main.count >= 3 else { continue }
            for ghost in inside where ghost.isGhost { all += 1; if main[main.count / 2] - loudness.level(1, ghost.velocity)[0] < 6 { close += 1 } }
        }
        #expect(all > 10 && close * 20 <= all, "\(words): \(close) of \(all)")
    }

    /// The offset and the swing move strokes in time and change no loudness, on a hand drum as well.
    @Test(arguments: ["world-maqsum", "acoustic-cajon-pop", "live-latin-1", "tabla-keherwa"])
    func theSnareAndTheSwingChangeNoLoudness(_ name: String) throws {
        let song = try Self.beat(name)
        func velocities(_ touch: DrumTouch?) -> [Int] { var other = song; other.drumTouch = touch; return Self.drums(other, Self.performed(other)).map { $0.pad * 1000 + $0.velocity }.sorted() }
        #expect(velocities(DrumTouch(snareOffset: 1)) == velocities(nil), "\(name)")
        // The humaniser's own drift of a step or two may fall elsewhere once the grid is another.
        for (a, b) in zip(velocities(DrumTouch(swing: 0.52)), velocities(nil)) { #expect(abs(a - b) <= 8, "\(name)") }
    }

    /// A song made from a performance holds the strokes as they were heard: they are not touched twice.
    @Test func aPerformancePlaysItsTouchOnce() throws {
        for words in ["funk", "congas and handpan"] {
            var song = try Self.song(words)
            song.drumTouch = DrumTouch(ghosts: 0.8, swing: 0.6, snareOffset: 20); song.performanceTake = nil
            let section = song.sections[1], seconds = Double(section.length) / 960 * 60 / song.bpm
            let take = PerformanceTake(source: PerformanceTake.source(of: song), sampleRate: 48_000, durationFrames: UInt64(seconds * 48_000), events: [PerformanceEvent(frame: 0, kind: .section, sectionID: section.id)])
            let made = try PerformanceTimeline.arrangement(take), heard = try PerformanceTimeline.notes(take)
            func strokes(_ notes: [CompiledNote]) -> [Int] { Self.drums(song, notes).filter { $0.tick < section.length }.map { $0.tick * 100 + $0.pad }.sorted() }
            #expect(made.drumTouch == nil && strokes(Compiler.notes(made)) == strokes(heard), "\(words)")
        }
        // The chords of the take swing with its drums.
        var song = try Self.eighths(touch: DrumTouch(swing: 0.62))
        song.patterns[0].chords = [ChordEvent(tick: 0, duration: 240, chord: Chord(root: 0)), ChordEvent(tick: 240, duration: 720, chord: Chord(root: 7))]
        #expect(DrumTouchPlayer.swung(song.patterns[0].chords, in: song).map(\.tick) == [0, 298])
        song.drumTouch = nil
        #expect(DrumTouchPlayer.swung(song.patterns[0].chords, in: song) == song.patterns[0].chords)
    }

    /// "None" adds nothing and takes away only the taps of a recorded drummer, little by little; a hand drum's cycle and your own strokes stay.
    @Test func noGhostsLeaveTheBeat() throws {
        func count(_ song: Project, _ amount: Double?) -> Int { var other = song; other.drumTouch = DrumTouch(ghosts: amount); return Self.drums(other).filter { !$0.isGhost || $0.fileVelocity != nil && amount == nil }.count }
        for words in ["solo darbuka", "кахон и акустическая гитара", "congas and handpan"] {
            let song = try Self.song(words)
            #expect(count(song, 0) == count(song, nil), "\(words)")
        }
        let funk = try Self.song("P-funk with slap bass and clavinet")
        func taps(_ amount: Double) -> Int { var other = funk; other.drumTouch = DrumTouch(ghosts: amount); return Self.drums(other).filter { $0.pad == 1 }.count }
        #expect(taps(0) < taps(0.05) && taps(0.05) < taps(0.15), "\(taps(0)) \(taps(0.05)) \(taps(0.15))")
        // A soft tap the musician programmed.
        let mine = try Self.eighths([DrumEvent(tick: 1680, pad: 1, velocity: 40)])
        #expect(AppMusic.programmedBeats(mine).count == 1 && count(mine, 0) == count(mine, nil))
    }

    /// The files for other programs hold quiet strokes, whatever layer of this app's recordings a ghost needs.
    @Test(arguments: ["конги и бас", "поп-песня с пианино", "solo darbuka", "funk"])
    func ghostsAreQuietInTheMIDIFile(_ words: String) throws {
        let song = try Self.song(words), notes = Self.drums(song), hands = GhostHands.on(HandDrums.kit(of: song), playing: Set(notes.map(\.pad)))
        var ratios: [Double] = []
        for section in song.sections {
            let inside = notes.filter { $0.tick >= section.start && $0.tick < section.start + section.length }
            let main = inside.filter { note in !note.isGhost && (hands.map { !$0.low.contains(note.pad) && !$0.time.contains(note.pad) } ?? (note.pad == 1)) }.map(\.velocity).sorted()
            guard main.count > 3 else { continue }
            ratios += inside.filter { $0.isGhost && (hands != nil || $0.pad == 1) }.map { Double($0.fileVelocity ?? $0.velocity) / Double(main[main.count * 4 / 5]) }
        }
        ratios.sort()
        #expect(ratios.count > 10 && ratios[ratios.count / 2] < 0.6 && ratios.filter { $0 >= 0.7 }.count * 20 <= ratios.count, "\(words): \(ratios.count) \(ratios.last ?? 0)")
        // What the file holds.
        let read = try MIDIFileImport.read(MIDIExporter.data(song)).project
        func sorted(_ notes: [CompiledNote], _ velocity: (CompiledNote) -> Int) -> [Int] { notes.map { $0.tick * 100_000 + $0.pitch * 200 + velocity($0) }.sorted() }
        #expect(sorted(Self.drums(read), \.velocity) == sorted(notes) { $0.fileVelocity ?? $0.velocity }, "\(words)")
    }

    /// Half-time beats and live drums over an electronic style have a drummer too.
    @Test(arguments: [("half-time rock", 0.25), ("half-time funk", 0.25), ("полтайма, рок", 0.25), ("live drum and bass with acoustic drums", 0.45), ("synthwave with live drums", 0.45), ("house with live percussion", 0.45)])
    func everyDrummerPlaysGhosts(_ words: String, _ amount: Double) throws {
        let song = try Self.song(words)
        #expect(song.drumTouch?.ghosts == amount && !Self.ghosts(song).isEmpty, "\(words): \(String(describing: song.drumTouch)) on \(Songs.kit(song) ?? "-")")
    }

    /// A song with a swing of its own: "more swing" changes that one, and an edit of the strokes that nobody hears is not called heard.
    @Test func moreSwingIsHeardOverTheSongsOwn() throws {
        let song = try Self.beat("live-funk-1", touch: DrumTouch(swing: 0.62)), section = song.sections[0].id
        for (words, swing) in [("more swing on the drums", 0.67), ("меньше свинга", 0.56), ("no swing on the drums", 0.5)] {
            #expect(AssistantRoute.route(words, project: song, selectedSectionID: section) == .claudeMix, "\(words)")
            let input = MixWordsTask.Input(text: words, project: song, language: "en"), plan = try #require(MixWordsTask.offlinePlan(input))
            let touched = try MixWordsTask.result(plan, input: input).output.project
            #expect(touched.drumTouch?.swing == swing && SongEditDiff.audible(before: song, after: touched), "\(words): \(String(describing: touched.drumTouch))")
        }
        let edited = try SongEditor.apply(SongEditParser.plan("more swing on the drums", project: song, selectedSectionID: section), to: song)
        #expect(edited.patterns != song.patterns && !SongEditDiff.audible(before: song, after: edited))
        var plain = song; plain.drumTouch = nil
        #expect(AssistantRoute.route("more swing on the drums", project: plain, selectedSectionID: section) == .localEdit)
    }

    /// The snare of the bar after a loop, ahead of its beat, is not heard in the loop: live playback plays what the export holds.
    @Test func aLoopEndsBeforeTheNextSnare() throws {
        var song = try Self.beat("rock-beat", touch: DrumTouch(snareOffset: -30))
        song.patterns[1].drums = (0..<song.patterns[1].length / 960).map { DrumEvent(tick: $0 * 960, pad: 1, velocity: 110) }
        for feel in [FeelLevel.natural, FeelLevel.none] {
            song.feel = feel
            var cache = MusicCompilationCache()
            let live = cache.performedNotes(song, loopStart: 0, loopEnd: barTicks).filter { $0.track == 1 && $0.tick < barTicks }.map(\.tick)
            #expect(live.count == 4 && live == PlaybackFeel.performed(song, range: 0..<barTicks).filter { $0.track == 1 }.map(\.tick), "\(live)")
            // The whole song has them all again.
            #expect(cache.performedNotes(song).filter { $0.track == 1 }.count == song.patterns[1].drums.count)
        }
    }

    @Test(arguments: [
        ("turn off ghost notes", DrumTouchWords.Ghosts.none), ("ghost notes off", .none), ("отключи призрачные ноты", .none), ("гоусты не нужны", .none), ("I don't want ghost notes", .none), ("no ghosts on the snare", .none),
        ("без гостов", .none), ("sparse drums, no ghosts", .none), ("no more ghost notes", .none), ("ghost notes at 80%", .amount(0.8)), ("призрачные ноты 30%", .amount(0.3)), ("not too many ghost notes", .few),
        ("слишком много гоустов", .few), ("не слишком много гоустов", .few), ("not enough ghost notes", .many), ("не забудь гоусты", .some), ("не хватает призрачных нот", .many), ("добавь гоустов на снейр", .some),
        ("гоустов побольше", .many), ("ghost notes on the off beat", .some),
    ])
    func refusalsAndAmounts(_ words: String, _ wish: DrumTouchWords.Ghosts) { #expect(DrumTouchWords(words).ghosts == wish, "\(words): \(DrumTouchWords(words))") }

    /// What the touch cannot do, or was told to leave, is not turned into something else.
    @Test(arguments: [
        "don't remove the ghost notes", "не убирай призрачные ноты", "make the ghost notes quieter", "призрачные ноты потише", "late night lofi with soft snare", "early 90s boom bap with crunchy snare", "late 70s funk with tight snare",
        "поздний вечер и мягкий снейр", "the snare comes in later", "снейр вступает позже", "bring the snare forward in the mix", "push the snare up", "верни снейр назад", "snare roll to push into the chorus",
        "swing ballad 72 bpm", "jazz swing 66 bpm", "свинг 70 bpm", "джазовый свинг", "electro swing", "straight from the 80s", "a song about ghosts",
    ])
    func theseWordsSetNoTouch(_ words: String) { #expect(DrumTouchWords(words).isEmpty, "\(words): \(DrumTouchWords(words))") }

    /// The loudness of the ghosts is no setting: the whole song is not turned down for it, the words go to Claude.
    @Test(arguments: ["make the ghost notes quieter", "призрачные ноты потише"])
    func quieterGhostsAreNoQuieterSong(_ words: String) throws {
        let song = try Self.beat("rock-beat"), read = MixWords.understand(words, project: song)
        #expect(read.actions.isEmpty && read.unknown.count == 1 && AssistantRoute.route(words, project: song, selectedSectionID: nil) != .claudeMix, "\(words): \(read)")
    }

    @Test func theSnareGoesTheWayTheWordsSay() throws {
        for words in ["no laid back snare", "снейр не назад", "don't push the snare", "snare on the grid", "снейр ровно по сетке"] { #expect(DrumTouchWords(words).snareOffset == 0, "\(words): \(DrumTouchWords(words))") }
        for (words, start, end) in [("the snare is too late", 15.0, 5.0), ("снейр слишком поздно", 0, -10), ("the snare is too far behind", 25, 15), ("snare is too early", -20, -10), ("the snare is not late enough", 10, 20), ("pull the snare back", 0, 15)] {
            let touch = DrumTouchWords(words).applied(to: DrumTouch(snareOffset: start), automatic: nil, written: nil)
            #expect(touch.snareOffset == end, "\(words): \(DrumTouchWords(words)) \(touch)")
        }
        // Typed for an open song: back on the grid, and the setting is gone.
        let song = try Self.beat("rock-beat", touch: DrumTouch(snareOffset: 15)), input = MixWordsTask.Input(text: "no laid back snare", project: song, language: "en")
        let plan = try #require(MixWordsTask.offlinePlan(input))
        #expect(try MixWordsTask.result(plan, input: input).output.project.drumTouch == nil && plan.actions.map { $0.describe(in: song) } == [NSLocalizedString("Snare on the grid", comment: "")])
    }

    @Test func swingOnTheGhostsAndTheHats() throws {
        for words in ["swing on ghost notes and hi-hat", "свинг на гоустах и хэте", "свинг на призрачные ноты и хай-хэт"] {
            let read = DrumTouchWords(words)
            #expect(read.swing == .some && read.ghosts == .some && read.isWhole, "\(words): \(read)")
            // The ghosts a song has stay as many as they are.
            let song = try Self.beat("world-maqsum", touch: DrumTouch(ghosts: 0.8)), input = MixWordsTask.Input(text: words, project: song, language: "en")
            #expect(AssistantRoute.route(words, project: song, selectedSectionID: nil) == .claudeMix)
            #expect(try MixWordsTask.result(#require(MixWordsTask.offlinePlan(input)), input: input).output.project.drumTouch == DrumTouch(ghosts: 0.8, swing: 0.6), "\(words)")
        }
        #expect(DrumTouchWords("not straight, swing it").swing == .some && DrumTouchWords("не ровный бит").swing == .some && DrumTouchWords("less swing").swing == .less)
        #expect(DrumTouchWords("no swing and no ghost notes").ghosts == DrumTouchWords.Ghosts.none && DrumTouchWords("без призрачных нот и свинга").swing == .straight)
        #expect(DrumTouchWords("ghost notes 40%, swing 58%").ghosts == .amount(0.4) && DrumTouchWords("swing 58% with ghost notes at 40%").swing == .ratio(0.58))
        for (words, bpm) in [("swing ballad 72 bpm", 72.0), ("jazz swing 66 bpm", 66)] {
            let song = try Self.song(words)
            #expect(song.drumTouch?.swing == nil && song.bpm == bpm, "\(words): \(String(describing: song.drumTouch))")
        }
        #expect(try Self.song("late night lofi with soft snare").drumTouch?.snareOffset == nil && Self.song("early 90s boom bap with crunchy snare").drumTouch?.snareOffset == nil)
    }
}
