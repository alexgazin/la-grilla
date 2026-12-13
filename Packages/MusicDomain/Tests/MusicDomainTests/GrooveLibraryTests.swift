import Foundation
import Testing
@testable import MusicDomain

/// 65 · Tester feedback on build 64: "the beats themselves and the beat sounds are largely alike
/// between different generations", and modern acoustic London jazz came back "very hip-hop,
/// American". The drums of generated songs now come from the groove library (`GrooveLibrary`):
/// several grooves per feel, part variations, kits varied between takes, fills in the groove's feel,
/// transitions at the parts' boundaries, and never a boom-bap backbeat for jazz or acoustic words.
struct GrooveLibraryTests {
    static let london = "modern acoustic jazz, minimalism, handpan, brass"
    static let andrey = "modern acoustic London-style jazz like Portico Quartet or GoGo Penguin: straight or broken drumming, ride and brushes, tom patterns, no swing, no boom-bap"

    static func ticks(_ events: [DrumEvent]) -> [String] { events.map { "\($0.tick):\($0.pad):\($0.velocity):\($0.ratchet ?? 0)" } }

    /// A boom-bap backbeat: in at least three bars of four, a kick on the one and a hard snare or clap
    /// on two and four.
    static func boomBapBackbeat(_ events: [(tick: Int, pad: Int, velocity: Int)], bars: Int, origin: Int = 0) -> Bool {
        guard bars > 0 else { return false }
        var backbeats = 0
        for bar in 0..<bars {
            let start = origin + bar * barTicks
            func near(_ tick: Int, _ pads: Set<Int>, _ velocity: Int) -> Bool {
                events.contains { pads.contains($0.pad) && abs($0.tick - (start + tick)) <= 30 && $0.velocity >= velocity }
            }
            if near(0, [0], 1) && near(ppq, [1, 4], 80) && near(3 * ppq, [1, 4], 80) { backbeats += 1 }
        }
        return backbeats * 4 >= bars * 3
    }

    static func backbeat(_ events: [DrumEvent], bars: Int) -> Bool {
        boomBapBackbeat(events.map { ($0.tick, $0.pad, $0.velocity) }, bars: bars)
    }

    // MARK: The words

    @Test func londonJazzIsStraightOrBrokenOnASoftKit() {
        for text in [Self.london, Self.andrey, "современный лондонский джаз без свинга, щётки и райд", "nu jazz, broken beat"] {
            let spec = GrooveSpec.reading(text, base: GrooveSpec.defaults(for: RecordedKits.genre(in: text) ?? .jazz))
            #expect(spec.feel == .brokenBeat, "\(text): \(spec.feel)")
            #expect(spec.kitFamily.isSoft, "\(text): \(spec.kitFamily)")
        }
        #expect(GrooveSpec.reading(Self.andrey, base: GrooveSpec.defaults(for: .jazz)).kitFamily == .brushes, "Ride and brushes")
        #expect(GrooveSpec.reading(Self.london, base: GrooveSpec.defaults(for: .acoustic)).density <= 0.3, "Minimalism")
        #expect(GrooveSpec.reading("bebop", base: GrooveSpec.defaults(for: .jazz)).feel == .swing, "Plain jazz still swings")
        #expect(GrooveSpec.reading("jazzy hip hop", base: GrooveSpec.defaults(for: .boomBap)).feel == .boomBap, "Hip-hop words keep boom bap")
    }

    @Test(arguments: [GrooveLibraryTests.london, GrooveLibraryTests.andrey, "jazz", "acoustic guitar and handpan", "smooth jazz ballad", "джаз", "акустика с кахоном",
                      "jazz trio", "bossa nova", "ambient handpan"])
    func jazzAndAcousticNeverPlayABoomBapBackbeat(_ text: String) throws {
        for style in SketchStyle.allCases {
            for seed in UInt32(0)..<12 {
                var brief = TrackBrief(); brief.usePreset(style); brief.seed = seed
                for role in GrooveSpec.Role.allCases {
                    let spec = GrooveSpec.trackBuilder(brief, prompt: text, role: role)
                    let jazzOrAcoustic = [.jazz, .acoustic].contains(RecordedKits.genre(in: text)) || style == .jazz
                    guard jazzOrAcoustic else { continue }
                    #expect(spec.feel != .boomBap && !spec.kitFamily.isMachine, "\(text) \(style) \(seed): \(spec.feel) \(spec.kitFamily)")
                    let groove = GrooveLibrary.groove(spec, bars: 8)
                    #expect(!Self.backbeat(groove.events, bars: 8), "\(text) \(style) \(seed) \(role): \(groove.patternID)")
                }
            }
        }
    }

