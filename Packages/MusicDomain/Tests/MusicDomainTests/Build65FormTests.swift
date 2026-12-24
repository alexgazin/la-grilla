import Foundation
import Testing
@testable import MusicDomain

/// Build 65 · "The form feels boring and toy-like: there are no transitions between parts." "Overall
/// the generations are like the previous ones." British jazz wants an ostinato that grows; the bass
/// came in late. Each style family now has several seeded forms (`StyleForms`), a build or an
/// ostinato where the style wants one, a transition at every boundary chosen by the style and the
/// change of energy, and a fingerprint of the last songs so the next one differs.
struct Build65FormTests {
    static let britishJazz = "modern acoustic British jazz with texture and breathing"

    /// A new song for `style` by the rules on this iPhone, as the composer makes it.
    static func song(_ style: String, recent: [GenerationFingerprint] = [], keep: Bool = false, variation: Int = 0) throws -> Project {
        var brief = BackingBrief(style: style, keepKeyAndTempo: keep, form: .free, variation: variation)
        brief.recent = recent
        let plan = RulesBackingComposer.plan(brief, project: .demo())
        let result = try ClaudeBacking.candidate(plan, brief: brief, project: .demo())
        // 77: a long drumless intro of the plan is shortened to a beat within 20 seconds, which is no fault of the plan.
        // 84: a background the app adds by itself is named, and nothing else is.
        let added = result.project.tracks.filter(Texture.isBed).map(Texture.note(for:))
        #expect(result.repairs.filter { !$0.contains("starts within 20 seconds") && !added.contains($0) }.isEmpty, "\(style): \(result.repairs)")
        return result.project
    }

    static func notes(_ project: Project, role: TrackRole, in section: Section) -> [CompiledNote] {
        guard let track = project.tracks.firstIndex(where: { $0.role == role }) else { return [] }
        return Compiler.notes(project).filter { $0.track == track && $0.tick >= section.start && $0.tick < section.start + section.length }
    }

    // MARK: Forms

    @Test func everyFamilyHasSeveralFormsThatFitAndReadBack() {
        var lengths = Set<Int>()
        for family in StyleHarmony.Family.allCases {
            let forms = StyleForms.templates(family, sub: nil)
            #expect(forms.count >= 3, "\(family)")
            #expect(Set(forms.map(\.signature)).count == forms.count, "\(family): every form differs")
            #expect(forms.contains { $0.parts.contains { ["s", "k", "b", "p"].contains(StyleForms.letter($0.name)) } }, "\(family): a solo, a break, a bridge or a build")
            #expect(forms.contains { $0.parts.first?.kind != .intro || $0.parts.first?.bars != 4 }, "\(family): not every form opens with a 4-bar intro")
        }
        for forms in StyleHarmony.Family.allCases.map({ StyleForms.templates($0, sub: nil) }) + StyleForms.Sub.allCases.map({ StyleForms.templates(.jazz, sub: $0) }) {
            for form in forms {
                #expect(form.parts.count <= ClaudeBacking.maxParts && form.bars <= ClaudeBacking.maxBars, "\(form.id)")
                for part in form.parts {
                    lengths.insert(part.bars)
                    #expect((1...16).contains(part.bars), "\(form.id) \(part.name)")
                    // The names read back as the kinds the form means, so a dressed song agrees with its plan.
                    #expect(StyleHarmony.kind(of: part.name) == part.kind, "\(form.id): \(part.name)")
                }
            }
        }
        #expect(lengths.isSuperset(of: [2, 4, 6, 8, 12, 16]), "\(lengths.sorted())")
    }

    @Test func theSeedChoosesTheFormAndTryAgainMovesOn() {
        let request = StyleForms.Request(words: "jazz with brass", family: .jazz)
        #expect(StyleForms.plan(request) == StyleForms.plan(request), "Deterministic per seed")
        let forms = Set((0..<4).map { variation in StyleForms.plan(StyleForms.Request(words: "jazz with brass", family: .jazz, variation: variation)).id })
        #expect(forms.count == 4, "Each variation is another of jazz's four forms: \(forms)")
        let seeded = Set(["house", "deep house", "techno track", "club night", "edm drop"].map { StyleForms.plan(StyleForms.Request(words: $0, family: .electronic)).id })
        #expect(seeded.count >= 2, "Different words, different forms: \(seeded)")
    }

