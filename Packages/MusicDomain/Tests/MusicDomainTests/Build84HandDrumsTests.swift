import Foundation
import Testing
@testable import MusicDomain

/// 84 · A musician asked for a fretless bass, an Iranian tombak, bowed strings and a late kanun without electronic beats, and got house and
/// pop steps on a rock kit. Hand drums the words name play on their own recordings, in cycles of their own (`HandDrums`).
@Suite struct Build84HandDrumsTests {
    static let english = "Riddle, Triangular Dream: fretless bass, Iranian tombak, bowed tension, late kanun, NO harp, NO R&B, NO distorted bass, NO electronic beats"
    static let russian = "Riddle, «Треугольный сон»: безладовый бас, иранский томбак, смычковое напряжение, поздний канун, NO harp, NO R&B, NO distorted bass, NO electronic beats"
    static let allPacks = Set(InstrumentCatalog.all.compactMap { $0.full?.packID })

    /// An answer with empty instruments and one ordinary beat in every part.
    static func answer(_ rhythm: String, drums: String = "") -> BackingPlan {
        func part(_ name: String, _ bars: Int, _ energy: String, _ symbols: [String]) -> BackingPlan.Part {
            BackingPlan.Part(name: name, bars: bars, chords: symbols.map { .init(symbol: $0, beats: 4) }, rhythm: rhythm, bass: "rootFifth", texture: "pad", energy: energy,
                             feel: "natural", strumHand: "normal", instrument: "")
        }
        var plan = BackingPlan(title: "Answer", tempo: 94, key: .init(root: "D", mode: "minor"), sections: [
            part("Intro", 4, "calm", ["Dm", "Bb"]), part("Verse", 8, "normal", ["Dm", "Bb", "F", "C"]), part("Chorus", 8, "dense", ["Gm", "Bb", "Dm", "C"]), part("Outro", 4, "calm", ["Dm"]),
        ], explanation: "Test")
        plan.instruments = .init(chords: "", bass: "", melody: "", drums: drums)
        return plan
    }

    /// The song of the words: the offline composer's, or `plan`'s.
    static func song(_ words: String, variation: Int = 0, packs: Set<String> = [], plan: BackingPlan? = nil, tempo: Int? = nil) throws -> ClaudeBacking.Result {
        let base = try ProjectTemplates.make(name: "Blank", bpm: 120, root: 0, minor: false, bars: 4, template: .empty)
        var brief = BackingBrief(style: words, mood: "", keepKeyAndTempo: false, form: .free, variation: variation)
        brief.installedPacks = packs
        var plan = plan ?? RulesBackingComposer.plan(brief, project: base)
        if let tempo { plan.tempo = tempo }
        return try DrumPhrases.$current.withValue(try Build80SoundTests.phrases()) { try ClaudeBacking.candidate(plan, brief: brief, project: base) }
    }
    static func kit(_ project: Project) -> String? { project.tracks.first { $0.role == .drums }?.studioSound }
    static func templates(_ project: Project) -> Set<String> { Set(Build80SoundTests.drums(project).map { $0.template ?? "-" }) }
    /// The drums as they sound: what the compiler plays, by bar.
    static func bars(_ project: Project) -> [Int: [CompiledNote]] {
        guard let track = project.tracks.firstIndex(where: { $0.role == .drums }) else { return [:] }
        return Dictionary(grouping: Compiler.notes(project).filter { $0.track == track }) { ($0.tick + 60) / barTicks }
    }
    /// The bar has `pads` on each of these sixteenths.
    static func has(_ bar: [CompiledNote], _ pads: Set<Int>, on steps: [Int]) -> Bool {
        steps.allSatisfy { step in bar.contains { pads.contains($0.pad) && abs(($0.tick + 60) % barTicks - 60 - step * ppq / 4) <= 60 } }
    }

    // MARK: Names

