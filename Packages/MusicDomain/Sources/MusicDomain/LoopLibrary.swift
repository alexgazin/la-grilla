import Foundation

// MARK: - 60 · Loops from notes (architect A8; group R)
//
// About 2,000 note loops generated in CI by the `LoopForge` target from our own engines and the CC0
// catalog, shipped as compact JSON in `Resources/Loops/loops.json` (released as CC0, manager decision
// D7) and inserted as patterns realised in the song's key and scale, one undo, with `Clip.loopID` as
// the credit. Step 0: the types and a loader; the shipped file is an empty library until group R
// generates it.

/// The browser's roles: Beat / Bass / Chords / Melody.
public enum LoopFamily: String, Codable, CaseIterable, Sendable { case drums, bass, chords, melody }

extension BeatPreset.Genre: Codable {}

public struct LoopEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let family: LoopFamily
    public let genre: BeatPreset.Genre?
    /// Catalog instrument id.
    public let instrument: String?
    /// 1, 2 or 4.
    public let bars: Int
    /// The original tempo range it sounds right in.
    public let bpm: ClosedRange<Int>
    /// "major", "minor", a `ScaleCatalog` id, or "any".
    public let mode: String
    /// Harmonic loops: (tick, duration, scale degree, octave, velocity) rows.
    public let degrees: [[Int]]?
    /// Drums: (tick, pad, velocity) rows.
    public let hits: [[Int]]?
    /// Roman-numeral chords of the loop ("i", "VI"…).
    public let chords: [String]?
    public let tags: [String]
    /// 0…4 each.
    public let energy: Int
    public let complexity: Int
    public init(id: String, family: LoopFamily, genre: BeatPreset.Genre? = nil, instrument: String? = nil, bars: Int, bpm: ClosedRange<Int>, mode: String,
                degrees: [[Int]]? = nil, hits: [[Int]]? = nil, chords: [String]? = nil, tags: [String] = [], energy: Int = 2, complexity: Int = 2) {
        self.id = id; self.family = family; self.genre = genre; self.instrument = instrument; self.bars = bars; self.bpm = bpm; self.mode = mode
        self.degrees = degrees; self.hits = hits; self.chords = chords; self.tags = tags; self.energy = energy; self.complexity = complexity
    }
}

public struct LoopLibrary: Codable, Equatable, Sendable {
    /// The file format version (1).
    public var version: Int
    /// "CC0-1.0".
    public var license: String
    public var loops: [LoopEntry]
    public init(version: Int = 1, license: String = "CC0-1.0", loops: [LoopEntry] = []) { self.version = version; self.license = license; self.loops = loops }

    public static let fileName = "loops.json"
    public static let empty = LoopLibrary()

    /// Reads `loops.json`; a newer format or a damaged file throws.
    public static func decode(_ data: Data) throws -> LoopLibrary {
        let library = try JSONDecoder().decode(LoopLibrary.self, from: data)
        guard library.version == 1, Set(library.loops.map(\.id)).count == library.loops.count else { throw MusicError.invalidProject }
        return library
    }

    /// The shipped library in `bundle`'s `Loops` folder; empty when the folder or the file is missing.
    public static func load(from bundle: Bundle = .main) throws -> LoopLibrary {
        guard let url = bundle.url(forResource: "loops", withExtension: "json", subdirectory: "Loops") else { return .empty }
        return try decode(Data(contentsOf: url))
    }

    /// A clip's credit: a loop id of 1…80 characters, letters, digits, ".", "_" and "-".
    public static func isValidID(_ id: String) -> Bool {
        (1...80).contains(id.count) && id.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || "._-".unicodeScalars.contains($0) }
    }
}