    @Test func britishJazzGrowsOutOfAnOstinato() throws {
        #expect(StyleForms.sub(for: Self.britishJazz) == .britishJazz)
        #expect(StyleForms.sub(for: "британский джаз, как GoGo Penguin") == .britishJazz)
        #expect(StyleForms.sub(for: "jazz with brass") == nil && StyleForms.sub(for: "minimal piano ostinato") == .minimalism)
        #expect(StyleForms.density(for: Self.britishJazz) < 0.5, "Breathing asks for space")
        let plan = StyleForms.plan(StyleForms.Request(words: Self.britishJazz, family: .jazz))
        #expect(plan.shape == .ostinato && plan.parts[0].kind == .intro && plan.parts[0].layers == [.chords], "\(plan.line)")
        #expect(plan.parts[1].layers.isSuperset(of: [.bass, .drums]), "The band joins in the first full part")
        #expect(plan.parts.contains { $0.name == "Climax" && $0.energy == .dense })
        #expect(plan.parts.last?.layers == [.chords, .bass], "A sparse outro")

        let song = try Self.song(Self.britishJazz)
        let intro = song.sections[0], theme = song.sections[1]
        #expect(Self.notes(song, role: .bass, in: intro).filter { $0.tick < intro.start + intro.length - barTicks / 4 }.isEmpty, "The piano starts alone")
        #expect(Self.notes(song, role: .drums, in: intro).isEmpty)
        #expect(!Self.notes(song, role: .harmony, in: intro).isEmpty)
        #expect(Self.notes(song, role: .bass, in: theme).contains { $0.tick == theme.start }, "The bass is in from the theme's first beat")
        #expect(!Self.notes(song, role: .drums, in: theme).isEmpty)
        #expect(song.sections.dropLast().allSatisfy { $0.transition != nil })
        #expect(song.sections.dropLast().allSatisfy { $0.transition?.fill == nil }, "Swells, stops and pickups, no drum fills")
        #expect(intro.transition?.swell == true, "\(intro.transition?.summary ?? "")")
    }

    @Test func minimalismAddsOneLayerAtATimeThenThins() {
        for variation in 0..<3 {
            let plan = StyleForms.plan(StyleForms.Request(words: "minimalism, piano ostinato", family: .ambient, variation: variation))
            let counts = plan.parts.map(\.layers.count)
            let peak = counts.firstIndex(of: counts.max()!)!
            #expect(plan.shape == .build && counts[0] == 1, "\(plan.id): \(counts)")
            #expect(zip(counts.prefix(peak + 1), counts.prefix(peak + 1).dropFirst()).allSatisfy { $1 == $0 + 1 }, "\(plan.id) grows one layer a part: \(counts)")
            #expect(counts.last! < counts.max()!, "\(plan.id) thins at the end: \(counts)")
            #expect(plan.parts[1].layers.contains(.bass), "\(plan.id): the bass by the first full part")
        }
    }

    @Test func theBassPlaysByTheFirstFullPartInEveryStyle() throws {
        for family in StyleHarmony.Family.allCases {
            for seed: UInt64 in [0, 1, 2, 7] {
                let plan = StyleForms.plan(StyleForms.Request(family: family, seed: seed))
                let first = plan.parts[0].kind == .intro ? 1 : 0
                #expect(plan.parts[first...].allSatisfy { $0.layers.contains(.bass) }, "\(plan.id): \(plan.line)")
            }
        }
        // In a band style the bass is in from the first bar, the intro too.
        let brass = try Self.song("jazz with brass")
        #expect(!Self.notes(brass, role: .bass, in: brass.sections[0]).isEmpty)
    }

    // MARK: Transitions

