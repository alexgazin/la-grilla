import Testing
import Foundation
@testable import MusicDomain

/// 65 · The stereo, lossless packs (engineer V) and Settings › About › Sound sources. The owner's rule:
/// CC0, the Unlicense / public domain (counted as CC0) or CC BY; never NC, SA or "no redistribution";
/// every CC BY author credited in the app; packs never encrypted. The new instruments are new ids, so
/// saved songs keep the instrument (and the pack) they were made with. The shipped catalog.
struct Build65SoundSourcesTests {
    /// The pack-only instruments build 65 adds, each in its own FLAC pack (minAppBuild 65).
    /// `fallback` is the built-in sound a track plays until the pack is in.
    static let added: [(id: String, pack: String, stereo: Bool, layers: Int, releases: Bool, fallback: String)] = [
        ("grand-salamander", "salamander-grand-full", true, 8, true, "piano"),
        ("bass-fivestring", "black-and-blue-basses-full", false, 4, true, "synth-finger-bass"),
        ("bass-pick", "black-and-blue-basses-full", false, 2, false, "synth-finger-bass"),
        ("electric-clean-amp", "clean-amp-guitar-full", true, 2, false, "nylon-guitar"),
        ("steel-pan", "steel-pan-full", true, 5, false, "marimba"),
    ]

    @Test func everyCreditedCollectionIsOnTheSoundSourcesScreenWithItsLine() throws {
        let catalog = InstrumentCatalog.shipped
        let credited = Set(catalog.all.filter(\.source.requiresCredit).map(\.source.collection))
        #expect(credited == ["accurate-salamander", "jrhodes3d", "eg-ipt-lead", "carbonthief-amped", "guitar-body", "tabla", "tanpura"], "The CC BY collections (80: five research data sets)")
        for entry in catalog.all where entry.source.requiresCredit {
            let credit = try #require(SoundSources.attribution(for: entry.source.collection), "\(entry.id) needs a credit on the screen")
            #expect(entry.source.creditLine == credit.line, "\(entry.id): the screen shows the line the catalog carries")
            #expect(!credit.title.isEmpty && !credit.author.isEmpty && credit.license.hasPrefix("CC BY "))
            #expect(credit.licenseURL.hasPrefix("https://creativecommons.org/licenses/by/") && credit.link.hasPrefix("https://"))
        }
        // Every other collection is CC0 or public domain, and thanked by name.
        for entry in catalog.all where !entry.source.requiresCredit {
            #expect(SourceCredit.noCreditLicenses.contains(entry.source.license), "\(entry.id): \(entry.source.license)")
            let parts = entry.source.collection.split(separator: "+").map(String.init)
            #expect(parts.allSatisfy(SoundSources.isThanked), "\(entry.id): \(entry.source.collection) is not thanked")
        }
        #expect(SoundSources.attributions.map(\.collection) == ["accurate-salamander", "jrhodes3d", "eg-ipt-lead", "carbonthief-amped", "guitar-body", "tabla", "tanpura", "groove-midi", "guitarset"], "67: the drummers' data set too, 84: and the guitarists'")
        #expect(SoundSources.thanksNames.contains("Versilian Studios") && SoundSources.thanksNames.contains("jSteelDrum"))
    }

