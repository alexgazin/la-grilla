import Foundation
import Testing
@testable import MusicDomain

/// 63 · Musician feedback: "when I press Apply, sometimes a completely different generation comes
/// out (the chords seem to be kept, but the picture changes)". What a screen draws and plays before
/// Apply is the song Apply writes: the builder's score picture draws the draft it saves, a brief
/// makes the same draft every time, a Whole Song preview holds the sounds Apply stages, and the
/// Assistant's mix preview is the song its mix changes make.
struct PreviewApplyParityTests {
    static let handpanForm = "Handpan and bansuri flute. Part A 4 bars chords Am, F, C, G. Part B 4 bars chords F, G, Am, E."
    static let factory = SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/FactoryInstruments")

    /// A groove song form that names catalog instruments, and the chillhop arrangement (its own timbres).
    static func briefs() throws -> [TrackBrief] {
        [try TrackBrief().suggesting(handpanForm), try TrackBrief().suggesting(ExpressiveArrangementTests().chillhop)]
    }

    @Test func theScorePictureDrawsTheDraftTheBuilderSaves() throws {
        for brief in try Self.briefs() {
            let draft = try PreparedTrackDraft.make(brief: brief, name: "Draft", factoryDirectory: Self.factory)
            let picture = try ArrangementOverview.make(brief: brief)
            let saved = try ArrangementOverview.summarize(draft.project)
            #expect(picture == saved)
        }
        // The picture's project carries the instruments the description named, as the draft does.
        let named = try PreparedTrackDraft.arrangedProject(brief: try TrackBrief().suggesting(Self.handpanForm), name: "Draft")
        #expect(named.tracks[0].studioSound == "hang" && named.tracks[3].studioSound == "concert-flute")
    }

    @Test func aBriefMakesTheSameNotesAndInstrumentsEveryTime() throws {
        for brief in try Self.briefs() {
            let first = try PreparedTrackDraft.make(brief: brief, name: "Draft", factoryDirectory: Self.factory)
            let again = try PreparedTrackDraft.make(brief: brief, name: "Draft", factoryDirectory: Self.factory)
            #expect(Compiler.notes(first.project) == Compiler.notes(again.project))
            #expect(first.project.tracks.map(\.studioSound) == again.project.tracks.map(\.studioSound))
            #expect(first.project.tracks.map { $0.instrumentSample?.sha256 } == again.project.tracks.map { $0.instrumentSample?.sha256 })
            #expect(first.project.sections.map(\.length) == again.project.sections.map(\.length))
            #expect(first.loops == again.loops)
        }
    }

    @Test func aWholeSongPreviewHoldsTheSoundsApplyStages() throws {
        let draft = try #require(try WholeSongPipeline.run(WholeSongTests.brief(), mode: .fixture).draft)
        let guide = try #require(draft.guideIndex)
        let choir = try #require(draft.project.tracks[guide].instrumentSample, "The guide plays the choir pad")
        #expect(draft.sounds.map(\.asset) == [choir], "Apply stages the guide's pad")
        // Listen holds the song with these sounds in its library (WholeSongPreviewSong.hold): every
        // sample the song plays is there, so the guide is heard on the pad Apply gives it.
        let library = try PaletteAudition.library(SampleLibrary(), kit: draft.sounds.map { (pad: -1, asset: $0.asset, data: $0.data) })
        #expect(draft.project.referencedSamples.isSubset(of: library.assets))
    }

    @Test func theAssistantsMixPreviewIsTheSongItsChangesMake() throws {
        let song = try AssistantRouteTests.song()
        let input = MixWordsTask.Input(text: "барабаны потише, больше пространства", project: song, language: "ru")
        let plan = try #require(MixWordsTask.offlinePlan(input))
        let result = try MixWordsTask.result(plan, input: input)
        let candidate = result.output.project
        #expect(candidate != song && result.output.actions.allSatisfy(\.isMix))
        // Apply commits this candidate on the revision it was made from: the same song the actions
        // give when worked out again, and a change the mixer path accepts.
        #expect(candidate == MixWords.candidate(result.output.actions, project: song))
        try MixEditValidation.validateChange(from: song, to: candidate)
    }
}