    @Test func everyBoundaryGetsATransitionChosenByStyleAndEnergy() throws {
        for style in [Self.britishJazz, "jazz with brass", "house", "pop", "lo-fi chill", "folk", "minimalism", "rock anthem", "bossa nova"] {
            let song = try Self.song(style)
            for section in song.sections.dropLast() {
                let transition = try #require(section.transition, "\(style): \(section.name) has a transition")
                try transition.validate(sectionBeats: section.length / (barTicks / 4))
            }
            #expect(song.sections.last?.transition == nil)
        }
        // House: risers and filters, no swells.
        let house = try Self.song("house")
        for (index, section) in house.sections.enumerated().dropLast() {
            let next = house.sections[index + 1], transition = section.transition!
            let here = (section.backing?.resolvedEnergy ?? .normal).level, there = (next.backing?.resolvedEnergy ?? .normal).level
            #expect(transition.swell == nil && transition.pickup == nil, "\(section.name)")
            if StyleHarmony.kind(of: next.name) == .outro || there < here { #expect(transition.sweep == .down, "\(section.name) → \(next.name): \(transition.summary)") }
            else if there > here { #expect(transition.fill == .riser || transition.sweep == .up, "\(section.name) → \(next.name): \(transition.summary)") }
        }
        // A band: a fill and a crash into a chorus, a stop before a bridge.
        let side = { (kind: StyleHarmony.PartKind, energy: SectionEnergy) in StyleForms.Side(kind: kind, energy: energy, bars: 8, drums: true, bass: true) }
        let intoChorus = StyleForms.transition(.band, family: .pop, from: side(.verse, .normal), to: side(.chorus, .dense), pick: 0)
        #expect(intoChorus.fill != nil && intoChorus.crash == true)
        #expect(StyleForms.transition(.band, family: .pop, from: side(.chorus, .dense), to: side(.bridge, .calm), pick: 1).stop == .band)
        #expect(StyleForms.transition(.jazz, family: .jazz, from: side(.verse, .normal), to: side(.bridge, .normal), pick: 1).stop == .band)
        #expect(StyleForms.transition(.jazz, family: .jazz, from: side(.chorus, .dense), to: side(.verse, .normal), pick: 1).pickup == true, "Walking back into the head")
        // Acoustic and orchestral parts swell; no crash where the next part has no drums.
        let quiet = StyleForms.Side(kind: .chorus, energy: .dense, bars: 8, drums: false, bass: true)
        let swell = StyleForms.transition(.acoustic, family: .cinematic, from: side(.prechorus, .normal), to: quiet, pick: 0)
        #expect(swell.swell == true && swell.crash == nil && swell.fill == nil)
        // Electronic: a build rises into the drop with the filter opening.
        let drop = StyleForms.transition(.electronic, family: .electronic, from: side(.prechorus, .normal), to: side(.chorus, .dense), pick: 1)
        #expect(drop.fill == .riser && drop.sweep == .up && drop.crash == true && drop.beats == 8)
    }

    @Test func swellsAndPickupsRenderAndOldSongsRead() throws {
        var project = try Self.song("pop", variation: 0)
        for index in project.sections.indices { project.sections[index].transition = nil }
        let before = Compiler.notes(project)
        let harmony = project.tracks.firstIndex { $0.role == .harmony }!
        let window = { (section: Section) in (section.start + section.length - barTicks)..<(section.start + section.length) }
        // The first boundary whose last bar has chords struck at two different times.
        let index = try #require(project.sections.indices.dropLast().first { index in
            Set(before.filter { $0.track == harmony && window(project.sections[index]).contains($0.tick) }.map(\.tick)).count >= 2
        })
        let first = project.sections[index], second = project.sections[index + 1]
        project.sections[index].transition = SectionTransition(beats: 4, swell: true, pickup: true)
        let after = Compiler.notes(project)
        let end = first.start + first.length
        let struck = { (notes: [CompiledNote]) in notes.filter { $0.track == harmony && window(first).contains($0.tick) }.sorted { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick } }
        let plain = struck(before), swelled = struck(after)
        #expect(plain.count == swelled.count && zip(plain, swelled).allSatisfy { $0.tick == $1.tick && $0.pitch == $1.pitch })
        #expect(swelled.first!.velocity < plain.first!.velocity, "The swell starts under the plain level")
        #expect(swelled.last!.velocity >= plain.last!.velocity, "It ends at full level or above")
        let bass = project.tracks.firstIndex { $0.role == .bass }!
        let pickup = after.filter { $0.track == bass && $0.tick >= end - barTicks / 4 && $0.tick < end }.sorted { $0.tick < $1.tick }
        let landing = after.filter { $0.track == bass && $0.tick >= second.start }.min { $0.tick == $1.tick ? $0.pitch < $1.pitch : $0.tick < $1.tick }!
        // 84: an octave up where the bass has nothing under the note it steps to.
        let lift = landing.pitch - 2 < Compiler.bassFloor(project.tracks[bass]) ?? 0 ? 12 : 0
        #expect(pickup.count == 2 && pickup.map(\.pitch) == [landing.pitch - 2 + lift, landing.pitch - 1 + lift], "\(pickup.map(\.pitch)) → \(landing.pitch)")
        // The new kinds are optional: a 57 transition reads, and the new ones round-trip.
        let old = try JSONDecoder().decode(SectionTransition.self, from: Data(#"{"fill":"snare","beats":2,"crash":true}"#.utf8))
        #expect(old == SectionTransition(fill: .snare, beats: 2, crash: true) && old.swell == nil && old.pickup == nil)
        let new = SectionTransition(beats: 4, crash: true, swell: true, pickup: true)
        #expect(try JSONDecoder().decode(SectionTransition.self, from: JSONEncoder().encode(new)) == new)
        #expect(new.summary == "Crash · Swell · Pickup" && !SectionTransition(beats: 1, pickup: true).isEmpty)
        #expect(SongActionResolver.transition("swell")?.swell == true && SongActionResolver.transition("pickup")?.pickup == true)
        #expect(FormAnalysis.value(SectionTransition(beats: 4, swell: true)) == "swell")
    }

    @Test func aRestingTrackSitsOutItsPart() throws {
        var project = Project.demo()
        let slots = [BackingEditor.ChordSlot(SongFormBrief.diatonic(keyRoot: 0, minor: false)[0], beats: 4)]
        for section in project.sections { try BackingEditor.writeChords(slots, sectionID: section.id, fill: true, in: &project) }
        let bassID = try #require(project.tracks.first { $0.role == .bass }?.id)
        let playing = Self.notes(project, role: .bass, in: project.sections[0])
        #expect(!playing.isEmpty)
        project.sections[0].backing = SectionBacking(restingTracks: [bassID])
        #expect(project.sections[0].backing?.stored != nil)
        #expect(Self.notes(project, role: .bass, in: project.sections[0]).isEmpty)
        if project.sections.count > 1 { #expect(!Self.notes(project, role: .bass, in: project.sections[1]).isEmpty) }
        let old = try JSONDecoder().decode(SectionBacking.self, from: Data(#"{"texture":"pad","energy":"calm"}"#.utf8))
        #expect(old.restingTracks == nil && old.texture == .pad)
    }

    // MARK: Variety

    /// Eight songs in a row for the same request, each knowing the last ones (as the style memory
    /// passes them): every song differs from the one before in at least two of form, tempo, key,
    /// progression, groove and lead, and the forms keep moving.
    @Test(arguments: [Self.britishJazz, "jazz with brass", "house", "lo-fi chill", "pop", "фламенко"])
    func eightSongsInARowKeepChanging(_ style: String) throws {
        for keep in [false, true] {
            var memory = StyleMemoryProfile()
            var prints: [GenerationFingerprint] = []
            for _ in 0..<8 {
                let song = try Self.song(style, recent: memory.recent(similarTo: style), keep: keep)
                memory.observe(song)
                prints.append(GenerationFingerprint(project: song))
            }
            let steps = zip(prints, prints.dropFirst()).map { $1.differences(from: $0) }
            #expect(steps.allSatisfy { $0 >= 2 }, "\(style) keep \(keep): \(steps)")
            #expect(Set(prints.map(\.form)).count >= 3, "\(style) keep \(keep): \(Set(prints.map(\.form)))")
            #expect(zip(prints, prints.dropFirst()).allSatisfy { $0.form != $1.form }, "\(style): never the same form twice in a row")
            #expect(Set(prints.map(\.progression)).count >= 2, "\(style) keep \(keep): \(Set(prints.map(\.progression)))")
        }
    }

    @Test func withoutMemoryTheSameRequestRepeatsAndWithItItChanges() throws {
        let a = GenerationFingerprint(project: try Self.song("house")), b = GenerationFingerprint(project: try Self.song("house"))
        #expect(a == b, "Deterministic per seed")
        let c = GenerationFingerprint(project: try Self.song("house", recent: [a]))
        #expect(c.differences(from: a) >= 2, "\(a.line) → \(c.line)")
    }

    @Test func theStyleMemoryKeepsTheLastSongsWithoutSendingForms() throws {
        var memory = StyleMemoryProfile()
        let house = try Self.song("house")
        memory.observe(house)
        var edited = house; edited.bpm += 1
        memory.observe(edited)
        #expect(memory.recent?.count == 1, "The same song applied again replaces its fingerprint")
        for variation in 1...14 { memory.observe(try Self.song("pop", variation: variation)) }
        #expect(memory.recent?.count == StyleMemoryProfile.recentLimit)
        // 67: a request also hears the last two songs of any style (a chillout after a rapcore).
        #expect(memory.recent(similarTo: "house") == Array(memory.recent!.suffix(2)), "Only pop songs are left: the last two of any style")
        #expect(memory.recent(similarTo: "dance pop").count == 6)  // 74: six of the family
        #expect(!(memory.summary ?? "").contains("song forms"), "Forms stay out of the request line")
        #expect(memory.top(.form).count > 0, "They stay on the Your style screen")
        let saved = try JSONEncoder().encode(memory)
        #expect(try JSONDecoder().decode(StyleMemoryProfile.self, from: saved) == memory)
        let old = try JSONDecoder().decode(StyleMemoryProfile.self, from: Data(#"{"songs":2,"weights":[]}"#.utf8))
        #expect(old.recent == nil && old.songs == 2, "A profile saved before 65 reads")
    }

    @Test func theFormIdeaAndTheAntiRepeatLineGoInTheUserTurnOnly() throws {
        let project = Project.demo()
        let recent = [GenerationFingerprint(project: try Self.song("house"))]
        var brief = BackingBrief(style: "house", form: .free)
        let plain = try JSONSerialization.jsonObject(with: ClaudePipeline.body(BackingTask.self, input: .init(brief: brief, project: project, language: "en"), model: .fast)) as! [String: Any]
        brief.recent = recent
        let body = try JSONSerialization.jsonObject(with: ClaudePipeline.body(BackingTask.self, input: .init(brief: brief, project: project, language: "en"), model: .fast)) as! [String: Any]
        #expect(NSDictionary(dictionary: ["s": plain["system"]!]) == NSDictionary(dictionary: ["s": body["system"]!]), "The cached system blocks do not change")
        let system = (body["system"] as! [[String: Any]]).compactMap { $0["text"] as? String }.joined()
        #expect(!system.contains("Recent songs") && !system.contains("Form idea"))
        let text = ((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])?.first?["text"] as? String ?? ""
        #expect(text.contains("Form idea for this song") && text.contains("Recent songs (for a similar request, and the last ones of any style): " + recent[0].line))
        #expect(text.contains("another key and another progression") && text.contains("another opening"))
        // A kept form gets neither line.
        let kept = try BackingTask.content(.init(brief: BackingBrief(style: "house", form: .keep), project: project, language: "en"))
        if case .text(let line) = kept.first { #expect(!line.contains("Form idea") && !line.contains("Recent songs")) }
    }

    // MARK: The other generators

    @Test func aWholeSongTakesTheStylesFormAndItsTransitions() throws {
        let brief = WholeSongBrief(text: Self.britishJazz, language: .none)
        let plan = WholeSongPrompt.rulesPlan(brief, fixture: false)
        #expect(plan.parts.first?.role == "intro" && plan.parts.first?.sings == false, "\(plan.parts.map(\.name))")
        #expect(plan.parts.contains { $0.name == "Climax" && $0.role == "chorus" })
        #expect(WholeSongPrompt.rulesPlan(brief, fixture: true).parts.map(\.name) == ["Verse", "Chorus", "Verse", "Chorus", "Bridge", "Chorus"], "The fixture keeps its form")
        let draft = try WholeSongBuilder.draft(plan, brief: brief)
        #expect(draft.project.sections.dropLast().allSatisfy { $0.transition != nil })
        let lines = StyleForms.promptLines(brief)
        #expect(lines.first?.hasPrefix("Form idea for this song") == true)
    }

    @Test func aQuickTrackLeadsItsVerseIntoTheChorus() throws {
        for (genre, check) in [(BeatPreset.Genre.house, { (t: SectionTransition) in t.fill == .riser || t.sweep == .up }),
                               (.boomBap, { (t: SectionTransition) in t.stop == .drums }),
                               (.jazz, { (t: SectionTransition) in t.fill == .roll && t.crash == true })] {
            let seed: UInt32 = 3
            let base = try ProjectTemplates.make(name: "New", bpm: QuickTrack.tempo(for: genre, seed: seed), root: 2, minor: true, bars: QuickTrack.sectionBars, template: .empty)
            let song = try QuickTrack.make(from: base, genre: genre, seed: seed).project
            let transition = try #require(song.sections[0].transition, "\(genre)")
            #expect(check(transition), "\(genre): \(transition.summary)")
        }
    }
}

extension SectionEnergy {
    var level: Int { self == .calm ? 0 : self == .dense ? 2 : 1 }
}
