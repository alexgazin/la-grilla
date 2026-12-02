import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · Recorded kits on the drum track (architect A5): the kit plays the pads it has, the
/// musician's own pads keep their samples, other pads keep theirs; choke groups come from the
/// catalog; beats bring their recorded kit with the synthesized one as the fallback.
struct KitRoutingTests {
    @Test func eachPadPlaysTheKitItsOwnSampleOrTheBuiltInKit() throws {
        let own = try InstrumentFixtures.padSample("My kick", seed: 1)
        let factory = try InstrumentFixtures.padSample(FactoryDrumKit.lofi.samplePrefix + "Clap", seed: 2)
        var track = Track(role: .drums)
        track.padSamples = [0: own.asset, 4: factory.asset]
        track.studioKitOwnPads = [0]
        let sources = KitRouting.sources(track: track, kitPads: [0, 1, 2, 3])
        #expect(sources[0] == .sample(own.asset), "An own pad keeps its sample over the kit")
        #expect(sources[1] == .kit && sources[2] == .kit && sources[3] == .kit)
        #expect(sources[4] == .sample(factory.asset), "A pad the kit lacks keeps its sample")
        #expect(sources[5] == .builtIn)
        #expect(KitRouting.sources(track: track, kitPads: nil) == (0..<16).map { pad in [0: KitRouting.Source.sample(own.asset), 4: .sample(factory.asset)][pad] ?? .builtIn })
        // An own pad without a sample plays the kit (nothing of its own to keep).
        track.studioKitOwnPads = [0, 1]
        #expect(KitRouting.source(pad: 1, track: track, kitPads: [1]) == .kit)
        #expect(KitRouting.ownPads(for: track) == [0, 1], "Kept as set")
        track.studioKitOwnPads = nil
        #expect(KitRouting.ownPads(for: track) == [0], "Only the musician's own sample, not the factory clap")
    }