    @Test(arguments: [
        ("fretless bass, Iranian tombak", [HandDrums.Drum.tombak]), ("безладовый бас, иранский томбак", [.tombak]), ("persian percussion and violin", [.tombak]),
        ("handpan with darbuka and bendir", [.darbuka, .frame]), ("хэндпан с дарбукой", [.darbuka]), ("арабская песня, думбек", [.darbuka]), ("goblet drum groove", [.darbuka]),
        ("handpan and a daf", [.daf]), ("персидская песня с дафом", [.daf]), ("дойра и флейта", [.daf]),
        ("riq and handpan", [.riq]), ("рик и хэндпан", [.riq]), ("darbuka, riq", [.darbuka, .riq]),
        ("frame drum and handpan", [.frame]), ("handpan, frame drums", [.frame]), ("хэндпан и рамочный барабан", [.frame]), ("рамочные барабаны", [.frame]), ("шаманский бубен", [.frame]),
        ("ближневосточная перкуссия", [.darbuka]), ("Middle Eastern percussion", [.darbuka]),
        ("Celtic song with a bodhran", [.bodhran]), ("ирландская песня с боураном", [.bodhran]), ("bodhrán and fiddle", [.bodhran]),
    ])
    func theWordsNameTheirHandDrums(_ words: String, _ drums: [HandDrums.Drum]) {
        #expect(HandDrums.named(in: words) == drums, "\(words)")
        #expect(InstrumentRequest.plan(words)?.drums == HandDrums.kitID && InstrumentRequest.wantsRhythm(words), "\(words)")
    }

    @Test(arguments: ["pop song, no darbuka", "поп-песня без дарбуки", "без рамочных барабанов", "Rick Rubin rock", "Рик Рубин, рок", "daffodil pop", "зарубежный рок", "handpan and cajon", "rock drums", ""])
    func otherWordsNameNone(_ words: String) {
        #expect(HandDrums.named(in: words).isEmpty, "\(words)")
        #expect(HandDrums.wish(words: words, picked: nil, rhythms: ["pop-four"]) == nil, "\(words)")
    }

    @Test func theDrumNamedFirstChoosesTheKit() {
        #expect(HandDrums.asksForTabla("tabla and darbuka") && HandDrums.named(in: "tabla and darbuka").isEmpty)
        #expect(!HandDrums.asksForTabla("sitar and a tombak") && HandDrums.named(in: "sitar and a tombak") == [.tombak])
        #expect(HandDrums.wish(words: "sitar raga", picked: nil, rhythms: []) == HandDrums.Wish(kit: "kit-tabla"))
    }

    // MARK: Songs

    @Test(arguments: [english, russian, "Persian song with a daf", "арабская песня, дарбука и струнные", "handpan with a bendir", "рамочные барабаны и скрипка"], [0, 3, 6])
    func theDrumsOfTheWordsPlayTheirOwnCycles(_ words: String, _ variation: Int) throws {
        let project = try Self.song(words, variation: variation, packs: variation == 3 ? Self.allPacks : []).project
        try project.validate()
        let templates = Self.templates(project)
        #expect(Self.kit(project) == HandDrums.kitID, "\(words): \(Self.kit(project) ?? "-")")
        #expect(!templates.isEmpty && templates.isSubset(of: HandDrums.beats), "\(words): \(templates.sorted())")
        let bars = Self.bars(project)
        #expect(bars.count > 24 && !bars.values.contains { Self.has($0, [0], on: [0, 4, 8, 12]) }, "\(words): no four on the floor")
        #expect(Set(bars.values.map { bar in bar.map { "\((($0.tick + 60) % barTicks) / 120):\($0.pad)" }.sorted().joined(separator: " ") }).count > bars.count / 3, "\(words): the bars differ")
    }

