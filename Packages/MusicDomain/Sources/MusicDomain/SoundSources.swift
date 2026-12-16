// 65 · Settings › About › Sound sources: who recorded the instruments La Grilla plays.
//
// The owner's rule: recordings are CC0, public domain (the Unlicense counts as CC0) or CC BY; never
// NC, SA, ND or "no redistribution", and packs are never encrypted (CC BY forbids DRM). Every CC BY
// collection is credited here with its title, author, licence and link, using the credit line its
// licence asks for (docs/sound research report §6); the CC0 and public-domain collections are
// thanked by name. The names, titles and links are proper nouns and stay as they are in both
// languages; the screen's own words are in Instruments.strings (RU and EN).

/// One collection the app must credit (CC BY).
public struct SoundSourceCredit: Equatable, Sendable, Identifiable {
    /// The pipeline's collection id (scripts/instruments/sources.json), as in `SourceCredit.collection`.
    public let collection: String
    public let title: String
    public let author: String
    /// The licence as people read it ("CC BY 3.0") and its deed.
    public let license: String
    public let licenseURL: String
    public let link: String
    /// The exact line the collection asks for (the same text `InstrumentCatalog.acknowledgements` shows).
    public let line: String

    public var id: String { collection }

    public init(collection: String, title: String, author: String, license: String, licenseURL: String, link: String, line: String) {
        self.collection = collection; self.title = title; self.author = author; self.license = license; self.licenseURL = licenseURL
        self.link = link; self.line = line
    }
}

public enum SoundSources {
    /// The Accurate-Salamander line (CC BY 3.0 asks for the author, the title, the licence and a note that the work was changed).
    public static let salamanderCredit = "Grand piano: Accurate-Salamander Grand Piano by Chisato Yamauchi, based on Salamander Grand Piano by "
        + "Alexander Holm — https://www.ir.isas.jaxa.jp/~cyamauch/AccurateSalamander/ — CC BY 3.0 "
        + "(https://creativecommons.org/licenses/by/3.0/). Samples were edited and converted."

    /// Every CC BY collection an instrument of this build plays (built in or in a pack), in the order the screen lists them.
    public static let attributions: [SoundSourceCredit] = [
        SoundSourceCredit(collection: "accurate-salamander", title: "Accurate-Salamander Grand Piano",
                          author: "Chisato Yamauchi, based on Salamander Grand Piano by Alexander Holm", license: "CC BY 3.0",
                          licenseURL: "https://creativecommons.org/licenses/by/3.0/", link: "https://www.ir.isas.jaxa.jp/~cyamauch/AccurateSalamander/",
                          line: salamanderCredit),
        SoundSourceCredit(collection: "jrhodes3d", title: "jRhodes3d", author: "Jeff Learman", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://github.com/sfzinstruments/jlearman.jRhodes3d",
                          line: SourceCredit.jRhodesCredit),
        // 67: not a recording but the feel of generated drums (`LiveGroove`), read from its MIDI.
        SoundSourceCredit(collection: "groove-midi", title: "Groove MIDI Dataset", author: "Google LLC (Magenta)", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://magenta.tensorflow.org/datasets/groove",
                          line: "Drum feel: timing and accents learned from the Groove MIDI Dataset by Google LLC (Magenta) — "
                              + "https://magenta.tensorflow.org/datasets/groove — CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). "
                              + "Summarised into per-style timing and accent tables."),
    ]

    /// The CC0 and public-domain collections, thanked by name (no credit is required), keyed by the
    /// collection-id prefix each name covers.
    public static let thanks: [(name: String, collections: [String])] = [
        ("Versilian Studios (VCSL, VSCO 2 CE)", ["vcsl", "vsco2ce"]),
        ("Karoryfer Samples", ["karoryfer-"]),
        ("Virtuosity Drums", ["virtuosity-drums"]),
        ("FreePats", ["freepats-"]),
        ("Meta Open Sound", ["meta-"]),
        ("jSteelDrum (Jeff Learman, Unlicense)", ["jsteeldrum"]),
        ("ganjo", ["ganjo"]),
        // 74: the seven-string guitar's power chords (CC0, a public-domain dedication), through a baked amp and cabinet.
        ("Carbonthief (Seven String Guitar)", ["carbonthief-"]),
    ]

    /// The names of `thanks`, joined for the screen's "Sounds: %@ — CC0 / public domain." line.
    public static var thanksNames: String { thanks.map(\.name).joined(separator: ", ") }

    /// The credit for a collection, nil when it needs none.
    public static func attribution(for collection: String) -> SoundSourceCredit? {
        attributions.first { $0.collection == collection }
    }

    /// Whether a CC0 / public-domain collection is thanked by name on the screen.
    public static func isThanked(_ collection: String) -> Bool {
        thanks.contains { $0.collections.contains { collection == $0 || ($0.hasSuffix("-") && collection.hasPrefix($0)) } }
    }
}
