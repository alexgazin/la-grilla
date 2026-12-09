import Testing
import Foundation
@testable import MusicDomain

/// 63 · A timbre applied from the Sound sheet sticks: a locked part takes the instrument its
/// musician chooses, choosing the same sound again reuses its file (no creep toward the sample
/// limit), the sheet's main button never drops an instrument chosen in the browser, and producer
/// palettes keep a track that plays a chosen instrument.
struct Build63SoundSheetTests {
    @Test func aChosenInstrumentReachesALockedPart() throws {
        try InstrumentFixtures.with {
            var project = Project.demo()
            project.tracks[0].locked = true
            // Generators, Claude and phrase edits still keep a locked part.
            #expect(throws: MusicError.self) { try project.setInstrument("strings-ensemble", track: 0) }
            #expect(project.tracks[0].studioSound == nil)
            // The musician's own choice in the Sound sheet reaches it, and the lock stays.
            try project.setInstrument("strings-ensemble", track: 0, chosen: true)
            #expect(project.tracks[0].studioSound == "strings-ensemble" && project.tracks[0].locked == true)
            try project.validate()
            // A chosen instrument is still checked: no kit on chords, no instrument on the drums.
            #expect(throws: MusicError.self) { try project.setInstrument("kit-rock", track: 0, chosen: true) }
            #expect(throws: MusicError.self) { try project.setInstrument("trumpet", track: 1, chosen: true) }
            // The same for a recorded kit on a locked drum track.
            project.tracks[1].locked = true
            #expect(throws: MusicError.self) { try project.setKit("kit-rock") }
            try project.setKit("kit-rock", chosen: true)
            #expect(project.tracks[1].studioSound == "kit-rock" && project.tracks[1].locked == true)
            #expect(throws: MusicError.self) { try project.setKit("trumpet", chosen: true) }
            try project.validate()
        }
    }

    /// The musician's report: "reopening the project brings the original back". What the sheet writes
    /// (the catalog id and its fallback sample, on a locked part too) is what the project opens with.
    @Test func theChosenInstrumentIsStillThereAfterReopening() async throws {
        try await InstrumentFixtures.with {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = ProjectStore(root: root)
            var project = Project.demo()
            project.tracks[0].locked = true
            let samples = (0..<3_200).map { frame in Int16(8_000 * sin(Double(frame) / 9)) }
            let data = try SamplePCM(rate: 32_000, zones: [.init(pitch: 60, samples: samples)]).encode(kind: .instrument)
            let fallback = try SampleAsset(kind: .instrument, name: "Marimba", bytes: data)
            _ = try await store.stageSample(data, asset: fallback, projectID: project.id)
            project.tracks[0].instrumentSample = fallback
            try project.setInstrument("glockenspiel", track: 0, chosen: true)
            try await store.save(project)
            let reopened = try await store.load(project.id)
            #expect(reopened.tracks[0].studioSound == "glockenspiel" && reopened.tracks[0].instrumentSample == fallback)
            #expect(reopened.tracks[0].locked == true)
            #expect(reopened.tracks[0].paletteSelection == nil, "The sheet opens on the instrument, not on a palette")
            let library = try await store.loadSamples(for: reopened)
            #expect(library.assets == [fallback])
        }
    }

    @Test func choosingTheSameSoundAgainReusesItsFile() throws {
        let bytes = Data((0..<4_096).map { UInt8($0 % 251) })
        let first = try SampleAsset(kind: .instrument, name: "Marimba", bytes: bytes)
        let again = try SampleAsset(kind: .instrument, name: "Marimba", bytes: bytes)
        let ringing = try SampleAsset(kind: .instrument, name: "Marimba", bytes: bytes, ringsOut: true)
        let renamed = try SampleAsset(kind: .instrument, name: "Hang", bytes: bytes)
        let other = try SampleAsset(kind: .instrument, name: "Marimba", bytes: Data(bytes.reversed()))
        #expect(first.id != again.id && again.sameSound(as: first) && first.sameSound(as: again))
        #expect(again.reusable(in: [first, ringing, renamed, other]) == first, "Marimba again uses the Marimba file already staged")
        #expect(again.reusable(in: [ringing, renamed, other]) == nil, "Other options, another name or other bytes are another sound")
        #expect(again.reusable(in: []) == nil)
        // Several copies (from before 63): always the same one.
        let twin = try SampleAsset(kind: .instrument, name: "Marimba", bytes: bytes)
        let lowest = [first, twin].min { lhs, rhs in lhs.id.uuidString < rhs.id.uuidString }
        #expect(again.reusable(in: [first, twin]) == lowest && again.reusable(in: [twin, first]) == lowest)
    }

    @Test func theSheetsButtonNeverDropsAChosenInstrument() {
        var warm = Track(role: .harmony)
        warm.presetVersion = SoundPalette.warm.rawValue
        let current = warm.paletteSelection
        #expect(current == SoundPalette.warm.rawValue)
        #expect(SoundSheetAction.decide(track: warm, palette: current, pendingInstrument: false, applying: false) == .unchanged)
        #expect(SoundSheetAction.decide(track: warm, palette: SoundPalette.bright.rawValue, pendingInstrument: false, applying: false) == .applyPalette)
        // Back from the browser with Marimba chosen but not applied: the button offers Marimba, never
        // the palette that plays now.
        #expect(SoundSheetAction.decide(track: warm, palette: current, pendingInstrument: true, applying: false) == .applyInstrument)
        // While it is put on the track the button waits.
        #expect(SoundSheetAction.decide(track: warm, palette: current, pendingInstrument: true, applying: true) == .applying)
        #expect(SoundSheetAction.decide(track: warm, palette: nil, pendingInstrument: false, applying: true) == .applying)
        #expect(!SoundSheetAction.applying.enabled && !SoundSheetAction.unchanged.enabled)
        #expect(SoundSheetAction.applyInstrument.enabled && SoundSheetAction.applyPalette.enabled && SoundSheetAction.done.enabled)
        // Once the instrument plays, the sheet starts on no palette and only closes.
        var marimba = warm
        marimba.studioSound = "marimba"
        #expect(marimba.paletteSelection == nil)
        #expect(SoundSheetAction.decide(track: marimba, palette: marimba.paletteSelection, pendingInstrument: false, applying: false) == .done)
        // A palette picked after that replaces the instrument (the sheet says so).
        #expect(SoundSheetAction.decide(track: marimba, palette: SoundPalette.warm.rawValue, pendingInstrument: false, applying: false) == .applyPalette)
    }

    @Test func producerPalettesKeepATrackThatPlaysAChosenInstrument() throws {
        try InstrumentFixtures.with {
            var project = Project.demo()
            // Named the way Claude or a whole song names it: the catalog id without a sample of its own.
            try project.setInstrument("strings-ensemble", track: 0)
            #expect(project.tracks[0].instrumentSample == nil)
            let kept = PaletteEngine.defaultKept(project)
            #expect(kept.contains(project.tracks[0].id), "Apply palette keeps the strings")
            #expect(!kept.contains(project.tracks[2].id), "A track on its built-in sound still takes the palette")
            try project.setKit("kit-rock")
            #expect(PaletteEngine.defaultKept(project).contains(project.tracks[1].id), "And the recorded kit")
        }
    }
}
