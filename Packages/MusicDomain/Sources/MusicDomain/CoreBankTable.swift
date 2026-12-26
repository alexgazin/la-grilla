import AudioDSP
import Foundation

/// 84 · The zone table of a recording bundled in the app (`Resources/Instruments/core/<id>.json`, LGS3, written by
/// `scripts/instruments/formats.py`): the stream it belongs to and its zones, the same rows the sound packs ship
/// (`PackZone`). Builds 56 to 83 read these tables in the app with two field names the pipeline never wrote and
/// compared the stream's name with its path, so none of the 92 bundled recordings opened: without a downloaded pack
/// every one of those instruments played its stand-in. The reader lives here so that `CoreBankTableTests` opens every
/// real table on Linux and builds its bank in the kernel; the app only decodes the stream into the bank's memory.
public struct CoreBankTable: Decodable, Equatable, Sendable {
    /// The encoded stream, next to the table.
    public let file: String
    public let bytes: Int
    public let sha256: String
    public let rate: Int
    /// 1 or 2 (interleaved L R).
    public let channels: Int
    /// Encoder frames before the first real one.
    public let priming: Int
    /// Frames of the stream after the priming; the zones' `start` counts them.
    public let frames: Int
    public let flags: Int32
    public let zones: [PackZone]

    public enum Failure: Error, Equatable, Sendable {
        /// Not an LGS3 table of format version 1.
        case format(String)
        /// The table belongs to another stream than the one the catalog names.
        case stream(String)
        /// Numbers that cannot describe a recording, or a zone outside the stream (its index).
        case shape
        case zone(Int)
    }

    private enum CodingKeys: String, CodingKey { case format, formatVersion, file, bytes, sha256, rate, channels, priming, frames, flags, zones }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let format = try c.decode(String.self, forKey: .format), version = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        guard format == PackZoneTable.formatName, version == 1 else { throw Failure.format("\(format) \(version)") }
        file = try c.decode(String.self, forKey: .file)
        bytes = try c.decode(Int.self, forKey: .bytes)
        sha256 = try c.decode(String.self, forKey: .sha256)
        rate = try c.decode(Int.self, forKey: .rate)
        channels = try c.decodeIfPresent(Int.self, forKey: .channels) ?? 1
        priming = try c.decodeIfPresent(Int.self, forKey: .priming) ?? 0
        frames = try c.decode(Int.self, forKey: .frames)
        flags = try c.decodeIfPresent(Int32.self, forKey: .flags) ?? 0
        zones = try c.decode([PackZone].self, forKey: .zones)
        guard (8_000...96_000).contains(rate), (1...2).contains(channels), priming >= 0, bytes > 0, frames > 0, frames <= Int(Int32.max),
              !zones.isEmpty else { throw Failure.shape }
        for (index, zone) in zones.enumerated() where !zone.isValid || Int(zone.start) + Int(zone.frames) > frames { throw Failure.zone(index) }
    }

    /// The table of `core`, which has to name the same stream. The catalog writes the stream's path inside its folder
    /// ("core/accordion.m4a"), the table its name ("accordion.m4a", it lies next to it).
    public static func read(_ data: Data, core: CoreAsset) throws -> CoreBankTable {
        let table = try JSONDecoder().decode(CoreBankTable.self, from: data)
        guard table.file == (core.file as NSString).lastPathComponent, table.sha256 == core.sha256, Int64(table.bytes) == core.bytes else {
            throw Failure.stream(table.file)
        }
        return table
    }

    /// What the kernel gets: the zones with their place in the bank's memory, the stream's parts to copy there and the
    /// memory's length in frames.
    public struct Layout {
        public var zones: [LGSampleZone3]
        /// Stream frames → bank frames; nil copies the whole stream as it is.
        public var copies: [(start: Int, frames: Int, offset: Int)]?
        public var residentFrames: Int
    }

    /// The whole bank for step 0. A lite step (`InstrumentEviction.liteZones`) keeps fewer note zones, drops the release
    /// samples and packs what stays end to end.
    public func layout(lite step: Int) -> Layout {
        func kernelZone(_ zone: PackZone, at offset: Int) -> LGSampleZone3 {
            var result = zone.kernelZone
            result.offset = Int32(offset)
            result.residentFrames = zone.frames
            return result
        }
        guard step > 0 else {
            return Layout(zones: zones.map { kernelZone($0, at: Int($0.start)) }, copies: nil, residentFrames: frames)
        }
        let notes = zones.indices.filter { zones[$0].kind == Int32(LG_ZONE_NOTE) }
        let kept = InstrumentEviction.liteZones(notes.map { (Int(zones[$0].pitch), Int(zones[$0].velocityTop), Int(zones[$0].variant)) }, step: step)
            .map { zones[notes[$0]] }
        var result = Layout(zones: [], copies: [], residentFrames: 0), places: [Int: Int] = [:]
        for zone in kept {
            // Two rows may share one take (the concert marimba's soft layer borrows medium ones): it is copied once.
            if let place = places[Int(zone.start)] {
                result.zones.append(kernelZone(zone, at: place))
                continue
            }
            places[Int(zone.start)] = result.residentFrames
            result.zones.append(kernelZone(zone, at: result.residentFrames))
            result.copies?.append((Int(zone.start), Int(zone.frames), result.residentFrames))
            result.residentFrames += Int(zone.frames)
        }
        return result
    }

    /// The kernel's flags: the table's own, never streamed, with the kit and stereo bits the catalog and the stream say.
    public func kernelFlags(isKit: Bool) -> Int32 {
        var result = flags & ~Int32(LG_V3_STREAMED)
        if isKit { result |= Int32(LG_V3_KIT) }
        if channels == 2 { result |= Int32(LG_V3_STEREO) }
        return result
    }

    /// The share of note zones that start where the table says in a decoded stream (`frames` frames, interleaved): the
    /// 2048 frames of silence before each zone have ended and the note has begun. A decoder that leaves the encoder's
    /// priming in, or drops it twice, moves every note by 1024 frames and falls far below; the bundled recordings give
    /// 0.96 or more. For the device check (`StudioInstruments.qaReport`).
    public func onsetsInPlace(_ pcm: UnsafeBufferPointer<Int16>) -> Double {
        guard pcm.count >= frames * channels else { return 0 }
        func level(_ range: Range<Int>) -> Double {
            var sum = 0.0
            for index in range.lowerBound * channels..<range.upperBound * channels { let x = Double(pcm[index]); sum += x * x }
            return (sum / Double(range.count * channels)).squareRoot()
        }
        var checked = 0, found = 0
        for zone in zones where zone.kind == Int32(LG_ZONE_NOTE) {
            let start = Int(zone.start)
            guard start >= 512, start + 1_024 <= frames else { continue }
            checked += 1
            if level(start..<start + 1_024) > 4 * level(start - 512..<start) + 2 { found += 1 }
        }
        return checked == 0 ? 0 : Double(found) / Double(checked)
    }
}
