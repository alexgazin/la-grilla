// 65 · Settings › About › Sound sources: who recorded the instruments La Grilla plays.
//
// The owner's rule: recordings are CC0, public domain (the Unlicense counts as CC0) or CC BY; never
// NC, SA, ND or "no redistribution", and packs are never encrypted (CC BY forbids DRM). Every CC BY
// collection is credited here with its title, author, licence and link, using the credit line its
// licence asks for (docs/sound research report §6); the CC0 and public-domain collections are
// thanked by name. 84: the two CC BY data sets whose played phrases ship are credited too. The names, titles
// and links are proper nouns and stay as they are in both languages; the screen's own words are in Instruments.strings (RU and EN).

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

    /// Every CC BY collection an instrument of this build plays (built in or in a pack), then the ones its drummers' and guitarists'
    /// phrases come from (Resources/Phrases), in the order the screen lists them.
    public static let attributions: [SoundSourceCredit] = [
        SoundSourceCredit(collection: "accurate-salamander", title: "Accurate-Salamander Grand Piano",
                          author: "Chisato Yamauchi, based on Salamander Grand Piano by Alexander Holm", license: "CC BY 3.0",
                          licenseURL: "https://creativecommons.org/licenses/by/3.0/", link: "https://www.ir.isas.jaxa.jp/~cyamauch/AccurateSalamander/",
                          line: salamanderCredit),
        SoundSourceCredit(collection: "jrhodes3d", title: "jRhodes3d", author: "Jeff Learman", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://github.com/sfzinstruments/jlearman.jRhodes3d",
                          line: SourceCredit.jRhodesCredit),
        // 80: recordings published for research, edited by scripts/instruments/derive.py.
        SoundSourceCredit(collection: "eg-ipt-lead", title: "EG-IPT Dataset", author: "Marco Fiorini, Nicolas Brochec, Joakim Borg, Riccardo Pasini", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://zenodo.org/records/15205644",
                          line: "Overdriven guitar: EG-IPT Dataset (Electric Guitar Instrumental Playing Techniques) by Marco Fiorini, Nicolas Brochec, Joakim Borg and Riccardo Pasini — https://zenodo.org/records/15205644 — CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). The direct signal was tuned and played through our amplifier and a cabinet measured from the same recordings."),
        SoundSourceCredit(collection: "carbonthief-amped", title: "Seven String Guitar through an EG-IPT cabinet", author: "Carbonthief (CC0); Marco Fiorini, Nicolas Brochec, Joakim Borg, Riccardo Pasini", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://zenodo.org/records/15205644",
                          line: "Power chords: Seven String Guitar by Carbonthief (CC0), through a cabinet measured from the EG-IPT Dataset (Electric Guitar Instrumental Playing Techniques) by Marco Fiorini, Nicolas Brochec, Joakim Borg and Riccardo Pasini — https://zenodo.org/records/15205644 — CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). Amplified and edited."),
        SoundSourceCredit(collection: "guitar-body", title: "AG-PT-set", author: "Domenico Stefani, Luca Turchet (CIMIL)", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://zenodo.org/records/10159492",
                          line: "Acoustic guitar percussion: AG-PT-set, Acoustic Guitar Playing Technique dataset by Domenico Stefani, Luca Turchet and the CIMIL lab — https://zenodo.org/records/10159492 — CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). Single hits were cut out and edited."),
        SoundSourceCredit(collection: "tabla", title: "Tabla strokes dataset", author: "Subodh Deolekar", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://zenodo.org/records/4327350",
                          line: "Tabla: Tabla strokes dataset by Subodh Deolekar — https://zenodo.org/records/4327350 — CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). Strokes were selected and levelled; the glides are made from open strokes."),
        SoundSourceCredit(collection: "tanpura", title: "Indian Tanpura Audio & Features Dataset", author: "Krishna Rao Venkata Maddela", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://zenodo.org/records/20627166",
                          line: "Tanpura: Indian Tanpura Audio & Features Dataset by Krishna Rao Venkata Maddela — https://zenodo.org/records/20627166 — CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). Excerpts were tuned and levelled."),
        // 67: no recordings but played notes: 84, the drummers' phrases that ship (`DrumPhrases`) as well as the feel of generated drums (`LiveGroove`).
        SoundSourceCredit(collection: "groove-midi", title: "Groove MIDI Dataset", author: "Google LLC (Magenta)", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://magenta.tensorflow.org/datasets/groove",
                          line: "Live drums: phrases and fills played by the drummers of the Groove MIDI Dataset by Google LLC (Magenta) — "
                              + "https://magenta.tensorflow.org/datasets/groove — CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). "
                              + "Phrases were selected, cut and moved to the app's drum pads; their timing and accents also shape generated beats."),
        // 84: the guitarists' chord figures that ship (`GuitarPhrases`).
        SoundSourceCredit(collection: "guitarset", title: "GuitarSet", author: "Q. Xi, R. Bittner, J. Pauwels, X. Ye, J. P. Bello (NYU MARL)", license: "CC BY 4.0",
                          licenseURL: "https://creativecommons.org/licenses/by/4.0/", link: "https://guitarset.weebly.com",
                          line: "Live guitar chords: accompaniment from the annotations of GuitarSet by Q. Xi, R. Bittner, J. Pauwels, X. Ye and J. P. Bello (NYU MARL) — "
                              + "https://guitarset.weebly.com — CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/). "
                              + "Figures were cut to one chord, moved to the song's chords and given dynamics; none of its audio is used."),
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
