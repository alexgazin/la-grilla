import AudioDSP
import Foundation
import Testing
@testable import MusicDomain

/// 84 · The recordings bundled in the app, read as the app reads them. Until 84 the app had its own reader with two
/// wrong field names and no test ever opened a real table with it, so all 92 instruments played their stand-ins.
@Suite struct CoreBankTableTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/Instruments")
        .standardizedFileURL
    static let entries = InstrumentCatalog.all.filter { $0.core?.format == "LGS3" }

    static func table(_ entry: InstrumentEntry) throws -> (core: CoreAsset, table: CoreBankTable) {
        let core = try #require(entry.core)
        #expect(core.folder == "Instruments")
        return (core, try CoreBankTable.read(Data(contentsOf: folder.appendingPathComponent(core.manifest)), core: core))
    }

    @Test func everyBundledRecordingIsInTheCatalogAndEveryTableNamesItsStream() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.folder.appendingPathComponent("core").path)
        #expect(Self.entries.count >= 92)
        #expect(Set(files.filter { $0.hasSuffix(".json") }) == Set(Self.entries.compactMap { ($0.core?.manifest as NSString?)?.lastPathComponent }))
        for entry in Self.entries {
            let (core, table) = try Self.table(entry)
            // The stream lies next to its table and is the one the table was measured on.
            let stream = try Data(contentsOf: Self.folder.appendingPathComponent(core.manifest).deletingLastPathComponent().appendingPathComponent(table.file))
            #expect(stream.count == table.bytes, "\(entry.id)")
            #expect(try AssetIntegrity.sha256(stream) == table.sha256, "\(entry.id)")
            #expect(table.rate == core.rate, "\(entry.id)")
            #expect(table.zones.reduce(0) { $0 + Int64($1.frames) } * Int64(table.channels) * 2 == core.ramBytes, "\(entry.id)")
            let notes = table.zones.filter { $0.kind == Int32(LG_ZONE_NOTE) }
            #expect(Set(notes.map(\.velocityTop)).count == core.layers, "\(entry.id)")
            // What the table is for: the recorded pitch, level and place reach the kernel.
            #expect(notes.contains { $0.velocityTop == 127 }, "\(entry.id)")
            // The places in the stream never overlap; two rows may share one take (the concert marimba's soft layer borrows
            // two medium takes, quieter), and no row is a take of a few milliseconds, which plays as a silent note.
            let places = Set(table.zones.map { [$0.start, Int64($0.frames)] }).sorted { $0[0] < $1[0] }
            #expect(zip(places, places.dropFirst()).allSatisfy { $0[0] + $0[1] <= $1[0] }, "\(entry.id)")
            #expect(notes.allSatisfy { Int($0.frames) * 20 >= table.rate }, "\(entry.id)")
        }
    }

    @Test(arguments: [0, 1, 2]) func everyBundledRecordingBuildsItsBank(lite step: Int) throws {
        for entry in Self.entries {
            let (core, table) = try Self.table(entry)
            let layout = table.layout(lite: step), flags = table.kernelFlags(isKit: entry.isKit)
            #expect(flags & Int32(LG_V3_STREAMED) == 0, "\(entry.id)")
            #expect((flags & Int32(LG_V3_KIT) != 0) == entry.isKit, "\(entry.id)")
            if step == 0 {
                #expect(layout.copies == nil && layout.residentFrames == table.frames && layout.zones.count == table.zones.count, "\(entry.id)")
            } else {
                let copies = try #require(layout.copies)
                #expect(copies.reduce(0) { $0 + $1.frames } == layout.residentFrames, "\(entry.id)")
                // Every take is copied once, and every row finds the whole of its take there, also when two rows share one.
                #expect(Set(copies.map(\.start)).count == copies.count, "\(entry.id)")
                #expect(layout.zones.allSatisfy { zone in copies.contains { $0.offset == Int(zone.offset) && $0.frames == Int(zone.frames) } }, "\(entry.id)")
                #expect(copies.allSatisfy { $0.start + $0.frames <= table.frames && $0.offset + $0.frames <= layout.residentFrames }, "\(entry.id)")
                #expect(layout.residentFrames <= table.frames && layout.zones.allSatisfy { $0.variant == 0 }, "\(entry.id)")
            }
            let pads = entry.isKit ? Set(layout.zones.map { Int($0.pitch) }) : nil
            var written = 0
            let bank = try PreparedStudioBank.makeInPlace(id: entry.id, rate: table.rate, zones: layout.zones, residentFrames: layout.residentFrames,
                                                          flags: flags, layerCount: core.layers, tier: .core, kitPads: pads) { pcm in
                written = pcm.count
                for index in stride(from: 0, to: pcm.count, by: 16) { pcm[index] = Int16(truncatingIfNeeded: index % 4_001 - 2_000) }
            }
            #expect(bank != nil, "The kernel refuses the table of \(entry.id) at step \(step)")
            #expect(written == layout.residentFrames * table.channels, "\(entry.id)")
            #expect(bank?.tier == .core && bank?.kitPads == pads, "\(entry.id)")
        }
    }

    @Test func aShiftedDecodeIsFound() throws {
        let entry = try #require(InstrumentCatalog.entry("accordion"))
        let table = try Self.table(entry).table
        // Notes of a steady level where the table puts them, silence between them.
        var stream = [Int16](repeating: 0, count: table.frames + 2_048)
        for zone in table.zones { for frame in 0..<Int(zone.frames) { stream[1_024 + Int(zone.start) + frame] = frame % 40 < 20 ? 3_000 : -3_000 } }
        func share(shifted by: Int) -> Double {
            Array(stream[(1_024 - by)..<(1_024 - by + table.frames)]).withUnsafeBufferPointer { table.onsetsInPlace($0) }
        }
        #expect(share(shifted: 0) == 1)
        #expect(share(shifted: 1_024) == 0)    // the priming stayed in: every note starts late
        #expect(share(shifted: -1_024) == 0)   // dropped twice: the attacks are gone
        #expect([Int16](repeating: 0, count: 10).withUnsafeBufferPointer { table.onsetsInPlace($0) } == 0)
    }

    @Test func aTableOfAnotherStreamOrFormatIsRefused() throws {
        let entry = try #require(InstrumentCatalog.entry("accordion")), core = try #require(entry.core)
        let data = try Data(contentsOf: Self.folder.appendingPathComponent(core.manifest))
        func edited(_ change: (inout [String: Any]) -> Void) throws -> Data {
            var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            change(&object)
            return try JSONSerialization.data(withJSONObject: object)
        }
        #expect(throws: CoreBankTable.Failure.stream("flute.m4a")) { try CoreBankTable.read(edited { $0["file"] = "flute.m4a" }, core: core) }
        #expect(throws: CoreBankTable.Failure.stream("accordion.m4a")) { try CoreBankTable.read(edited { $0["sha256"] = String(repeating: "0", count: 64) }, core: core) }
        #expect(throws: CoreBankTable.Failure.format("LGS2 1")) { try CoreBankTable.read(edited { $0["format"] = "LGS2" }, core: core) }
        #expect(throws: CoreBankTable.Failure.shape) { try CoreBankTable.read(edited { $0["zones"] = [[String: Any]]() }, core: core) }
        #expect(throws: CoreBankTable.Failure.zone(0)) {
            try CoreBankTable.read(edited { object in
                var zones = object["zones"] as? [[String: Any]] ?? []
                zones[0]["offset"] = (object["frames"] as? Int ?? 0) - 10
                object["zones"] = zones
            }, core: core)
        }
        // The names of the reader before 84: a table without `offset` is no table.
        #expect(throws: DecodingError.self) {
            try CoreBankTable.read(edited { object in
                object["zones"] = (object["zones"] as? [[String: Any]] ?? []).map { zone in var zone = zone; zone["offset"] = nil; return zone }
            }, core: core)
        }
    }
}