    @Test(arguments: ["pop-four", "house-classic", "trap-classic", "rock-beat", "tabla-keherwa", "a beat the app does not know", "world-malfuf"])
    func anAnswersOrdinaryBeatGivesWayToThem(_ rhythm: String) throws {
        for (words, variation) in [(Self.english, 1), (Self.russian, 4)] {
            let project = try Self.song(words, variation: variation, plan: Self.answer(rhythm)).project
            #expect(Self.kit(project) == HandDrums.kitID && !Self.templates(project).isEmpty && Self.templates(project).isSubset(of: HandDrums.beats), "\(rhythm): \(Self.templates(project).sorted())")
            #expect(!Self.bars(project).values.contains { Self.has($0, [0], on: [0, 4, 8, 12]) }, "\(rhythm)")
            if rhythm == "world-malfuf" { #expect(Self.templates(project) == [rhythm], "a cycle of these drums stays as answered") }
        }
    }

    @Test func aKitOnlyTheAnswerPicksPlaysCyclesToo() throws {
        let project = try Self.song("a slow desert caravan", plan: Self.answer("pop-four", drums: "kit-frame-drums")).project
        #expect(Self.kit(project) == HandDrums.kitID && Self.templates(project).isSubset(of: HandDrums.beats) && !Self.templates(project).isEmpty)
        // A named kit wins over the answer's.
        #expect(HandDrums.wish(words: "rock song with a cajon", picked: "kit-frame-drums", rhythms: ["pop-four"]) == nil)
        // The answer's soft acoustic beat stays with a kit only the answer picked.
        var parts = Self.answer("acoustic-handpan-pulse").sections
        HandDrums.write(.init(kit: HandDrums.kitID, drums: [.darbuka], named: false), in: &parts, bpm: 90, variation: 0)
        #expect(parts.allSatisfy { $0.rhythm == "acoustic-handpan-pulse" })
        HandDrums.write(.init(kit: HandDrums.kitID, drums: [.darbuka]), in: &parts, bpm: 90, variation: 0)
        #expect(parts.allSatisfy { HandDrums.beats.contains($0.rhythm) })
    }

    @Test func noDrumsMeansNone() throws {
        for words in ["Persian strings, no drums", "персидские струнные, без ударных", "strings and no tombak, no drums"] {
            #expect(Self.bars(try Self.song(words, plan: Self.answer("pop-four")).project).isEmpty, "\(words)")
        }
        // The drum the same words name plays by hand, without a kit of sticks (`DrumWish.handsOnly`).
        for words in ["tombak and strings, no drums", "томбак и струнные, без ударных"] {
            let project = try Self.song(words, plan: Self.answer("pop-four")).project
            #expect(!Self.bars(project).isEmpty && Self.kit(project) == HandDrums.kitID && Self.templates(project).isSubset(of: HandDrums.beats), "\(words)")
        }
    }

    @Test func theTrackBuildersDraftPlaysThemAsWell() throws {
        for (words, kit) in [("make a house groove with a darbuka, 118 bpm", HandDrums.kitID), ("сделай хип-хоп бит с таблой, 90 bpm", HandDrums.tablaID)] {
            let brief = try #require(try TrackBrief.offlineCreationRequest(words))
            let project = try PreparedTrackDraft.arrangedProject(brief: brief, name: "Draft", sourcePrompt: words)
            #expect(Self.kit(project) == kit && Self.templates(project).allSatisfy(HandDrums.isCycle) && !Self.templates(project).isEmpty, "\(words): \(Self.templates(project))")
            #expect(!Self.bars(project).values.contains { Self.has($0, [0], on: [0, 4, 8, 12]) }, "\(words)")
            try project.validate()
        }
        let plain = try PreparedTrackDraft.arrangedProject(brief: try #require(try TrackBrief.offlineCreationRequest("make a house groove, 118 bpm")), name: "Draft", sourcePrompt: "make a house groove, 118 bpm")
        #expect(Self.templates(plain).allSatisfy { !HandDrums.isCycle($0) })
    }

    // MARK: Congas, bongos, a shaker

    /// "Djembe drum and handpan", «джембе барабан и флейта», "conga drums": the word after the name is the drum itself, not a drummer's kit beside it.
    @Test(arguments: [("djembe drum and handpan", "kit-african"), ("джембе барабан и флейта", "kit-african"), ("conga drums and piano", "kit-hand-percussion"), ("udu drum and handpan", "kit-frame-drums"),
                      ("tabla drums and flute", "kit-tabla"), ("cajon drum and guitar", "kit-cajon"), ("congas and drums, piano", nil), ("drum kit and darbuka, oriental rock", nil)] as [(String, String?)])
    func aDrumAfterItsNameIsTheSameDrum(_ words: String, _ kit: String?) {
        #expect(InstrumentRequest.instruments(in: words).first { $0.isKit }?.id == kit, "\(words)")
    }

    /// "Congas and piano" had no drums at all, "percussion and piano" the rock kit of a band the app picked.
    @Test(arguments: ["congas and piano", "конги и пианино", "bongos and nylon guitar", "бонго и акустическая гитара", "percussion and piano", "перкуссия и пианино", "handpan and congas", "ballad with congas"])
    func otherHandPercussionPlaysToo(_ words: String) throws {
        let cases: [(variation: Int, packs: Set<String>, plan: BackingPlan?)] = [(0, [], nil), (5, Self.allPacks, nil), (0, [], Self.answer("none")), (0, [], Self.answer("pop-four"))]
        for (variation, packs, plan) in cases {
            let project = try Self.song(words, variation: variation, packs: packs, plan: plan).project
            #expect(Self.kit(project) == HandDrums.percussionID && Self.bars(project).count > 8, "\(words) v\(variation): \(Self.kit(project) ?? "-"), \(Self.bars(project).count) bars")
        }
    }

    @Test func aShakerPlaysAloneOrBesideOtherDrums() throws {
        for words in ["shaker and acoustic guitar", "шейкер и гитара"] {
            for variation in [0, 3, 6] {
                let project = try Self.song(words, variation: variation).project, pads = Set(Self.bars(project).values.flatMap { $0.map(\.pad) })
                #expect(Self.kit(project) == HandDrums.percussionID && !pads.isEmpty && pads.isSubset(of: [3, 14]), "\(words) v\(variation): \(Self.kit(project) ?? "-") \(pads.sorted())")
            }
        }
        for (words, kit) in [("shaker, cajon and guitar", "kit-cajon"), ("shaker and a darbuka", HandDrums.kitID), ("шейкер и табла", HandDrums.tablaID)] {
            #expect(InstrumentRequest.instruments(in: words).filter(\.isKit).map(\.id) == [kit], "\(words)")
        }
    }

    @Test func refusingOneOfThemKeepsTheBeat() throws {
        let project = try Self.song("funk with a clavinet, no congas").project
        #expect(Self.bars(project).count > 8 && Self.kit(project) != HandDrums.percussionID, "\(Self.kit(project) ?? "-")")
        // «И» carries a refusal on, in the case «без» asks for.
        #expect(HandDrums.named(in: "песня без томбака и дарбуки").isEmpty && HandDrums.named(in: "песня без томбака, но с дарбукой") == [.darbuka])
        #expect(HandDrums.named(in: "without tombak and darbuka").isEmpty && HandDrums.named(in: "no tombak, a darbuka") == [.darbuka])
    }

    /// A part added to a song of hand drums plays a cycle of theirs, not a beat of another kit.
    @Test func anAddedPartKeepsTheSongsDrums() throws {
        for (words, prefix) in [("solo tabla", "tabla-"), ("Iranian tombak and strings", "world-")] {
            let project = try Self.song(words, plan: Self.answer("pop-four")).project
            for variation in 0..<3 {
                let input = ContinueTask.Input(project: project, variation: variation)
                let added = try #require(ContinueTask.offlinePlan(input)).sections.map(\.rhythm).filter { $0 != "none" }
                #expect(!added.isEmpty && added.allSatisfy { $0.hasPrefix(prefix) && HandDrums.isCycle($0) }, "\(words) v\(variation): \(added)")
            }
        }
    }

    // MARK: The band beside them

    @Test func theyBringTheInstrumentsTheyPlayWith() {
        for words in ["Persian song", "персидская песня", "Arabic music", "восточная музыка", "tombak, no electronic beats", "world music with a darbuka", "arabic ballad"] {
            #expect(StyleBand.band(for: words)?.id == "near-east", "\(words): \(StyleBand.band(for: words)?.id ?? "-")")
        }
        let band = StyleBand.nearEast
        #expect(band.chords.count == 3 && band.bass.count == 3 && band.lead.count == 3)
        for (sounds, role) in [(band.chords, TrackRole.harmony), (band.bass, .bass), (band.lead, .melody)] { #expect(sounds.allSatisfy { StyleBand.playable($0, role: role) }) }
        // A named style keeps its own band.
        #expect(StyleBand.band(for: "arabic trap")?.id == "trap" && StyleBand.band(for: "jazz with a darbuka")?.id == "jazz" && StyleBand.band(for: "world music")?.id == "world")
        #expect(StyleBand.band(for: "рэп восточного побережья")?.id != "near-east")
    }

    // MARK: Cycles

    @Test func everyBarIsWrittenOnTheKitsStrokes() throws {
        let kits = [false: try #require(InstrumentCatalog.entry(HandDrums.kitID)?.kitPads), true: try #require(InstrumentCatalog.entry(HandDrums.tablaID)?.kitPads)]
        for (id, cycle) in HandDrums.cycles {
            let tabla = id.hasPrefix("tabla-")
            #expect(BeatPreset.preset(id) != nil && cycle.bars.count > 3 && cycle.ends.count > 1, "\(id)")
            for bar in cycle.bars + cycle.answers + cycle.ends + [tabla ? HandDrums.tablaClose : HandDrums.close] {
                #expect(bar.count == 16, "\(id): \(bar)")
                for mark in bar where mark != "." {
                    for drums in [[], [HandDrums.Drum.frame], [.daf], [.riq], [.bodhran], [.tombak, .frame, .riq]] {
                        let strokes = HandDrums.strokes(mark, drums: drums, tabla: tabla)
                        #expect(!strokes.isEmpty && strokes.allSatisfy { kits[tabla]!.contains($0.pad) && (1...127).contains($0.velocity) }, "\(id): \(mark)")
                    }
                }
                if !tabla { #expect(![0, 4, 8, 12].allSatisfy { Array(bar)[$0] == "D" }, "\(id): \(bar)") }
            }
        }
        #expect(Set(HandDrums.beats).isSubset(of: HandDrums.cycles.keys) && BeatPreset.library.filter(\.playsOwnKit).allSatisfy { HandDrums.isCycle($0.id) })
        for id in HandDrums.beats.prefix(4) { #expect(BeatPreset.preset(id)?.recordedKit == HandDrums.kitID && BeatPreset.preset(id)?.genre == .world, "\(id)") }
    }

    @Test(arguments: ["world-tombak", "world-maqsum", "world-malfuf", "world-saidi", "world-desert", "tabla-keherwa", "tabla-tintal", "tabla-fusion"])
    func aPartIsPlayedByHand(_ id: String) throws {
        let cycle = try #require(HandDrums.cycles[id]), tabla = id.hasPrefix("tabla-")
        func play(_ energy: SectionEnergy, seed: UInt64 = 3, last: Bool = false) -> [DrumEvent] {
            HandDrums.part(cycle, bars: 8, energy: energy, drums: [.tombak], tabla: tabla, last: last, dice: FeelDice(base: seed))
        }
        let hits = play(.normal)
        let bars = Dictionary(grouping: hits) { ($0.tick + 60) / barTicks }
        #expect(bars.count == 8 && hits.allSatisfy { $0.tick >= 0 && $0.tick < 8 * barTicks && (1...127).contains($0.velocity) }, "\(id)")
        #expect(Set(bars.values.map { bar in bar.map { "\(($0.tick + 60) % barTicks / 120):\($0.pad)" }.sorted().joined(separator: " ") }).count >= 5, "\(id): the bars differ")
        #expect(Set(hits.map(\.velocity)).count > 12 && hits.filter { $0.tick % 240 != 0 }.count > hits.count / 2, "\(id): touched by hand")
        // Every part starts on the low stroke, played on the strong recording.
        let first = hits.filter { $0.tick < 120 }
        #expect(first.contains { (tabla ? [0, 4] : [0]).contains($0.pad) && $0.velocity > 96 }, "\(id): \(first)")
        func strokes(_ energy: SectionEnergy) -> Int { (0..<12).map { play(energy, seed: $0).count }.reduce(0, +) }
        #expect(strokes(.calm) < strokes(.normal) && strokes(.normal) < strokes(.dense), "\(id): calm parts are sparser: \(strokes(.calm)), \(strokes(.normal)), \(strokes(.dense))")
        #expect(play(.normal) .map(\.pad) == hits.map(\.pad) && play(.normal, seed: 4).map(\.pad) != hits.map(\.pad), "\(id): the same seed plays the same")
        // The end of the song rests on the cycle's last low stroke.
        #expect(play(.normal, last: true).filter { $0.tick > 7 * barTicks + 8 * 240 + 120 }.isEmpty, "\(id)")
    }

    @Test func aCalmPartKeepsTheStrokesOfItsCycle() throws {
        // The compiler took the pads a drum kit's fills use out of calm parts: on a tabla those are Dhin and the glide of the bayan.
        for (words, pads) in [("solo tabla", Set([6, 7])), ("handpan with a bendir", [6, 8])] {
            var project = try Self.song(words, plan: Self.answer("pop-four")).project
            for index in project.sections.indices { project.sections[index].backing?.energy = .calm }
            let calm = Set(Self.bars(project).values.flatMap { $0 }.map(\.pad))
            #expect(pads.isSubset(of: calm), "\(words): \(calm.sorted())")
        }
        // A busy session player adds no kick, hat or tom fill to them.
        var project = try Self.song("Iranian tombak", plan: Self.answer("pop-four")).project
        let before = Self.bars(project).values.map(\.count).reduce(0, +)
        for index in project.sections.indices {
            project.sections[index].backing?.players = SessionPlayers(drums: PlayerAxes(complexity: 1, intensity: 0.5), fills: FillSettings(amount: .many, complexity: 1))
        }
        #expect(Self.bars(project).values.map(\.count).reduce(0, +) == before)
    }

    @Test func yourOwnDrumsStay() throws {
        var project = try Self.song("Iranian tombak", plan: Self.answer("pop-four")).project
        let track = try #require(project.tracks.firstIndex { $0.role == .drums }), section = project.sections[1]
        var mine = Pattern(length: section.length); mine.drums = [DrumEvent(tick: 0, pad: 0, velocity: 100), DrumEvent(tick: 960, pad: 5, velocity: 100)]
        BeatMachine.place(mine, on: track, section: section, in: &project)
        let played = HandDrums.perform(&project, drums: [.tombak], sections: Set(project.sections.map(\.id)), seed: 9)
        #expect(!played.sections.contains(section.id) && played.sections.count == project.sections.count - 1)
        #expect(project.patterns.contains { $0.drums.count == 2 && $0.template == nil })
    }

    /// A bodhran is a frame drum: it played the congas, or beats of a drum kit. Its band stays Irish, and it plays no cycle of the East.
    @Test(arguments: ["Celtic song with a bodhran", "ирландская песня с боураном", "bodhran and fiddle"])
    func aBodhranPlaysTheFrameDrum(_ words: String) throws {
        for (variation, plan) in [(0, nil), (1, nil), (5, nil), (0, Self.answer("pop-four")), (2, Self.answer("world-malfuf"))] {
            let result = try Self.song(words, variation: variation, plan: plan)
            #expect(Self.kit(result.project) == HandDrums.kitID && Self.templates(result.project) == [SoftBeats.dumtak], "\(words) v\(variation): \(Self.kit(result.project) ?? "-") \(Self.templates(result.project).sorted())")
            #expect(result.repairs.contains(WholeSongStrings.t("No bodhran in the library — a frame drum plays")), "\(result.repairs)")
        }
        #expect(StyleBand.band(for: words)?.id == "celtic", "\(words): \(StyleBand.band(for: words)?.id ?? "-")")
    }

    @Test func otherSongsNeverGetACycleWrittenForOneKit() throws {
        #expect(BeatPreset.library.filter(\.playsOwnKit).count == 7)
        // Nor does the offline composer pick one: "world music" played a tabla's strokes on congas.
        for genre in BeatPreset.Genre.allCases {
            for variation in 0..<24 { #expect(RulesBackingComposer.rhythm(for: genre, bpm: 96, variation: variation)?.playsOwnKit != true, "\(genre) v\(variation)") }
        }
        // On its own kit nothing else comes up, and "Try again" walks through all of them.
        for (kit, count) in [(HandDrums.tablaID, 3), (HandDrums.kitID, 5)] {
            let picks = (0..<8).compactMap { RulesBackingComposer.rhythm(for: .world, bpm: 120, variation: $0, kit: kit)?.id }
            #expect(picks.count == 8 && Set(picks).count == count && picks.allSatisfy(HandDrums.isCycle), "\(kit): \(picks)")
        }
        for variation in 0..<8 {
            let project = try Self.song("world music", variation: variation).project
            #expect(!project.sections.contains { HandDrums.isOwn($0.backing?.rhythm ?? "") } || [HandDrums.kitID, HandDrums.tablaID].contains(Self.kit(project)), "v\(variation): \(Self.kit(project) ?? "-")")
        }
        for words in ["London jazz", "spiritual jazz", "nordic jazz", "world music groove, straight eighths"] {
            guard let profile = MusicStyleProfile.resolve(words: words) else { continue }
            for variation in 0..<12 { #expect(profile.rhythm(bpm: 104, variation: variation)?.playsOwnKit != true, "\(words)") }
        }
    }
}
