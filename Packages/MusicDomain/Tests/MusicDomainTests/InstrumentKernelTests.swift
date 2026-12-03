import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · The Swift wrappers over the build-59 kernel (group A): LGS3 banks filled in place, the pack
/// cache writer, checker, decoder and loader, streaming, expression and note curves.
struct InstrumentKernelTests {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../Tests/Fixtures/pack_decode").standardizedFileURL

    /// A 1 s sine bank on A4 at 32 kHz, filled in place.
    static func sineBank(flags: InstrumentBankFlags = []) throws -> InstrumentBank {
        let zone = LGSampleZone3(pitch: 69, velocityTop: 127, offset: 0, frames: 32_000)
        let builder = try #require(InstrumentBankBuilder(rate: 32_000, zones: [zone], residentFrames: 32_000, flags: flags))
        #expect(builder.pcm.count == 32_000 * builder.channels)
        for frame in 0..<32_000 {
            let value = Int16(8_000 * sin(2 * Double.pi * 440 * Double(frame) / 32_000))
            for channel in 0..<builder.channels { builder.pcm[frame * builder.channels + channel] = value }
        }
        return try #require(builder.seal(id: "test-sine"))
    }

    /// Renders one A4 note on track 0 with `bank` and returns the left channel.
    static func render(_ bank: InstrumentBank, seconds: Double = 0.5, streaming: Bool = false) -> [Float] {
        guard let kernel = lg_create(48_000) else { return [] }
        defer { lg_destroy(kernel) }
        if streaming { _ = InstrumentKernel.startStreaming(kernel, live: false) }
        var note = LGNote(tick: 0, duration: 960, pitch: 69, velocity: 100, track: 0, pad: -1, instrument: 0)
        var instruments = [OpaquePointer?](repeating: nil, count: 8)
        let pads = [OpaquePointer?](repeating: nil, count: 16)
        instruments[0] = bank.pointer
        let submitted = instruments.withUnsafeBufferPointer { routes in
            pads.withUnsafeBufferPointer { padRoutes in lg_submit_samples(kernel, &note, 1, 120, 0, 3_840, 0, 1, routes.baseAddress, padRoutes.baseAddress) }
        }
        guard submitted == 1 else { return [] }
        lg_play(kernel, 1)
        let frames = Int(48_000 * seconds)
        var left = [Float](repeating: 0, count: frames), right = left
        left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_render(kernel, l.baseAddress, r.baseAddress, Int32(frames)) } }
        return left
    }

    @Test func aBankIsFilledInPlaceAndSealed() throws {
        let bank = try Self.sineBank()
        #expect(bank.bytes >= 64_000 && !bank.isStreamed && bank.id == "test-sine")
        let played = Self.render(bank)
        #expect(played.contains { abs($0) > 0.01 })
        let stereo = try Self.sineBank(flags: [.stereo, .hermite])
        #expect(stereo.bytes >= 128_000 && stereo.flags.contains(.stereo))
        // Invalid tables are refused; an unsealed builder frees its bank.
        let bad = LGSampleZone3(pitch: 69, velocityTop: 100, offset: 0, frames: 32_000)
        #expect(InstrumentBankBuilder(rate: 32_000, zones: [bad], residentFrames: 32_000) == nil)
        #expect(InstrumentBankBuilder(rate: 32_000, zones: [], residentFrames: 32_000) == nil)
        let kit = LGSampleZone3(pitch: 16, velocityTop: 127, offset: 0, frames: 1_000)
        #expect(InstrumentBankBuilder(rate: 48_000, zones: [kit], residentFrames: 1_000, flags: .kit) == nil)
        _ = InstrumentBankBuilder(rate: 32_000, zones: [LGSampleZone3(pitch: 60, velocityTop: 127, offset: 0, frames: 1_000)], residentFrames: 1_000)
        // A streamed zone cannot be sealed without its stream; the builder is spent.
        let long = LGSampleZone3(pitch: 60, velocityTop: 127, offset: 0, frames: 96_000, residentFrames: 9_600, fileOffset: 4_096)
        let streamed = try #require(InstrumentBankBuilder(rate: 48_000, zones: [long], residentFrames: 9_600, flags: .streamed))
        #expect(streamed.seal(id: "x") == nil && streamed.seal(id: "x") == nil)
    }

    @Test func theWriterTheCheckAndTheLoaderAgree() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("grilla-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appendingPathComponent("piano.lgs3")
        let writer = try #require(PackCacheWriter(output: output, rate: 48_000, channels: 1, zoneCount: 2))
        // A 0.5 s zone (resident) and a 2 s zone (a 200 ms head, the rest streamed), written in chunks.
        let short = (0..<24_000).map { Int16(6_000 * sin(2 * Double.pi * 440 * Double($0) / 48_000)) }
        let long = (0..<96_000).map { Int16(6_000 * sin(2 * Double.pi * 330 * Double($0) / 48_000)) }
        #expect(short.withUnsafeBufferPointer { writer.begin(zone: LGSampleZone3(pitch: 69, velocityTop: 127, offset: 0, frames: 24_000), pcm: $0) })
        #expect(long.withUnsafeBufferPointer { writer.begin(zone: LGSampleZone3(pitch: 64, velocityTop: 127, offset: 0, frames: 96_000), pcm: $0) })
        #expect(writer.finish() == nil, "Zones go in table order: 64 after 69 is refused at the end")
        #expect(!FileManager.default.fileExists(atPath: output.path))
        let cancelled = try #require(PackCacheWriter(output: output, rate: 48_000, channels: 1, zoneCount: 2))
        #expect(short.withUnsafeBufferPointer { cancelled.append($0) } == false, "append needs a zone")
        cancelled.cancel()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        let ordered = try #require(PackCacheWriter(output: output, rate: 48_000, channels: 1, zoneCount: 2))
        #expect(long.withUnsafeBufferPointer { ordered.begin(zone: LGSampleZone3(pitch: 64, velocityTop: 127, offset: 0, frames: 96_000), pcm: UnsafeBufferPointer(rebasing: $0[0..<50_000])) })
        #expect(long.withUnsafeBufferPointer { ordered.append(UnsafeBufferPointer(rebasing: $0[50_000...])) })
        #expect(short.withUnsafeBufferPointer { ordered.begin(zone: LGSampleZone3(pitch: 69, velocityTop: 127, offset: 0, frames: 24_000), pcm: $0) })
        let sha = try #require(ordered.finish())
        #expect(sha.count == 64 && ordered.finish() == nil)
        var bytes = Data()
        for value in long + short { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }
        var expected = [CChar](repeating: 0, count: 65)
        _ = bytes.withUnsafeBytes { lg_sha256($0.baseAddress?.assumingMemoryBound(to: UInt8.self), Int32(bytes.count), &expected) }
        #expect(sha == hexDigest(expected))
        let info = try #require(PackCache.check(output))
        #expect(info.rate == 48_000 && info.channels == 1 && info.zoneCount == 2 && info.headFrames == 9_600 && info.pcmFrames == 120_000)
        #expect(info.flags.contains(.streamed))
        let bank = try #require(PackCache.load(output, id: "piano", flags: .hermite))
        #expect(bank.isStreamed && bank.flags.contains(.hermite) && bank.bytes < 120_000 * 2)
        // Played offline (synchronous streaming) past its head without an underrun.
        guard let kernel = lg_create(48_000) else { Issue.record("no kernel"); return }
        defer { lg_destroy(kernel) }
        #expect(InstrumentKernel.startStreaming(kernel, live: false) && InstrumentKernel.startStreaming(kernel, live: false))
        var note = LGNote(tick: 0, duration: 1_800, pitch: 64, velocity: 100, track: 0, pad: -1, instrument: 0)
        var instruments = [OpaquePointer?](repeating: nil, count: 8)
        let pads = [OpaquePointer?](repeating: nil, count: 16)
        instruments[0] = bank.pointer
        let submitted = instruments.withUnsafeBufferPointer { routes in
            pads.withUnsafeBufferPointer { lg_submit_samples(kernel, &note, 1, 120, 0, 3_840, 0, 1, routes.baseAddress, $0.baseAddress) }
        }
        #expect(submitted == 1)
        lg_play(kernel, 1)
        var left = [Float](repeating: 0, count: 72_000), right = left
        left.withUnsafeMutableBufferPointer { l in right.withUnsafeMutableBufferPointer { r in lg_render(kernel, l.baseAddress, r.baseAddress, 72_000) } }
        #expect(left[28_800..<38_400].contains { abs($0) > 0.01 }, "Still sounding 0.6…0.8 s in, past the 200 ms head")
        let stats = InstrumentKernel.streamStats(kernel)
        #expect(stats.underruns == 0 && stats.requests == 1 && stats.bytesRead > 0)
        // Damaged or missing caches are refused.
        #expect(PackCache.check(folder.appendingPathComponent("none.lgs3")) == nil)
        try Data("LGS3".utf8).write(to: folder.appendingPathComponent("broken.lgs3"))
        #expect(PackCache.check(folder.appendingPathComponent("broken.lgs3")) == nil && PackCache.load(folder.appendingPathComponent("broken.lgs3"), id: "x") == nil)
        #expect(PackCacheWriter(output: folder.appendingPathComponent("missing/x.lgs3"), rate: 48_000, channels: 1, zoneCount: 1) == nil)
    }

    @Test func theFixtureFLACDecodesToItsPCMSha() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("grilla-flac-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.fixtures.appendingPathComponent("mono.json"))) as? [String: Any]
        let output = folder.appendingPathComponent("mono.lgs3")
        let sha = try PackCache.decode(flac: Self.fixtures.appendingPathComponent("mono.flac"), zones: Self.fixtures.appendingPathComponent("mono.json"), to: output)
        #expect(sha == manifest?["pcmSha256"] as? String)
        #expect(PackCache.check(output)?.zoneCount == 4)
        #expect(throws: PackCache.Failure.decodeFailed) {
            try PackCache.decode(flac: Self.fixtures.appendingPathComponent("stereo.flac"), zones: Self.fixtures.appendingPathComponent("mono.json"), to: folder.appendingPathComponent("bad.lgs3"))
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("bad.lgs3").path))
    }

    /// The sound library's real core tables (group B, copied from `Resources/Instruments/core`):
    /// zones from the JSON, flags as stored (1 rings out, 2 Hermite, 4 kit), offsets after priming with
    /// 2048-frame gaps, tuneCents down to −1200 and gainDB up to +3.
    static func table(_ name: String) throws -> (rate: Int, frames: Int, flags: InstrumentBankFlags, zones: [LGSampleZone3]) {
        let url = fixtures.deletingLastPathComponent().appendingPathComponent("core_tables/\(name).json")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let rows = try #require(json["zones"] as? [[String: Any]])
        func int(_ row: [String: Any], _ key: String) -> Int { (row[key] as? NSNumber)?.intValue ?? 0 }
        func double(_ row: [String: Any], _ key: String) -> Double { (row[key] as? NSNumber)?.doubleValue ?? 0 }
        let zones = rows.map { row in
            LGSampleZone3(pitch: int(row, "pitch"), velocityTop: int(row, "velocityTop"), variant: int(row, "variant"),
                          kind: InstrumentZoneKind(rawValue: Int32(int(row, "kind"))) ?? .note, offset: int(row, "offset"), frames: int(row, "frames"),
                          loopStart: int(row, "loopStart"), loopEnd: int(row, "loopEnd"), tuneCents: double(row, "tuneCents"), gainDB: double(row, "gainDB"))
        }
        return (int(json, "rate"), int(json, "frames"), InstrumentBankFlags(rawValue: Int32(int(json, "flags"))), zones)
    }

    @Test func theLibrarysRealTablesSealPlayAndCache() throws {
        for name in ["piccolo", "kit-brushes"] {
            let table = try Self.table(name)
            let builder = try #require(InstrumentBankBuilder(rate: table.rate, zones: table.zones, residentFrames: table.frames, flags: table.flags))
            for index in 0..<builder.pcm.count { builder.pcm[index] = Int16(truncatingIfNeeded: (index * 37) % 8_000 - 4_000) }
            let bank = try #require(builder.seal(id: name))
            #expect(bank.bytes >= Int64(table.frames * 2) && !bank.isStreamed)
            // The same zones as a stereo pack cache (as the packs ship them: flag 16), 200 ms heads.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("grilla-real-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let output = folder.appendingPathComponent("\(name).lgs3")
            let writer = try #require(PackCacheWriter(output: output, rate: table.rate, channels: 2, zoneCount: table.zones.count,
                                                     flags: table.flags.union(.stereo)))
            for zone in table.zones {
                let pcm = [Int16](repeating: 1_000, count: Int(zone.frames) * 2)
                #expect(pcm.withUnsafeBufferPointer { writer.begin(zone: zone, pcm: $0) })
            }
            #expect(writer.finish() != nil)
            let info = try #require(PackCache.check(output))
            #expect(info.channels == 2 && info.flags.contains(.stereo) && info.flags.isSuperset(of: table.flags) && info.zoneCount == table.zones.count)
            let cached = try #require(PackCache.load(output, id: name))
            #expect(cached.flags.contains(.stereo) && cached.flags.isSuperset(of: table.flags))
        }
    }

    @Test func expressionAndCurvesReachTheKernel() throws {
        guard let kernel = lg_create(48_000) else { Issue.record("no kernel"); return }
        defer { lg_destroy(kernel) }
        #expect(InstrumentKernel.trackExpression(kernel, []))
        #expect(InstrumentKernel.trackExpression(kernel, [LGTrackExpression(vibratoRateHz: 5.5, vibratoCents: 30, legatoSeconds: 0.05, chokeFadeMs: 25, mono: true)]))
        #expect(!InstrumentKernel.trackExpression(kernel, [LGTrackExpression(vibratoCents: 300)]))
        #expect(!InstrumentKernel.trackExpression(kernel, Array(repeating: LGTrackExpression(), count: 9)))
        let curve = LGNoteCurve(track: 0, tick: 0, pitch: 69, first: 0, count: 2, vibratoRateHz: 0, vibratoCents: 0, vibratoDelaySeconds: 0)
        let points = [LGCurvePoint(seconds: 0, cents: 0, gainDB: 0), LGCurvePoint(seconds: 0.5, cents: 100, gainDB: 0)]
        #expect(InstrumentKernel.noteCurves(kernel, curves: [curve], points: points, revision: 1))
        #expect(InstrumentKernel.noteCurves(kernel, curves: [], points: [], revision: 1))
        #expect(!InstrumentKernel.noteCurves(kernel, curves: [curve], points: [points[0]], revision: 1), "count past the points")
        #expect(InstrumentKernel.streamStats(kernel).requests == 0)
        // Starting the stream engine changes nothing for a resident bank.
        let bank = try Self.sineBank()
        #expect(Self.render(bank) == Self.render(bank, streaming: true))
    }
}