    @Test func theComposerPlaysNoHipHopBeatForLondonJazz() throws {
        // The offline plan picks acoustic beats; Claude might answer the Jazzy Boom Bap.
        for (plan, label) in [(nil as String?, "offline"), ("boombap-jazzy", "claude"), ("acoustic-cajon-pop", "cajon"), ("jazz-brushes", "brushes")] {
            let blank = Build65ArrangementTests.blank()
            let brief = BackingBrief(style: "", mood: Self.london, form: .free)
            var answer = RulesBackingComposer.plan(brief, project: blank)
            if let plan { for index in answer.sections.indices { answer.sections[index].rhythm = plan } }
            let result = try ClaudeBacking.candidate(answer, brief: brief, project: blank)
            let song = result.project
            let drums = Compiler.notes(song).filter { $0.pad >= 0 }.map { ($0.tick, $0.pad, $0.velocity) }
            for section in song.sections where section.length >= barTicks {
                let inside = drums.filter { $0.0 >= section.start && $0.0 < section.start + section.length }
                #expect(!Self.boomBapBackbeat(inside, bars: section.length / barTicks, origin: section.start), "\(label): \(section.name)")
            }
            #expect(result.changes.allSatisfy { $0.rhythm.isEmpty || $0.rhythm == "Broken beat" }, "\(label): \(result.changes.map(\.rhythm))")
            let templates = song.patterns.compactMap(\.template)
            #expect(templates.allSatisfy { $0.hasPrefix("groove:") }, "\(templates)")
            #expect(["kit-brushes", "kit-studio"].contains(song.tracks[1].studioSound ?? ""), "\(label): \(song.tracks[1].studioSound ?? "none")")
        }
    }

    // MARK: Variety

    static let specs: [(String, GrooveSpec)] = [
        ("london", GrooveSpec(feel: .brokenBeat, kit: .jazzKit)),
        ("hip hop", GrooveSpec.defaults(for: .boomBap)),
        ("house", GrooveSpec.defaults(for: .house)),
        ("acoustic", GrooveSpec.defaults(for: .acoustic)),
        ("rock", GrooveSpec.defaults(for: .rock)),
        ("swing", GrooveSpec.defaults(for: .jazz)),
    ]

