import AudioDSP
import Foundation
import Testing
@testable import MusicDomain

/// 58 · Р8: the LGS2 format, its manifest, the loader against the kernel contract, the v1
/// fallback in the routes, and that projects, archives and remix links only carry the id.
/// The fixture is a small synthetic bank; tests that need a built bank run only once the kernel
/// builds LGS2 (group A) and otherwise check the graceful fallback.
struct StudioSoundTests {
    /// 2 pitches × 3 layers; pitch 60's middle layer has two variants.
    static func fixture() -> StudioSoundPCM {
        var zones: [StudioSoundPCM.Zone] = []
        for pitch in [48, 60] {
            let frequency = 440 * pow(2.0, Double(pitch - 69) / 12)
            for (layer, top) in [60, 104, 127].enumerated() {
                let variants = pitch == 60 && top == 104 ? 2 : 1
                for variant in 0..<variants {
                    let level = Double(3_000 * (layer + 1) + 500 * variant)
                    let samples = (0..<1_600).map { frame in Int16(level * sin(2 * Double.pi * frequency * Double(frame) / 32_000)) }
                    zones.append(.init(pitch: pitch, velocityTop: top, variant: variant, samples: samples))
                }
            }
        }
        return StudioSoundPCM(rate: 32_000, zones: zones)
    }

    /// The fixture as an encoder would ship it: a stream with silent gaps and its manifest.
    static func shipped(_ pcm: StudioSoundPCM, gap: Int = 64) -> (manifest: StudioSoundManifest, stream: [Int16]) {
        var stream = [Int16](repeating: 0, count: gap)
        var zones: [StudioSoundManifest.Zone] = []
        for zone in pcm.zones {
            zones.append(.init(pitch: zone.pitch, top: zone.velocityTop, variant: zone.variant, start: stream.count, frames: zone.samples.count))
            stream += zone.samples + [Int16](repeating: 0, count: gap)
        }
        let manifest = StudioSoundManifest(file: "fixture.m4a", codec: "aac-lc 128k mono", rate: pcm.rate, priming: 1024, frames: stream.count,
                                           bytes: 1_000, sha256: String(repeating: "a", count: 64), fallback: "piano",
                                           source: .init(collection: "meta-piano", commit: "514c926efecdb3c7812bf00eedf8e5c8d61dd681", license: "CC0-1.0"),
                                           layers: [.init(source: "Vel01", top: 60), .init(source: "Vel02", top: 104), .init(source: "Vel04", top: 127)],
                                           zones: zones)
        return (manifest, stream)
    }

    private func throwsInvalid(_ zones: [StudioSoundPCM.Zone], rate: Int = 32_000) -> Bool {
        (try? StudioSoundPCM(rate: rate, zones: zones).validate()) == nil
    }

    @Test func fixtureRoundTripsThroughTheLGS2Container() throws {
        let pcm = Self.fixture()
        try pcm.validate()
        #expect(pcm.layers == [60, 104, 127] && pcm.zones.count == 7 && pcm.frameCount == 7 * 1_600)
        let data = try pcm.encode()
        #expect(data.prefix(4).elementsEqual("LGS2".utf8))
        let decoded = try StudioSoundPCM.decode(data)
        #expect(decoded.rate == pcm.rate && decoded.zones == pcm.zones)
        #expect((try? StudioSoundPCM.decode(data.dropLast(2))) == nil, "a truncated file is refused")
        var damaged = data; damaged[0] = UInt8(ascii: "X")
        #expect((try? StudioSoundPCM.decode(damaged)) == nil, "the magic is checked")
        #expect((try? StudioSoundPCM.decode(Data("LGS1".utf8) + data.dropFirst(4))) == nil, "an LGS1 file is not LGS2")
    }