    /// 84 · 850 of the drummers' phrases ship while the screen said "summarised into per-style timing and accent tables", and GuitarSet was
    /// only in the notices. Every file of phrases in the app names its source; the screen credits it, and says that phrases play.
    @Test func thePhrasesInTheAppAreCreditedOnTheScreen() throws {
        struct Library: Decodable { let source: String, phrases: [Skipped] }
        struct Skipped: Decodable { init(from decoder: Decoder) throws {} }
        let folder = SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/Phrases")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        #expect(files.count == 2, "\(files.map(\.lastPathComponent))")
        for file in files {
            let library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: file))
            let credit = try #require(SoundSources.attributions.first { library.source.contains($0.link) }, "\(file.lastPathComponent): \(library.source)")
            #expect(!library.phrases.isEmpty && library.source.contains(credit.license) && library.source.hasPrefix(credit.title))
            #expect(credit.line.contains(credit.title) && credit.line.contains(credit.link) && credit.line.contains(credit.licenseURL) && !credit.line.contains("Summarised into"))
        }
        #expect(SoundSources.attribution(for: "groove-midi")?.line.contains("phrases and fills") == true && SoundSources.attribution(for: "guitarset")?.line.contains("none of its audio") == true)
    }

    @Test func theSalamanderLineIsTheOneItsLicenceAsksFor() throws {
        let line = SoundSources.salamanderCredit
        #expect(line.contains("Accurate-Salamander Grand Piano by Chisato Yamauchi") && line.contains("Salamander Grand Piano by Alexander Holm"))
        #expect(line.contains("CC BY 3.0") && line.contains("https://creativecommons.org/licenses/by/3.0/") && line.contains("edited and converted"))
        let grand = try #require(InstrumentCatalog.shipped.entry("grand-salamander"))
        #expect(grand.source.license == "CC-BY-3.0" && grand.source.requiresCredit && grand.source.creditLine == line)
        // Settings › About lists both lines, once each, in catalog order (generated rows are alphabetical: grand-… before rhodes).
        let lines = InstrumentCatalog.shipped.acknowledgements
        #expect(Set(lines).isSuperset(of: [line, SourceCredit.jRhodesCredit]) && Set(lines).count == lines.count && lines.count == 7)
    }

    @Test func theUnlicenseAndPublicDomainNeedNoCreditButCCBYDoes() {
        let steelDrum = SourceCredit(collection: "jsteeldrum", url: "https://github.com/sfzinstruments/jlearman.SteelDrum", version: "1", license: "Unlicense")
        #expect(!steelDrum.requiresCredit && steelDrum.creditLine == nil)
        #expect(!SourceCredit(collection: "x", url: "https://example.org", version: "1", license: "public-domain").requiresCredit)
        #expect(!SourceCredit(collection: "x", url: "https://example.org", version: "1", license: SourceCredit.publicDomain).requiresCredit)
        let cc3 = SourceCredit(collection: "x", url: "https://example.org", version: "1", license: "CC-BY-3.0")
        #expect(cc3.requiresCredit && cc3.creditLine == "x, https://example.org (CC-BY-3.0)")
    }

    @Test func theNewInstrumentsArePackOnlyWithTheirStereoPacks() throws {
        for added in Self.added {
            let entry = try #require(InstrumentCatalog.shipped.entry(added.id), "\(added.id) is in the catalog")
            let full = try #require(entry.full, "\(added.id) has its pack")
            #expect(entry.core == nil, "\(added.id) is pack-only (the built-in core stays as it is)")
            #expect(full.packID == added.pack && full.file == added.id + ".lgs3")
            #expect(full.stereo == added.stereo && full.layers == added.layers && full.releaseSamples == added.releases, "\(added.id)")
            #expect((full.zoneCount ?? 0) > 100 && full.installBytes > 0)
            #expect(entry.fallback == added.fallback, "\(added.id) plays a built-in sound until its pack is in")
        }
        // The grand: every other velocity layer of the source's 16, tails to 10 s, about 400 MB on the iPhone.
        let grand = try #require(InstrumentCatalog.shipped.entry("grand-salamander")?.full)
        #expect(grand.zoneCount == 309 && grand.installBytes < 450_000_000, "8 layers × 30 notes + 69 releases")
        #expect(InstrumentResolver.fullResidentBytes(grand) < 32_000_000, "309 stereo heads fit the smallest device's budget")
    }

    @Test func oldIdsKeepTheirPacksAndSavedSongsTheirInstruments() throws {
        let kept: [String: String] = ["piano-v2": "pianos-full", "upright-piano": "pianos-full", "grand-steinway": "steinway-full",
                                      "steel-guitar": "acoustic-guitars-full", "nylon-guitar-v2": "acoustic-guitars-full",
                                      "electric-clean": "electric-guitars-full", "electric-overdrive": "crunch-guitar-full",
                                      "bass-finger": "basses-full", "concert-marimba": "mallets-full"]
        for (id, pack) in kept {
            #expect(InstrumentCatalog.shipped.entry(id)?.full?.packID == pack, "\(id) still plays \(pack)")
        }
        #expect(InstrumentCatalog.shipped.instrument(gmProgram: 0)?.id == "piano-v2", "MIDI import keeps the built-in piano")
        var song = Project.demo()
        try song.setInstrument("electric-clean", track: 0)
        let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(song))
        #expect(decoded.tracks[0].studioSound == "electric-clean")
    }

    @Test func steelPanIsItsOwnInstrumentNow() throws {
        #expect(InstrumentCatalog.shipped.entry("steel-pan")?.family == .world)
        for asked in ["steelpan", "steel-drum", "стил-пэн"] {
            #expect(InstrumentCatalog.shipped.repair(asked)?.entry.id == "steel-pan", "\(asked)")
        }
        #expect(InstrumentCatalog.shipped.repair("steel-pan")?.repaired == false)
    }

    /// The stereo FLAC fixture decodes through the installer's path to exactly its pcmSha256 (V's
    /// packs carry the same field; the installer refuses a cache that differs).
    @Test func aStereoFLACDecodesToItsPCMSha() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../Tests/Fixtures/pack_decode").standardizedFileURL
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("grilla-flac2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("stereo.json"))) as? [String: Any]
        let output = folder.appendingPathComponent("stereo.lgs3")
        let sha = try PackCache.decode(flac: fixtures.appendingPathComponent("stereo.flac"), zones: fixtures.appendingPathComponent("stereo.json"), to: output)
        #expect(sha == manifest?["pcmSha256"] as? String)
        #expect(PackCache.check(output)?.zoneCount == 2)
    }
}