    @Test func everySeedPlaysAnotherPatternAndTheKitsComeRound() {
        let seeds = 8
        for (name, base) in Self.specs {
            var grooves: [GrooveLibrary.Groove] = []
            for seed in 0..<seeds {
                var spec = base; spec.seed = 0x5eed &+ UInt64(seed)
                grooves.append(GrooveLibrary.groove(spec, bars: 4))
            }
            for index in 1..<seeds { #expect(grooves[index].patternID != grooves[index - 1].patternID, "\(name) seed \(index)") }
            let patterns = Set(grooves.map(\.patternID)), kits = Set(grooves.map(\.fingerprint.kit))
            var distances: [Double] = []
            for a in 0..<seeds { for b in (a + 1)..<seeds { distances.append(grooves[a].fingerprint.distance(to: grooves[b].fingerprint)) } }
            let mean = distances.reduce(0, +) / Double(distances.count)
            let consecutive = (1..<seeds).map { grooves[$0].fingerprint.distance(to: grooves[$0 - 1].fingerprint) }
            print("variety \(name): \(patterns.count) patterns, \(kits.count) kits over \(seeds) seeds; mean distance \(String(format: "%.2f", mean)), consecutive min \(String(format: "%.2f", consecutive.min() ?? 0))")
            #expect(patterns.count >= 4, "\(name): \(patterns)")
            #expect(kits.count >= 2 || GrooveLibrary.kitChoices(base.kitFamily, feel: base.feel, machines: true).count < 2, "\(name): \(kits)")
            // Four on the floor shares its kick and boom bap its backbeat by definition; the others differ more.
            #expect(mean >= (["house", "hip hop"].contains(name) ? 0.22 : 0.3), "\(name): mean distance \(mean)")
            if name == "london" { #expect(mean >= 0.45) }
            #expect(consecutive.allSatisfy { $0 > 0.1 }, "\(name): \(consecutive)")
        }
    }

    @Test func theLastGenerationsGrooveIsAvoided() {
        for (name, base) in Self.specs {
            for seed in UInt64(0)..<10 {
                var spec = base; spec.seed = seed
                let first = GrooveLibrary.groove(spec, bars: 4)
                spec.avoid = first.fingerprint
                let next = GrooveLibrary.groove(spec, bars: 4)
                #expect(next.patternID != first.patternID, "\(name) \(seed)")
                #expect(next.fingerprint.distance(to: first.fingerprint) >= 0.25 || next.fingerprint.kit != first.fingerprint.kit, "\(name) \(seed)")
            }
        }
        // The fingerprint of a song made with the library names its groove.
        var brief = TrackBrief(); brief.usePreset(.jazz)
        let song = try? brief.makeProject(name: "T", sourcePrompt: Self.london)
        let print = song.flatMap(GrooveFingerprint.of(project:))
        #expect(print.map { GrooveLibrary.pattern($0.pattern) != nil } == true, "\(String(describing: print))")
    }

    @Test func aSeedAlwaysPlaysTheSameGroove() {
        for (_, base) in Self.specs {
            var spec = base; spec.seed = 42; spec.role = .chorus
            #expect(Self.ticks(GrooveLibrary.groove(spec, bars: 8).events) == Self.ticks(GrooveLibrary.groove(spec, bars: 8).events))
        }
    }

    // MARK: Parts

    @Test func eachPartPlaysItsOwnVersion() {
        for feel in GrooveSpec.Feel.allCases {
            for seed in UInt64(0)..<4 {
                var spec = GrooveSpec(feel: feel, seed: seed)
                func events(_ role: GrooveSpec.Role) -> [DrumEvent] { spec.role = role; return GrooveLibrary.groove(spec, bars: 8).events }
                let verse = events(.verse), chorus = events(.chorus), bridge = events(.bridge), intro = events(.intro), outro = events(.outro)
                #expect(Self.ticks(verse) != Self.ticks(chorus) && Self.ticks(verse) != Self.ticks(bridge), "\(feel)")
                #expect(chorus.contains { $0.pad == 9 && $0.tick == 0 }, "\(feel): the chorus opens with a crash")
                #expect(!intro.contains { $0.pad == 1 || $0.pad == 4 || (6...8).contains($0.pad) }, "\(feel): no backbeat or toms in the intro")
                #expect(chorus.map(\.velocity).reduce(0, +) > verse.map(\.velocity).reduce(0, +), "\(feel): the chorus plays more and louder")
                #expect(outro.filter { $0.tick >= 7 * barTicks }.allSatisfy { $0.tick == 7 * barTicks && [0, 9].contains($0.pad) }, "\(feel): the outro ends on a kick and crash")
                #expect(verse.allSatisfy { (0..<(8 * barTicks)).contains($0.tick) && (1...127).contains($0.velocity) })
            }
        }
        // The London bridge plays toms; a swing bridge goes into two.
        let london = GrooveLibrary.groove(GrooveSpec(feel: .brokenBeat, kit: .jazzKit, role: .bridge, seed: 3), bars: 4)
        #expect(london.events.contains { (6...8).contains($0.pad) }, "\(london.patternID)")
    }

    @Test func grooveCarriesRideTomsAndGhostNotes() {
        let soft = GrooveLibrary.library.filter { $0.feel == .brokenBeat && ($0.kits?.contains(.jazzKit) ?? true) }
        #expect(soft.count >= 4)
        #expect(soft.contains { $0.lanes.contains { $0.0 == 10 } } && soft.contains { $0.lanes.contains { (6...8).contains($0.0) } })
        #expect(soft.contains { $0.lanes.contains { $0.0 == 5 } }, "Rim clicks")
        for feel in GrooveSpec.Feel.allCases { #expect(GrooveLibrary.library.filter { $0.feel == feel }.count >= 4, "\(feel)") }
        let groove = GrooveLibrary.groove(GrooveSpec(feel: .brokenBeat, density: 0.6, kit: .jazzKit, seed: 0), bars: 4)
        #expect(groove.events.contains { [1, 5].contains($0.pad) && $0.velocity < 60 }, "Ghost notes")
        #expect(groove.events.contains { $0.pad != 0 && $0.tick % 240 != 0 }, "Hand-played timing off the grid")
        #expect(Set(groove.events.map(\.velocity)).count >= 8, "A velocity contour")
    }

    @Test func kitsExistInTheCatalog() {
        for family in GrooveSpec.Kit.allCases {
            for feel in GrooveSpec.Feel.allCases {
                for choice in GrooveLibrary.kitChoices(family, feel: feel, machines: true) {
                    if case .recorded(let id) = choice { #expect(InstrumentCatalog.entry(id)?.isKit == true, "\(id)") }
                }
            }
        }
    }

    // MARK: Fills and transitions

    @Test func fillsFollowTheFeel() throws {
        let swing = try #require(GrooveLibrary.fill(.snare, feel: .swing, start: 0, end: 2 * ppq))
        #expect(swing.allSatisfy { $0.tick % 320 == 0 }, "Triplets on a swing")
        let broken = try #require(GrooveLibrary.fill(.toms, feel: .brokenBeat, start: 0, end: 2 * ppq))
        #expect(broken.contains { $0.pad == 0 } && broken.contains { (6...8).contains($0.pad) }, "Toms over the kick on a broken beat")
        let trap = try #require(GrooveLibrary.fill(.riser, feel: .halfTime, start: 0, end: 2 * ppq))
        #expect(trap.contains { $0.pad == 2 && $0.tick % 120 != 0 }, "A hat roll on half-time")
        let floor = try #require(GrooveLibrary.fill(.snare, feel: .fourOnTheFloor, start: 0, end: 4 * ppq))
        #expect([0, ppq, 2 * ppq, 3 * ppq].allSatisfy { tick in floor.contains { $0.pad == 0 && $0.tick == tick } }, "The kick keeps going")
        #expect(GrooveLibrary.fill(.snare, feel: .straight8, start: 0, end: ppq) == nil, "Straight eighths keep the classic fill")
        for feel in GrooveSpec.Feel.allCases {
            for kind in SectionTransition.Fill.allCases {
                for hit in GrooveLibrary.fill(kind, feel: feel, start: ppq, end: 3 * ppq) ?? [] {
                    #expect((ppq..<(3 * ppq)).contains(hit.tick) && (0..<16).contains(hit.pad) && (1...127).contains(hit.velocity))
                }
            }
        }
    }

    @Test func aTransitionAfterAGroovePlaysInItsFeel() throws {
        var brief = TrackBrief(); brief.usePreset(.jazz); brief.introBars = 0
        let song = try brief.makeProject(name: "T", sourcePrompt: "bebop")
        let first = try #require(song.sections.first)
        #expect(first.transition?.fill != nil, "\(String(describing: first.transition))")
        let end = first.start + first.length, start = end - first.transition!.window * ppq
        let drums = Compiler.notes(song).filter { $0.pad >= 0 && $0.tick >= start && $0.tick < end }
        #expect(!drums.isEmpty && drums.filter { $0.pad != 0 }.allSatisfy { ($0.tick - start) % 320 == 0 || ($0.tick - start) % 120 == 0 }, "\(drums.map(\.tick))")
    }

    @Test func generatedSongsGetTransitions() throws {
        let result = try Build65ArrangementTests.compose("hip hop")
        let sections = result.project.sections
        #expect(sections.count >= 3)
        #expect(sections.dropLast().allSatisfy { $0.transition != nil }, "\(sections.map { $0.transition?.summary ?? "-" })")
        try result.project.validate()
        // A part that already has a transition keeps it.
        var song = result.project
        song.sections[0].transition = SectionTransition(beats: 1, stop: .all)
        for index in song.sections.indices.dropFirst() { song.sections[index].transition = nil }
        GrooveLibrary.ensureTransitions(in: &song, feel: .boomBap)
        #expect(song.sections[0].transition == SectionTransition(beats: 1, stop: .all))
        // No drums, no fills and no crashes: the form's swells and pickups only (`StyleForms`).
        let quiet = try Build65ArrangementTests.compose("ambient piano, no drums").project
        #expect(quiet.sections.allSatisfy { $0.transition?.fill == nil && $0.transition?.crash != true }, "\(quiet.sections.map { $0.transition?.summary ?? "-" })")
    }

    // MARK: Generators

    @Test func theTrackBuilderVariesItsDrumsAndPlaysTheKitItChose() throws {
        var templates: [String] = []
        for seed in UInt32(1)...6 {
            var brief = TrackBrief(); brief.usePreset(.jazz); brief.seed = seed
            let song = try brief.makeProject(name: "T", sourcePrompt: Self.london)
            let template = try #require(song.patterns.compactMap(\.template).first)
            templates.append(template)
            let (_, token) = try #require(GrooveLibrary.parse(template: template))
            #expect(RecordedKits.wish(for: brief, prompt: Self.london) == GrooveLibrary.KitChoice(token: token)?.wish)
        }
        for index in 1..<templates.count { #expect(templates[index] != templates[index - 1]) }
        // "Vary drums only" changes the groove too.
        var brief = TrackBrief(); brief.usePreset(.hipHop)
        let one = try brief.makeProject(name: "T", sourcePrompt: "hip hop").patterns.compactMap(\.template)
        brief.drumVariation += 1
        let two = try brief.makeProject(name: "T", sourcePrompt: "hip hop").patterns.compactMap(\.template)
        #expect(one != two)
    }

    @Test func aMachineGrooveStagesItsMachine() throws {
        var song = Project(name: "M")
        var pattern = Pattern(length: barTicks)
        pattern.drums = [DrumEvent(tick: 0, pad: 0)]
        pattern.template = "groove:house-classic@m.punch909"
        song.patterns = [pattern]
        song.tracks[1].clips = [Clip(patternID: pattern.id, start: 0, length: barTicks)]
        #expect(GrooveLibrary.machine(template: pattern.template!) == .punch909)
        let pads = try RecordedKits.addMachine(to: &song, fallback: .house)
        let machine = try PaletteEngine.kit(.punch909)
        #expect(!pads.isEmpty && pads.count == machine.count)
    }

    @Test func anotherVersionOfTheBackingPlaysAnotherGroove() throws {
        let blank = Build65ArrangementTests.blank()
        var seen: Set<String> = []
        for variation in 0..<4 {
            let brief = BackingBrief(style: "", mood: "house", form: .free, variation: variation)
            let plan = RulesBackingComposer.plan(brief, project: blank)
            let song = try ClaudeBacking.candidate(plan, brief: brief, project: blank).project
            seen.insert(song.patterns.compactMap(\.template).sorted().joined(separator: ","))
        }
        #expect(seen.count == 4, "\(seen)")
        // Regenerating over a song avoids its groove.
        let brief = BackingBrief(style: "", mood: "funk", form: .free)
        let plan = RulesBackingComposer.plan(brief, project: blank)
        let first = try ClaudeBacking.candidate(plan, brief: brief, project: blank).project
        let again = try ClaudeBacking.candidate(plan, brief: brief, project: first).project
        let before = GrooveFingerprint.of(project: first), after = GrooveFingerprint.of(project: again)
        #expect(before != nil && before?.pattern != after?.pattern, "\(String(describing: before?.pattern)) \(String(describing: after?.pattern))")
    }
}
