import Foundation
import Testing
@testable import MusicDomain

/// 84 · "Solo tabla, dha, tin, bayan" played a tabla without its bayan (pad 6 in no bar of six versions out of eight) under a piano, and
/// «соло табла, баян» an accordion. Drums asked for alone play alone, in cycles that turn, from the first bar to the last.
@Suite struct Build84SoloDrumsTests {
    static let note = InstrumentRequest.note("The drums you named play without a band. Its tracks are muted; turn them on in the mixer.")
    /// The sounds heard beside the drums.
    static func others(_ project: Project) -> [String] {
        let notes = Set(Compiler.notes(project).map(\.track))
        return project.tracks.enumerated().filter { $0.element.role != .drums && !$0.element.mute && notes.contains($0.offset) }.map { $0.element.studioSound ?? $0.element.displayName }
    }

    @Test(arguments: ["solo tabla, dha, tin, bayan", "соло табла, баян", "соло на табле", "only tabla"])
    func onlyTheTablaPlays(_ words: String) throws {
        for variation in 0..<8 {
            let result = try Build84HandDrumsTests.song(words, variation: variation, packs: variation % 2 == 0 ? Build84HandDrumsTests.allPacks : [], tempo: variation < 4 ? 120 : 84), project = result.project
            try project.validate()
            #expect(Build84HandDrumsTests.kit(project) == HandDrums.tablaID && Self.others(project).isEmpty, "\(words) v\(variation): \(Self.others(project))")
            #expect(result.repairs.contains(Self.note), "\(result.repairs)")
            let bars = Build84HandDrumsTests.bars(project), length = (project.sections.map { $0.start + $0.length }.max() ?? 0) / barTicks
            #expect((0..<length).allSatisfy { bars[$0]?.isEmpty == false }, "\(words) v\(variation): every one of the \(length) bars")
            // The glide of the bayan in every cycle: two bars of tintal at most.
            let glides = Set(bars.filter { $0.value.contains { $0.pad == 6 } }.keys)
            #expect((0..<(length - 1)).allSatisfy { glides.contains($0) || glides.contains($0 + 1) }, "\(words) v\(variation): the glide in bars \(glides.sorted())")
            let shapes = Set(bars.values.map(Build84SoftBeatsTests.shape))
            #expect(shapes.count > 15 && shapes.count * 3 > length, "\(words) v\(variation): \(shapes.count) different bars of \(length)")
        }
    }

    @Test func otherDrumsPlayAloneToo() throws {
        for (words, kit) in [("solo cajon", "kit-cajon"), ("соло на дарбуке", HandDrums.kitID), ("just congas", "kit-hand-percussion")] {
            for plan in [nil, Build84HandDrumsTests.answer("none"), Build84HandDrumsTests.answer("pop-four")] {
                let project = try Build84HandDrumsTests.song(words, plan: plan).project, bars = Build84HandDrumsTests.bars(project)
                #expect(Build84HandDrumsTests.kit(project) == kit && Self.others(project).isEmpty, "\(words): \(Build84HandDrumsTests.kit(project) ?? "-"), \(Self.others(project))")
                #expect(bars.count * barTicks >= (project.sections.map { $0.start + $0.length }.max() ?? 0), "\(words): \(bars.count) bars")
            }
        }
    }

    @Test func aTanpuraMayHumBesideThem() throws {
        let project = try Build84HandDrumsTests.song("solo tabla with a tanpura").project
        #expect(Self.others(project) == [TanpuraDrone.sound], "\(Self.others(project))")
    }

    static func next(_ words: String, over project: Project) throws -> Project {
        let brief = BackingBrief(style: words, mood: "", keepKeyAndTempo: false, form: .free, variation: 0)
        return try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: project), brief: brief, project: project).project
    }

    /// The next song of the same project is a band again; a track the musician muted stays muted.
    @Test func theNextSongIsNotMuted() throws {
        let solo = try Build84HandDrumsTests.song("solo tabla").project
        #expect(solo.tracks.contains { $0.mute })
        let band = try Self.next("funk with rhodes and brass", over: solo)
        #expect(!band.tracks.contains { $0.mute } && Self.others(band).count > 1, "\(band.tracks.map { "\($0.displayName) \($0.mute)" })")
        var muted = try ProjectTemplates.make(name: "Blank", bpm: 120, root: 0, minor: false, bars: 4, template: .empty)
        muted.tracks[0].mute = true
        #expect(try Self.next("funk with rhodes and brass", over: Self.next("solo tabla", over: muted)).tracks[0].mute)
    }

    /// The musician's own melody plays on over the tabla, and the band comes back under it.
    @Test func aMelodyOfTheMusiciansOwnIsNotMuted() throws {
        var mine = try ProjectTemplates.make(name: "Blank", bpm: 120, root: 0, minor: false, bars: 4, template: .empty)
        try mine.addMelody()
        let id = try #require(mine.tracks.last?.id), pattern = try #require(mine.patterns.firstIndex { $0.id == mine.tracks.last?.clips.first?.patternID })
        mine.patterns[pattern].notes = [NoteEvent(tick: 0, pitch: 62), NoteEvent(tick: ppq, pitch: 65)]
        let solo = try Self.next("solo tabla", over: mine)
        #expect(solo.tracks.first { $0.id == id }?.mute == false && solo.tracks.contains { $0.role == .harmony && $0.mute })
        let band = try Self.next("funk with rhodes and brass", over: solo)
        #expect(band.tracks.contains { $0.id == id } && !band.tracks.contains { $0.mute }, "\(band.tracks.map { "\($0.displayName) \($0.mute)" })")
    }

    @Test func theWordsAskForThemAlone() {
        for words in ["solo tabla, dha, tin, bayan", "соло табла, баян", "tabla solo", "соло на табле", "только дарбука", "only cajon", "just congas", "solo tabla and tanpura", "tabla only"] { #expect(HandDrums.alone(words), "\(words)") }
        for words in ["tabla and sitar", "solo handpan", "solo piano with a tabla", "guitar solo, tabla", "handpan solo", "соло на гитаре, кахон", "tabla", "no solo tabla", "drums and bass", ""] { #expect(!HandDrums.alone(words), "\(words)") }
    }

    /// «Баян» beside a tabla is its low drum, elsewhere the accordion.
    @Test func theBayanOfATablaIsNoAccordion() {
        func sounds(_ words: String) -> [String] { InstrumentRequest.instruments(in: words).map(\.id) }
        #expect(sounds("соло табла, баян") == ["kit-tabla"] && sounds("табла, баян и ситар").contains("accordion") == false)
        #expect(sounds("баян и гитара").first == "accordion" && Set(sounds("табла и аккордеон")) == ["kit-tabla", "accordion"])
    }
}
