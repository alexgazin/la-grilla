import Foundation
import Testing
@testable import MusicDomain

/// 79 · The Middle Eastern percussion kit (VCSL darbuka and frame drum) is a drum kit of 16 pads in a pack of its own,
/// and the names of its drums resolve to it.
struct Build79FrameDrumsTests {
    @Test func theCatalogHasTheKitWithTheSamePadsAsHandPercussion() throws {
        let kit = try #require(InstrumentCatalog.entry("kit-frame-drums"))
        let hand = try #require(InstrumentCatalog.entry("kit-hand-percussion"))
        #expect(kit.isKit && kit.roles.contains(.drums))
        let pads = try #require(kit.kitPads)
        #expect(pads.count == 16 && pads == hand.kitPads)
    }

    @Test func thePackTableReferencesIt() throws {
        let kit = try #require(InstrumentCatalog.entry("kit-frame-drums"))
        #expect(kit.full?.packID == "frame-drums-full")
        #expect(kit.core != nil)
    }

    @Test func theNamesOfTheDrumsResolveToIt() {
        for name in ["tombak", "zarb", "darbuka", "doumbek", "daf", "bendir", "riq", "frame-drum"] {
            #expect(InstrumentCatalog.repair(name, role: .drums)?.entry.id == "kit-frame-drums", "\(name)")
        }
        #expect(InstrumentCatalog.repair("congas", role: .drums)?.entry.id == "kit-hand-percussion")
    }
}