    @Test func zoneRulesMatchTheKernelContract() {
        let zones = Self.fixture().zones
        let tone = zones[0].samples
        #expect(throwsInvalid(Array(zones.reversed())), "zones rise by pitch, layer and variant")
        #expect(throwsInvalid(zones + [zones[0]]), "no duplicate zone")
        #expect(throwsInvalid(zones.filter { $0.velocityTop != 127 }), "the hardest layer reaches 127")
        #expect(throwsInvalid([.init(pitch: 60, velocityTop: 127, variant: 1, samples: tone)]), "variants start at 0")
        #expect(throwsInvalid([.init(pitch: 60, velocityTop: 127, samples: tone), .init(pitch: 60, velocityTop: 127, variant: 2, samples: tone)]), "variants have no gaps")
        #expect(throwsInvalid([.init(pitch: 60, velocityTop: 128, samples: tone)]), "velocityTop is 1…127")
        #expect(throwsInvalid([.init(pitch: 128, velocityTop: 127, samples: tone)]), "pitch is 0…127")
        #expect(throwsInvalid([.init(pitch: 60, velocityTop: 127, samples: Array(tone.prefix(16)))]), "a zone has at least 32 frames")
        #expect(throwsInvalid([.init(pitch: 60, velocityTop: 127, samples: tone, loopStart: 1_000)]), "a loop leaves 1024 frames")
        #expect(throwsInvalid([.init(pitch: 60, velocityTop: 127, samples: tone)], rate: 96_000))
        // At most 8 layers (distinct velocityTop values).
        let nine = (0..<9).map { index in StudioSoundPCM.Zone(pitch: 60, velocityTop: 127 - 8 + index, samples: tone) }
        #expect(throwsInvalid(nine))
        #expect(!throwsInvalid(Array(nine.dropFirst())))
        // A bank that rings out has no loops.
        let looped = StudioSoundPCM(rate: 32_000, zones: [.init(pitch: 60, velocityTop: 127, samples: [Int16](repeating: 0, count: 2_048), loopStart: 1_000)])
        #expect(throws: SampleError.self) { try PreparedStudioBank.make(id: "piano-v2", pcm: looped, ringsOut: true) }
        // 384 zones at most, 8 000 000 frames at most.
        let many = (0..<385).map { index in StudioSoundPCM.Zone(pitch: index / 4, velocityTop: 127, variant: index % 4, samples: Array(tone.prefix(32))) }
        #expect(throwsInvalid(many))
        #expect(!throwsInvalid(Array(many.prefix(384))))
        let long = [Int16](repeating: 0, count: 256_000)
        let heavy = (0..<32).map { index in StudioSoundPCM.Zone(pitch: index, velocityTop: 127, samples: long) }
        #expect(throwsInvalid(heavy), "32 × 256 000 frames is past 8 000 000")
        #expect(!throwsInvalid(Array(heavy.prefix(31))))
    }

    @Test func manifestCutsTheDecodedStreamIntoZones() throws {
        let pcm = Self.fixture()
        let (manifest, stream) = Self.shipped(pcm)
        try manifest.validate()
        let cut = try StudioSoundPCM(manifest: manifest, stream: stream)
        #expect(cut.zones == pcm.zones)
        #expect((try? StudioSoundPCM(manifest: manifest, stream: Array(stream.dropLast()))) == nil, "the frame count must match")
        // The manifest's JSON is the shipped "v2" section's shape.
        let json = try JSONEncoder().encode(["v2": ["fixture": manifest]])
        #expect(try StudioSoundManifest.catalog(from: json)["fixture"] == manifest)
        #expect(try StudioSoundManifest.catalog(from: Data("{\"piano\":{}}".utf8)).isEmpty, "a v1-only manifest has no studio sounds")
    }

