import Testing
import Foundation
@testable import MusicDomain

/// 65 · Tester feedback on build 64: an instrument chosen on a track (hang, marimba, overdrive guitar)
/// was heard in the preview but after Apply might not stick, or brought a regeneration along. Each
/// path that picks an instrument, for the three he named: the Sound sheet (browser and palettes, a
/// locked part too), Claude's instrument chips, Whole Song. Apply keeps the instrument, it is there
/// after reopening, and no note changes.
struct Build65ApplyTests {
    static let named = ["hang", "concert-marimba", "electric-overdrive"]

    static func fallback(_ name: String) throws -> (asset: SampleAsset, data: Data) {
        let samples = (0..<3_200).map { frame in Int16(8_000 * sin(Double(frame) / 9)) }
        let data = try SamplePCM(rate: 32_000, zones: [.init(pitch: 60, samples: samples)]).encode(kind: .instrument)
        return (try SampleAsset(kind: .instrument, name: name, bytes: data), data)
    }

    @Test(arguments: Build65ApplyTests.named)
    func theSoundSheetKeepsItOnALockedPartAfterReopening(_ id: String) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        var project = Project.demo()
        project.tracks[0].locked = true
        let before = Compiler.notes(project)
        // What `Session.assignSounds` writes in one edit: the fallback sample and the catalog id.
        let sound = try Self.fallback(id)
        _ = try await store.stageSample(sound.data, asset: sound.asset, projectID: project.id)
        project.tracks[0].instrumentSample = sound.asset
        project.tracks[0].studioSound = id
        try project.setInstrument(id, track: 0, chosen: true)
        #expect(Compiler.notes(project) == before, "Apply changes the sound, never the notes")
        #expect(SoundSheetAction.decide(track: project.tracks[0], palette: project.tracks[0].paletteSelection, pendingInstrument: false, applying: false) == .done)
        try await store.save(project)
        let reopened = try await store.load(project.id)
        #expect(reopened.tracks[0].studioSound == id && reopened.tracks[0].instrumentSample == sound.asset && reopened.tracks[0].locked == true)
        #expect(reopened.tracks[0].paletteSelection == nil && Compiler.notes(reopened) == before)
        // A palette picked afterwards replaces it, and says so (the sheet's button is Apply sound).
        #expect(SoundSheetAction.decide(track: reopened.tracks[0], palette: SoundPalette.warm.rawValue, pendingInstrument: false, applying: false) == .applyPalette)
        // Producer palettes keep the chosen instrument.
        #expect(PaletteEngine.defaultKept(reopened).contains(reopened.tracks[0].id))
    }

    @Test(arguments: Build65ApplyTests.named)
    func claudesInstrumentChipsChangeTheSoundOnly(_ id: String) throws {
        var project = Project.demo()
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        try project.addMelody(name: "Lead")
        let bars = 0...(project.length / barTicks - 1)
        let input = BarEditTask.Input(project: project, bars: bars, text: "arpeggio chords on \(id)", language: "en")
        let texture = SongAction(kind: "setTexture", part: 1, value: "arpeggio")
        let asked = try BarEditTask.result(BarEditPlan(explanation: "x", actions: [texture, SongAction(kind: "setInstrument", value: "chords strings-ensemble")]), input: input)
        // The musician swaps the chip (`AssistantClaude.revise`): the same edit with the new id.
        let swapped = try BarEditTask.result(BarEditPlan(explanation: "x", actions: [texture, SongAction(kind: "setInstrument", value: "chords \(id)")]), input: input)
        #expect(asked.output.actions.count == 2 && swapped.output.actions.count == 2, "\(asked.repairs)")
        #expect(Compiler.notes(asked.output.project) != Compiler.notes(project), "The edit itself changes the chords")
        #expect(swapped.output.project.tracks[0].studioSound == id)
        #expect(Compiler.notes(swapped.output.project) == Compiler.notes(asked.output.project), "The swap regenerates nothing")
        // A removed chip keeps the track's own sound and the same notes.
        let removed = try BarEditTask.result(BarEditPlan(explanation: "x", actions: [texture]), input: input)
        #expect(removed.output.project.tracks[0].studioSound == nil && Compiler.notes(removed.output.project) == Compiler.notes(asked.output.project))
        // The preview's candidate is what Apply writes: swapping twice gives the same song.
        let again = try BarEditTask.result(BarEditPlan(explanation: "x", actions: [texture, SongAction(kind: "setInstrument", value: "chords \(id)")]), input: input)
        #expect(again.output.project == swapped.output.project)
    }

    @Test(arguments: Build65ApplyTests.named)
    func wholeSongKeepsTheInstrumentChosenInThePreview(_ id: String) throws {
        let run = try WholeSongPipeline.run(WholeSongBrief(text: "handpan and bansuri flute", language: .english), mode: .rules, defaults: SoundDefaults())
        var draft = try #require(run.draft)
        let guide = try #require(draft.guideIndex)
        // 84: the hang plays the chords inside its nine notes, another instrument in its own octave: the strokes and the note names stay.
        func played(_ project: Project) -> [[Int]] { Compiler.notes(project).map { [$0.tick, $0.duration, $0.pitch % 12, $0.velocity, $0.track, $0.pad] }.sorted { $0.lexicographicallyPrecedes($1) } }
        let before = played(draft.project)
        try WholeSongRules.setInstrument(id, track: 0, in: &draft)
        try WholeSongRules.setInstrument("electric-overdrive", track: guide, in: &draft)
        #expect(draft.project.tracks[0].studioSound == id && draft.project.tracks[guide].studioSound == "electric-overdrive")
        #expect(played(draft.project) == before, "Choosing a sound in the preview regenerates nothing")
        let empty = try ProjectTemplates.make(name: "New", bpm: draft.project.bpm, root: draft.project.keyRoot, minor: draft.project.minor, bars: 4, template: .empty)
        let applied = WholeSongRules.rebase(draft.project, onto: empty, name: "Song")
        #expect(applied.tracks[0].studioSound == id && applied.tracks[guide].studioSound == "electric-overdrive")
        #expect(played(applied) == before)
        #expect(Compiler.notes(applied) == Compiler.notes(draft.project))
    }
}