    @Test func theLibraryRoutesTheKitOnlyToItsPads() throws {
        try InstrumentFixtures.with {
            let own = try InstrumentFixtures.padSample("My snare", seed: 4)
            let kept = try InstrumentFixtures.padSample("My cowbell", seed: 5)
            var project = Project.demo()
            project.tracks[1].padSamples = [1: own.asset, 12: kept.asset]
            try project.setKit("kit-brushes")
            #expect(project.tracks[1].studioKitOwnPads == [1, 12] && project.tracks[1].studioSound == "kit-brushes")
            try project.validate()
            var library = SampleLibrary()
            library.insert(own.bank); library.insert(kept.bank)
            let before = library.routesToken(for: project)
            let kit = try #require(try PreparedStudioBank.make(id: "kit-brushes", pcm: InstrumentFixtures.bank(pitches: [0, 1, 2, 3, 9]), ringsOut: true, kit: true))
            #expect(kit.kitPads == [0, 1, 2, 3, 9] && KitRouting.isKit(kit))
            library.insertStudio(kit)
            #expect(library.routesToken(for: project) != before, "A kit that finishes loading reaches the kernel")
            try library.withRoutes(for: project) { tracks, pads in
                let trackRoutes = UnsafeBufferPointer(start: tracks, count: 8), padRoutes = UnsafeBufferPointer(start: pads, count: 16)
                #expect(trackRoutes[1] == nil, "A kit is never a track voice")
                for pad in [0, 2, 3, 9] { #expect(padRoutes[pad] == kit.pointer, "pad \(pad) plays the kit") }
                #expect(padRoutes[1] == own.bank.pointer, "The musician's own snare stays")
                #expect(padRoutes[12] == kept.bank.pointer && padRoutes[5] == nil && padRoutes[10] == nil)
            }
            #expect(library.tiers(for: project) == [project.tracks[1].id: .core])
            // A melodic track naming a kit never plays it as an instrument.
            var wrong = project
            wrong.tracks[0].studioSound = "kit-brushes"
            try library.withRoutes(for: wrong) { tracks, _ in
                #expect(UnsafeBufferPointer(start: tracks, count: 8)[0] == nil)
            }
            #expect(library.tiers(for: wrong)[wrong.tracks[0].id] == nil, "A kit on the chord track is not a catalog track")
        }
    }

    /// Group A's sealed LGS3 banks route like studio banks: a melodic bank into its track, a recorded
    /// kit's `InstrumentBank.pointer` only into the pad routes it covers, and the token follows them.
    @Test func groupABanksRouteThroughTheLibrary() throws {
        try InstrumentFixtures.with {
            func sealed(_ id: String, pitches: [Int], flags: InstrumentBankFlags) throws -> InstrumentBank {
                let zones = pitches.enumerated().map { index, pitch in LGSampleZone3(pitch: pitch, velocityTop: 127, offset: index * 1_024, frames: 1_024) }
                let builder = try #require(InstrumentBankBuilder(rate: 32_000, zones: zones, residentFrames: zones.count * 1_024, flags: flags))
                for index in builder.pcm.indices { builder.pcm[index] = Int16(truncatingIfNeeded: (index % 64) * 300) }
                return try #require(builder.seal(id: id))
            }
            let kitBank = try sealed("kit-brushes", pitches: [0, 2, 3], flags: [.kit])
            let kit = try #require(PreparedStudioBank.wrapping(kitBank, layerCount: 1, tier: .core, kitPads: [0, 2, 3]))
            let pianoBank = try sealed("grand-steinway", pitches: [48, 60, 72], flags: [.hermite])
            let piano = try #require(PreparedStudioBank.wrapping(pianoBank, layerCount: 1, tier: .full))
            #expect(kit.pointer == kitBank.pointer && piano.pointer == pianoBank.pointer && piano.frameCount == Int(pianoBank.bytes / 2))
            var project = Project.demo()
            try project.setKit("kit-brushes")
            project.tracks[0].studioSound = "grand-steinway"
            var library = SampleLibrary()
            let before = library.routesToken(for: project)
            library.insertStudio(kit); library.insertStudio(piano)
            #expect(library.routesToken(for: project) != before)
            try library.withRoutes(for: project) { tracks, pads in
                let trackRoutes = UnsafeBufferPointer(start: tracks, count: 8), padRoutes = UnsafeBufferPointer(start: pads, count: 16)
                #expect(trackRoutes[0] == pianoBank.pointer && trackRoutes[1] == nil)
                for pad in 0..<16 { #expect((padRoutes[pad] == kitBank.pointer) == [0, 2, 3].contains(pad), "pad \(pad)") }
            }
            #expect(library.tiers(for: project) == [project.tracks[0].id: .full, project.tracks[1].id: .core])
            #expect(PreparedStudioBank.wrapping(kitBank, layerCount: 1, tier: .fallback) == nil)
        }
    }

    @Test func aKitWithoutZoneFactsUsesItsLabelledPads() throws {
        try InstrumentFixtures.with {
            var track = Track(role: .drums); track.studioSound = "kit-studio"
            #expect(KitRouting.kitPads(track: track, bank: nil) == [0, 1, 2, 3, 5, 9, 10])
            track.studioSound = "kit-unknown"
            #expect(KitRouting.kitPads(track: track, bank: nil) == Set(0..<16))
        }
        #expect(throws: SampleError.self) { try PreparedStudioBank.make(id: "kit-x", pcm: InstrumentFixtures.bank(pitches: [40, 41]), kit: true) }
    }

    @Test func choosingAKitWritesItsChokeGroupsAndKeepsTheMusiciansPads() throws {
        try InstrumentFixtures.with {
            var project = Project.demo()
            try project.setKit("kit-brushes")
            #expect(project.tracks[1].dynamics?.chokeGroups == [[2, 3]], "Closed and open hat choke each other")
            #expect(KitRouting.chokeGroups(for: project.tracks[1]) == [[2, 3]])
            #expect(project.tracks[1].studioKitOwnPads == nil)
            // Its own groups stay.
            var custom = Project.demo()
            custom.tracks[1].dynamics = TrackDynamics(chokeGroups: [[9, 10]], sidechainDB: 3)
            try custom.setKit("kit-rock")
            #expect(custom.tracks[1].dynamics == TrackDynamics(chokeGroups: [[9, 10]], sidechainDB: 3))
            // Nil gives the pads back; a melodic id or a locked track is refused.
            try project.setKit(nil)
            #expect(project.tracks[1].studioSound == nil && project.tracks[1].studioKitOwnPads == nil)
            #expect(throws: MusicError.self) { try project.setKit("trumpet") }
            project.tracks[1].locked = true
            #expect(throws: MusicError.self) { try project.setKit("kit-rock") }
            #expect(throws: MusicError.self) { try project.setInstrument("kit-rock", track: 0) }
            #expect(throws: MusicError.self) { try project.setInstrument("trumpet", track: 1) }
            var plain = Track(role: .drums); plain.studioSound = "kit-brushes"
            #expect(KitRouting.chokeGroups(for: plain) == [[2, 3]], "Described as data in the catalog")
        }
    }

    @Test func beatsBringTheirRecordedKitOverTheSynthesizedPads() throws {
        let rock = try #require(BeatPreset.presets(.rock).first)
        let techno = try #require(BeatPreset.presets(.techno).first)
        #expect(rock.recordedKit == "kit-rock" && techno.recordedKit == nil, "The shipped catalog has the rock kit")
        try InstrumentFixtures.with {
            #expect(rock.recordedKit == "kit-rock" && techno.recordedKit == nil, "Electronic styles keep their machines")
            #expect(BeatPreset.library.filter { $0.genre == .jazz }.allSatisfy { $0.recordedKit == "kit-brushes" })
            #expect(BeatDraft(rock, recordedKits: false).recordedKit == nil, "UI tests see nothing new")
            let draft = BeatDraft(rock, recordedKits: true)
            #expect(draft.recordedKit == "kit-rock")
            let pads = try PaletteEngine.kit(draft.kit)
            let kit = Dictionary(uniqueKeysWithValues: pads.map { ($0.pad, $0.asset) })
            let project = Project.demo()
            let applied = try BeatMachine.candidate(project, draft: draft, scope: .song, kit: kit, bass: nil)
            #expect(applied.tracks[1].studioSound == "kit-rock" && applied.tracks[1].padSamples == kit, "The synthesized kit stays the fallback")
            #expect(applied.tracks[1].studioKitOwnPads == nil, "Factory pads are not the musician's own")
            var synth = draft; synth.recordedKit = nil
            let back = try BeatMachine.candidate(applied, draft: synth, scope: .song, kit: kit, bass: nil)
            #expect(back.tracks[1].studioSound == nil, "A synthesized beat takes the recorded kit away")
        }
        // Without a recorded kit the beat machine changes nothing it did not change in 58.
        let classic = try BeatMachine.candidate(Project.demo(), draft: BeatDraft(techno, recordedKits: true), scope: .song,
                                                kit: Dictionary(uniqueKeysWithValues: try PaletteEngine.kit(techno.kit).map { ($0.pad, $0.asset) }), bass: nil)
        #expect(classic.tracks[1].studioSound == nil && classic.tracks[1].studioKitOwnPads == nil)
    }
}