    @Test func manifestRejectsWhatCannotShip() {
        let (good, _) = Self.shipped(Self.fixture())
        func invalid(_ change: (inout StudioSoundManifest) -> Void) -> Bool {
            var manifest = good; change(&manifest)
            return (try? manifest.validate()) == nil
        }
        #expect(invalid { $0.source.license = "CC-BY-4.0" }, "only CC0 recordings ship")
        #expect(invalid { $0.format = "LGS1" })
        #expect(invalid { $0.sha256 = "ABC" })
        #expect(invalid { $0.file = "../piano.m4a" })
        #expect(invalid { $0.layers.removeLast() }, "the layers end at 127")
        #expect(invalid { $0.layers = [.init(source: "Vel02", top: 104), .init(source: "Vel01", top: 60), .init(source: "Vel04", top: 127)] })
        #expect(invalid { $0.zones[1].start = $0.zones[0].start + 10 }, "zones never overlap")
        #expect(invalid { $0.zones[$0.zones.count - 1].start = $0.frames - 10 }, "zones stay inside the stream")
        #expect(invalid { $0.layers.insert(.init(source: "Vel03", top: 110), at: 2) }, "every layer has zones")
    }

    @Test func kernelTableIsContiguousInZoneOrder() {
        let pcm = Self.fixture()
        let table = pcm.kernelTable()
        #expect(table.zones.count == pcm.zones.count && table.pcm.count == pcm.frameCount)
        var offset: Int32 = 0
        for (entry, zone) in zip(table.zones, pcm.zones) {
            #expect(entry.pitch == Int32(zone.pitch) && entry.velocityTop == Int32(zone.velocityTop) && entry.variant == Int32(zone.variant))
            #expect(entry.offset == offset && entry.frames == Int32(zone.samples.count) && entry.loopStart == 0)
            #expect(Array(table.pcm[Int(entry.offset)..<Int(entry.offset + entry.frames)]) == zone.samples)
            offset += entry.frames
        }
    }

    @Test func loaderReturnsNilGracefullyUntilTheKernelBuildsBanks() throws {
        let bank = try PreparedStudioBank.make(id: "piano-v2", pcm: Self.fixture())
        if StudioSoundPCM.kernelSupportsLGS2 {
            let built = try #require(bank)
            #expect(built.id == "piano-v2" && built.layerCount == 3 && built.frameCount == 7 * 1_600)
        } else {
            #expect(bank == nil, "the step-0 kernel refuses, so the caller keeps v1")
        }
        #expect(throws: SampleError.self) { try PreparedStudioBank.make(id: "Piano V2", pcm: Self.fixture()) }
        #expect(throws: SampleError.self) { try PreparedStudioBank.make(id: "piano-v2", pcm: StudioSoundPCM(rate: 32_000, zones: [])) }
    }

    private func v1() throws -> (SampleAsset, PreparedSampleBank) {
        let samples = (0..<3_200).map { frame in Int16(8_000 * sin(Double(frame) / 12)) }
        let data = try SamplePCM(rate: 32_000, zones: [.init(pitch: 60, samples: samples)]).encode(kind: .instrument)
        let asset = try SampleAsset(kind: .instrument, name: "Acoustic piano", bytes: data)
        return (asset, try PreparedSampleBank(asset: asset, data: data))
    }

    @Test func routesPlayALoadedStudioBankElseTheV1Recording() throws {
        let (asset, bank) = try v1()
        var project = Project.demo()
        project.tracks[0].instrumentSample = asset
        project.tracks[0].studioSound = StudioSound.pianoV2.rawValue
        try project.validate()
        var library = SampleLibrary()
        library.insert(bank)
        func route(_ library: SampleLibrary) throws -> OpaquePointer? { try library.withRoutes(for: project) { tracks, _ in tracks?[0] } }
        // Not loaded: the v1 recording plays.
        #expect(try route(library) == bank.pointer)
        #expect(!library.playsStudioSound(project.tracks[0]))
        if let studio = try PreparedStudioBank.make(id: StudioSound.pianoV2.rawValue, pcm: Self.fixture()) {
            library.insertStudio(studio)
            #expect(try route(library) == studio.pointer)
            #expect(library.playsStudioSound(project.tracks[0]))
            // retainOnly keeps studio banks (they are not project samples); retainStudio drops them.
            library.retainOnly([asset])
            #expect(library.studioSounds == ["piano-v2"])
            library.retainStudio([])
            #expect(try route(library) == bank.pointer)
        } else {
            #expect(!StudioSoundPCM.kernelSupportsLGS2)
        }
        // A classic track (no id) is untouched by any studio bank.
        project.tracks[0].studioSound = nil
        #expect(try route(library) == bank.pointer)
    }

