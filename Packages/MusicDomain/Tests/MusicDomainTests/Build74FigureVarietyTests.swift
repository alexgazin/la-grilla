import Foundation
import Testing
@testable import MusicDomain

/// 74 · Figure variety: seeded variants of the chord and bass figures and the genre's texture/bass
/// pairs, so tracks stop circling the same few figures.
struct Build74FigureVarietyTests {
    private func describe(_ hits: [BackingRender.Hit]) -> String { hits.map { "\($0.step):\($0.length):\($0.accent)" }.joined(separator: " ") }
    private func describe(_ hits: [BackingRender.BassHit]) -> String { hits.map { "\($0.step):\($0.length):\($0.tone):\($0.accent)" }.joined(separator: " ") }
    private func unique<T: Equatable>(_ variants: [[T]]) -> Int {
        var count = 0
        for index in variants.indices where variants.indices.allSatisfy({ $0 == index || variants[$0] != variants[index] }) { count += 1 }
        return count
    }

    @Test func seedZeroIsTheClassicFigure() {
        #expect(describe(BackingRender.figure(.strum, .normal)) == "0:4:6 4:2:0 6:4:0 10:2:0 12:2:0 14:2:0")
        #expect(describe(BackingRender.figure(.pulse, .normal)) == "0:2:6 2:2:-4 4:2:6 6:2:-4 8:2:6 10:2:-4 12:2:6 14:2:-4")
        #expect(describe(BackingRender.figure(.offbeat, .normal)) == "2:1:0 6:1:0 10:1:0 14:1:0")
        #expect(describe(BackingRender.bassFigure(.walking, .normal)) == "0:4:root:4 4:4:third:0 8:4:fifth:0 12:4:approach:0")
        #expect(describe(BackingRender.bassFigure(.rootFifth, .normal)) == "0:8:root:4 8:8:fifth:0")
        #expect(describe(BackingRender.bassFigure(.syncopated, .dense)) == "0:3:root:6 3:2:root:-6 6:2:fifth:0 10:2:octave:0 12:3:root:0 14:1:fifth:-8 15:1:octave:-8")
        for texture in ChordTexture.allCases {
            for energy in SectionEnergy.allCases {
                #expect(BackingRender.figure(texture, energy, seed: 0) == BackingRender.legacyFigure(texture, energy))
                #expect(BackingRender.figure(texture, energy, variant: 0) == BackingRender.legacyFigure(texture, energy))
            }
        }
        for style in BassStyle.allCases {
            for energy in SectionEnergy.allCases { #expect(BackingRender.bassFigure(style, energy, seed: 0) == BackingRender.legacyBassFigure(style, energy)) }
        }
    }

    @Test func determinism() {
        for texture in ChordTexture.allCases {
            for seed in [1, 7, 12345, UInt64.max] as [UInt64] {
                #expect(BackingRender.figure(texture, .normal, seed: seed) == BackingRender.figure(texture, .normal, seed: seed))
            }
        }
        for seed in [1, 99, 424242] as [UInt64] {
            #expect(BackingRender.bassFigure(.walking, .dense, seed: seed) == BackingRender.bassFigure(.walking, .dense, seed: seed))
        }
    }

    @Test func sixVariantsOfEveryChordFigureMostlyDiffer() {
        for texture in ChordTexture.allCases {
            for energy in SectionEnergy.allCases {
                let variants = (0..<BackingRender.variantCount).map { BackingRender.figure(texture, energy, variant: $0) }
                if texture == .sustain || texture == .pad, energy != .dense {
                    #expect(variants.allSatisfy { $0.isEmpty }, "\(texture) \(energy): a held chord stays held")
                    continue
                }
                #expect(unique(variants) >= 5, "\(texture) \(energy): \(unique(variants)) of 6 unique")
                for hits in variants {
                    #expect(!hits.isEmpty && hits.allSatisfy { (0..<16).contains($0.step) && $0.length >= 1}, "\(texture) \(energy) stays inside the bar \(describe(hits))")
                    #expect(Set(hits.map(\.step)).count == hits.count, "\(texture) \(energy): no two hits on one step")
                }
            }
        }
    }

    @Test func sixVariantsOfEveryBassFigureMostlyDiffer() {
        for style in BassStyle.allCases {
            for energy in SectionEnergy.allCases {
                let variants = (0..<BackingRender.variantCount).map { BackingRender.bassFigure(style, energy, variant: $0) }
                if style == .held, energy != .dense {
                    #expect(variants.allSatisfy { $0.isEmpty }, "A held bass stays held")
                    continue
                }
                #expect(unique(variants) >= 5, "\(style) \(energy): \(unique(variants)) of 6 unique")
                for hits in variants {
                    #expect(!hits.isEmpty && hits.allSatisfy { (0..<16).contains($0.step) && $0.length >= 1}, "\(style) \(energy) \(describe(hits))")
                    #expect(Set(hits.map(\.step)).count == hits.count, "\(style) \(energy): no two hits on one step \(describe(hits))")
                    #expect(hits.contains { $0.step == 0 }, "\(style) \(energy) starts on the downbeat")
                }
            }
        }
    }

    @Test func variantsStayInTheirStyle() {
        for variant in 0..<BackingRender.variantCount {
            for energy in SectionEnergy.allCases {
                #expect(BackingRender.bassFigure(.held, energy, variant: variant).allSatisfy { $0.tone == .root })
                #expect(BackingRender.bassFigure(.octaves, energy, variant: variant).allSatisfy { $0.tone == .root || $0.tone == .octave })
                #expect(BackingRender.bassFigure(.rootFifth, energy, variant: variant).allSatisfy { $0.tone != .third && $0.tone != .approach })
                #expect(BackingRender.bassFigure(.eighths, energy, variant: variant).allSatisfy { $0.tone == .root || $0.tone == .octave })
                let walk = BackingRender.bassFigure(.walking, energy, variant: variant)
                #expect(walk.first?.tone == .root)
                #expect(walk.allSatisfy { $0.tone != .root || $0.step == 0 })
                if energy != .calm { #expect(walk.last?.tone == .approach, "A walk ends with an approach note") }
                #expect(BackingRender.figure(.strum, energy, variant: variant).allSatisfy { $0.pick == .strumDown || $0.pick == .strumUp })
                #expect(BackingRender.figure(.strum, energy, variant: variant).first?.pick == .strumDown)
                #expect(BackingRender.figure(.offbeat, energy, variant: variant).allSatisfy { $0.pick == .upper && $0.step % 8 != 0 })
                #expect(BackingRender.figure(.pulse, energy, variant: variant).allSatisfy { $0.pick == .chord })
            }
        }
    }

    @Test func walkingVariantsLandOnChordTonesAndApproaches() throws {
        for seed in 0..<40 as Range<UInt64> {
            var project = Project.demo()
            try BackingEditor.update([project.sections[0].id], in: &project) { $0.bass = .walking; $0.energy = .normal; $0.variety = seed }
            let index = project.tracks.firstIndex { $0.role == .bass }!
            let notes = Compiler.notes(project).filter { $0.track == index }
            let chords = project.patterns[0].chords.sorted { $0.tick < $1.tick }
            for (position, chord) in chords.enumerated() {
                let classes = Set(chord.chord.notes.map { (($0 % 12) + 12) % 12 })
                let next = chords[(position + 1) % chords.count].chord
                let nextRoot = ((next.root % 12) + 12) % 12
                let rootClass = ((chord.chord.root % 12) + 12) % 12
                for note in notes where note.tick >= chord.tick && note.tick < chord.tick + chord.duration {
                    let pc = note.pitch % 12
                    let ok = classes.contains(pc) || (pc + 1) % 12 == nextRoot || pc == (rootClass + 9) % 12 || pc == (rootClass + 8) % 12
                    #expect(ok, "seed \(seed) chord \(position): pitch class \(pc)")
                }
            }
        }
    }

    @Test func aSeedChangesTheCompiledFigureAndKeepsItDeterministic() throws {
        func compile(_ seed: UInt64?) throws -> [CompiledNote] {
            var project = Project.demo()
            try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .arpeggio; $0.bass = .syncopated; $0.energy = .normal; $0.variety = seed }
            try project.validate()
            return Compiler.notes(project)
        }
        let classic = try compile(nil)
        #expect(try compile(0) == classic, "Variety 0 is the classic figure")
        #expect(try compile(3) == compile(3))
        let seeds: [UInt64] = [1, 2, 3, 4, 5, 6, 7, 8]
        let distinct = try Set(seeds.map { seed in try compile(seed).map { "\($0.tick):\($0.pitch):\($0.track)" }.joined(separator: ",") })
        #expect(distinct.count >= 4, "Different seeds sound different")
    }

    @Test func varietyIsOptionalInTheFile() throws {
        let plain = SectionBacking(texture: .pulse)
        let data = try JSONEncoder().encode(plain)
        #expect(!String(decoding: data, as: UTF8.self).contains("variety"))
        #expect(try JSONDecoder().decode(SectionBacking.self, from: data).variety == nil)
        let seeded = SectionBacking(texture: .pulse, variety: 42)
        #expect(try JSONDecoder().decode(SectionBacking.self, from: JSONEncoder().encode(seeded)).variety == 42)
        #expect(SectionBacking(variety: 1).stored != nil)
    }

    // MARK: Genre pairs

    @Test func seedZeroKeepsTheClassicPairPerGenre() {
        let legacy: [BeatPreset.Genre: (ChordTexture, BassStyle)] = [
            .acoustic: (.handpan, .ostinato), .lofi: (.pad, .held), .trap: (.pad, .held), .drill: (.pad, .held), .phonk: (.pad, .held),
            .pop: (.pulse, .eighths), .rock: (.strum, .eighths), .house: (.offbeat, .octaves), .techno: (.offbeat, .octaves), .garage: (.offbeat, .octaves), .electro: (.offbeat, .octaves),
            .jazz: (.broken, .walking), .funk: (.offbeat, .syncopated), .reggaeton: (.offbeat, .syncopated), .afro: (.offbeat, .syncopated), .jersey: (.offbeat, .syncopated),
            .rnb: (.broken, .syncopated), .boomBap: (.broken, .syncopated), .westCoast: (.broken, .syncopated),
            .synthwave: (.arpeggio, .eighths), .chiptune: (.arpeggio, .eighths), .world: (.arpeggio, .ostinato), .dnb: (.pad, .rootFifth), .bass: (.pad, .rootFifth)]
        #expect(legacy.count == BeatPreset.Genre.allCases.count)
        for (genre, pair) in legacy {
            let now = RulesBackingComposer.defaults(for: genre)
            #expect(now.texture == pair.0 && now.bass == pair.1, "\(genre)")
        }
    }

    @Test func genresGetSeveralValidPairs() {
        for genre in BeatPreset.Genre.allCases {
            let list = RulesBackingComposer.pairs(for: genre)
            #expect(list.count >= 3 && list.count <= 4, "\(genre)")
            #expect(Set(list.map { "\($0.texture)/\($0.bass)" }).count == list.count)
        }
        for genre in [BeatPreset.Genre.pop, .rock, .lofi, .jazz, .acoustic] {
            let seen = Set((0..<100 as Range<UInt64>).map { seed -> String in
                let pair = RulesBackingComposer.defaults(for: genre, seed: seed)
                return "\(pair.texture)/\(pair.bass)"
            })
            #expect(seen.count >= 3, "\(genre): \(seen)")
            let a = RulesBackingComposer.defaults(for: genre, seed: 77), b = RulesBackingComposer.defaults(for: genre, seed: 77)
            #expect(a.texture == b.texture && a.bass == b.bass)
        }
    }

    @Test func genrePairsKeepTheGenreSound() {
        for genre in [BeatPreset.Genre.trap, .drill, .phonk, .techno, .house, .jazz] {
            #expect(RulesBackingComposer.pairs(for: genre).allSatisfy { $0.texture != .strum && $0.texture != .handpan }, "\(genre)")
        }
        #expect(RulesBackingComposer.pairs(for: .jazz).allSatisfy { $0.bass == .walking || $0.bass == .syncopated })
    }

    @Test func offlinePlanVariesOnTryAgainOnly() {
        let project = Project.demo()
        func plan(_ variation: Int) -> BackingPlan {
            var brief = BackingBrief(style: "pop", mood: "bright", form: .keep)
            brief.variation = variation
            return RulesBackingComposer.plan(brief, project: project)
        }
        #expect(plan(0) == plan(0))
        #expect(plan(2) == plan(2))
        let pairs = Set((0..<12).map { plan($0).sections.map { "\($0.texture)/\($0.bass)" }.joined() })
        #expect(pairs.count >= 2)
    }
}