    @Test func anUnknownStudioIdStaysValidAndPlaysV1() throws {
        let (asset, bank) = try v1()
        var project = Project.demo()
        project.tracks[0].instrumentSample = asset
        project.tracks[0].studioSound = "nylon-v3"
        try project.validate()
        var library = SampleLibrary()
        library.insert(bank)
        library.insertStudioSounds(for: project, from: StudioSoundCache())
        #expect(library.studioSounds.isEmpty)
        #expect(try library.withRoutes(for: project) { tracks, _ in tracks?[0] } == bank.pointer)
        project.tracks[0].studioSound = "Piano V2!"
        #expect(throws: MusicError.self) { try project.validate() }
    }

    @Test func cacheBuildsOnceAndSkipsWhatCannotOpen() throws {
        let cache = StudioSoundCache()
        let calls = Counter()
        cache.register { id in
            calls.add()
            guard id == "piano-v2" else { throw SampleError.unavailable }
            return try PreparedStudioBank.make(id: id, pcm: StudioSoundTests.fixture())
        }
        var project = Project.demo()
        project.tracks[0].studioSound = "piano-v2"
        project.tracks[1].studioSound = "steel-guitar"
        var library = SampleLibrary()
        library.insertStudioSounds(for: project, from: cache)
        if StudioSoundPCM.kernelSupportsLGS2 {
            #expect(library.studioSounds == ["piano-v2"], "the guitar failed to open and plays v1")
            library.insertStudioSounds(for: project, from: cache)
            #expect(cache.cached("piano-v2") != nil)
        } else {
            #expect(library.studioSounds.isEmpty, "nothing to build yet: every track plays v1")
        }
        cache.purge()
        #expect(cache.ids.isEmpty)
        #expect(calls.value >= 2)
    }

    @Test func projectsArchivesAndRemixLinksCarryOnlyTheId() throws {
        let (asset, _) = try v1()
        var project = Project.demo()
        project.license = SongLicense.attribution.rawValue
        project.tracks[0].instrumentSample = asset
        let samples = (0..<3_200).map { frame in Int16(8_000 * sin(Double(frame) / 12)) }
        let data = try SamplePCM(rate: 32_000, zones: [.init(pitch: 60, samples: samples)]).encode(kind: .instrument)
        let assets = [asset.relativePath: data]
        let classic = try PortableProject.data(project, assets: assets)
        var studio = project
        studio.tracks[0].studioSound = StudioSound.pianoV2.rawValue
        #expect(studio.referencedSamples == project.referencedSamples, "the recording is never copied into the project")
        let archived = try PortableProject.data(studio, assets: assets)
        #expect(archived.count - classic.count < 200, "the archive grows by the id only (\(archived.count - classic.count) bytes)")
        let json = String(decoding: try JSONEncoder().encode(studio), as: UTF8.self)
        #expect(json.contains("\"studioSound\":\"piano-v2\""))
        #expect(!String(decoding: try JSONEncoder().encode(project), as: UTF8.self).contains("studioSound"), "a classic song saves no new key")
        let payload = try RemixLink.payload(studio, author: nil)
        let copy = try RemixLink.project(from: payload)
        #expect(copy.tracks[0].studioSound == "piano-v2")
        #expect(try RemixLink.project(from: RemixLink.payload(project, author: nil)).tracks[0].studioSound == nil)
    }

    @Test func newSongsNameTheStudioPianoOrTheSteelGuitarForTheirChords() throws {
        var project = Project.demo()
        #expect(SoundDefaults.studioSound(for: project) == .pianoV2)
        SoundDefaults().applyStudioSounds(to: &project)
        if StudioSoundPCM.kernelSupportsLGS2 {
            #expect(project.tracks[0].studioSound == "piano-v2", "the chords start on the studio piano")
            #expect(project.tracks.dropFirst().allSatisfy { $0.studioSound == nil }, "drums and bass keep theirs")
        } else {
            #expect(project.tracks.allSatisfy { $0.studioSound == nil }, "before the LGS2 kernel nothing changes")
        }
        var strummed = Project.demo()
        strummed.sections[0].backing = SectionBacking(texture: .strum)
        #expect(SoundDefaults.studioSound(for: strummed) == .steelGuitar)
        // A track with a sound of its own keeps it.
        let (asset, _) = try v1()
        strummed.tracks[0].instrumentSample = asset
        SoundDefaults().applyStudioSounds(to: &strummed)
        #expect(strummed.tracks[0].studioSound == nil)
    }

    // MARK: The shipped recordings

    private static var resources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/FactoryInstruments").standardized
    }

    @Test func shippedManifestDescribesBothStudioSounds() throws {
        let folder = Self.resources
        let data = try Data(contentsOf: folder.appendingPathComponent("manifest.json"))
        let catalog = try StudioSoundManifest.catalog(from: data)
        #expect(Set(catalog.keys) == Set(StudioSound.allCases.map(\.rawValue)))
        var bundled = 0
        for sound in StudioSound.allCases {
            let manifest = try #require(catalog[sound.rawValue])
            try manifest.validate()
            #expect(manifest.file == sound.file && manifest.fallback == sound.fallbackInstrument)
            #expect(manifest.source.commit == "514c926efecdb3c7812bf00eedf8e5c8d61dd681" && manifest.source.license == "CC0-1.0")
            #expect(manifest.layers.map(\.top) == [60, 104, 127] && manifest.rate == 32_000)
            #expect(manifest.zones.allSatisfy { ($0.sha256?.count ?? 0) == 64 && ($0.file?.hasPrefix("ogg/") ?? false) }, "every zone names its source and hash")
            let file = try Data(contentsOf: folder.appendingPathComponent(manifest.file))
            let digest = try AssetIntegrity.sha256(file)
            #expect(file.count == manifest.bytes && digest == manifest.sha256)
            #expect(manifest.zones.reduce(0) { $0 + $1.frames } <= StudioSoundPCM.maximumFrames)
            bundled += file.count
        }
        let piano = try #require(catalog["piano-v2"]), steel = try #require(catalog["steel-guitar"])
        #expect(Set(piano.zones.map(\.pitch)) == Set(stride(from: 21, through: 105, by: 4)), "22 piano zones, A0…A7")
        #expect(Set(steel.zones.map(\.pitch)) == Set(stride(from: 40, through: 82, by: 3)), "15 guitar zones in MIDI 40…84")
        #expect(piano.zones.count == 66 && steel.zones.count == 45)
        // 2–6 s by register (the hardest layer); the softer layers are shorter.
        let hardest = piano.zones.filter { $0.top == 127 }.map { Double($0.frames) / 32_000 }
        #expect(hardest.allSatisfy { (2.0...6.0).contains($0) })
        #expect(bundled <= 6_000_000, "the studio sounds add \(bundled) bytes (target +6 MB)")
        let v1 = try ["piano.lgpcm", "nylon-guitar.lgpcm"].reduce(0) { total, name in total + (try Data(contentsOf: folder.appendingPathComponent(name))).count }
        #expect(bundled + v1 <= 25_000_000, "every recording stays under the 25 MB ceiling")
    }
}

/// A thread-safe call counter for the loader.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
