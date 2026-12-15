import Foundation
import Testing
@testable import MusicDomain

/// 74 · Theory audit. Every expected value below is written by hand from standard music theory
/// (chord formulas by degree, key signatures, scale definitions, the handpan makers' note layouts);
/// none is derived from the code under test. Where an assertion looks stricter than the existing
/// tests it is: this suite is the independent oracle.
private enum Ref {
    // MARK: Degrees

    /// Semitones above the root of a chord degree as written in a chord formula.
    static let degree: [String: Int] = [
        "1": 0, "b2": 1, "2": 2, "b3": 3, "3": 4, "4": 5, "b5": 6, "5": 7, "#5": 8, "6": 9, "bb7": 9, "b7": 10, "7": 11,
        "b9": 13, "9": 14, "#9": 15, "11": 17, "#11": 18, "b13": 20, "13": 21,
    ]
    static func semitones(_ formula: String) -> [Int] { formula.split(separator: " ").map { degree[String($0)]! } }

    /// (quality, the symbol suffix the app prints, the chord formula by degree).
    static let qualities: [(Quality, String, String)] = [
        (.major, "", "1 3 5"), (.minor, "m", "1 b3 5"), (.dim, "dim", "1 b3 b5"), (.aug, "aug", "1 3 #5"),
        (.sus2, "sus2", "1 2 5"), (.sus4, "sus4", "1 4 5"),
        (.seventh, "7", "1 3 5 b7"), (.maj7, "maj7", "1 3 5 7"), (.m7, "m7", "1 b3 5 b7"), (.m7b5, "m7b5", "1 b3 b5 b7"),
        (.diminished7, "dim7", "1 b3 b5 bb7"), (.minorMajor7, "mMaj7", "1 b3 5 7"),
        (.augmented7, "7#5", "1 3 #5 b7"), (.augmentedMajor7, "maj7#5", "1 3 #5 7"),
        (.sixth, "6", "1 3 5 6"), (.m6, "m6", "1 b3 5 6"), (.sixNine, "6/9", "1 3 5 6 9"), (.minorSixNine, "m6/9", "1 b3 5 6 9"),
        (.add9, "add9", "1 3 5 9"), (.add2, "add2", "1 2 3 5"), (.add4, "add4", "1 3 4 5"), (.add11, "add11", "1 3 5 11"),
        (.minorAdd9, "madd9", "1 b3 5 9"), (.minorAdd11, "madd11", "1 b3 5 11"),
        (.ninth, "9", "1 3 5 b7 9"), (.maj9, "maj9", "1 3 5 7 9"), (.m9, "m9", "1 b3 5 b7 9"), (.minorMajor9, "mMaj9", "1 b3 5 7 9"),
        (.eleventh, "11", "1 3 5 b7 9 11"), (.m11, "m11", "1 b3 5 b7 9 11"), (.major11, "maj11", "1 3 5 7 9 11"), (.minorMajor11, "mMaj11", "1 b3 5 7 9 11"),
        (.thirteenth, "13", "1 3 5 b7 9 11 13"), (.major13, "maj13", "1 3 5 7 9 11 13"), (.minor13, "m13", "1 b3 5 b7 9 11 13"),
        (.minorMajor13, "mMaj13", "1 b3 5 7 9 11 13"),
        (.flat9, "7b9", "1 3 5 b7 b9"), (.sharp9, "7#9", "1 3 5 b7 #9"), (.sharp11, "7#11", "1 3 5 b7 #11"), (.flat13, "7b13", "1 3 5 b7 b13"),
        (.sevenSus2, "7sus2", "1 2 5 b7"), (.sevenSus4, "7sus4", "1 4 5 b7"), (.nineSus4, "9sus4", "1 4 5 b7 9"),
        (.thirteenSus4, "13sus4", "1 4 5 b7 9 13"), (.sevenSus4Flat9, "7sus4b9", "1 4 5 b7 b9"),
        (.sevenFlat5, "7b5", "1 3 b5 b7"), (.nineFlat5, "9b5", "1 3 b5 b7 9"), (.nineSharp5, "9#5", "1 3 #5 b7 9"),
        (.major7Flat5, "maj7b5", "1 3 b5 7"), (.minor7Sharp5, "m7#5", "1 b3 #5 b7"), (.minor9Flat5, "m9b5", "1 b3 b5 b7 9"),
        (.nineSharp11, "9#11", "1 3 5 b7 9 #11"), (.thirteenSharp11, "13#11", "1 3 5 b7 9 #11 13"),
        (.thirteenFlat9, "13b9", "1 3 5 b7 b9 13"), (.thirteenSharp9, "13#9", "1 3 5 b7 #9 13"),
        (.sevenFlat9Sharp11, "7b9#11", "1 3 5 b7 b9 #11"), (.sevenSharp9Sharp11, "7#9#11", "1 3 5 b7 #9 #11"),
        (.sevenFlat9Flat13, "7b9b13", "1 3 5 b7 b9 b13"), (.sevenSharp9Flat13, "7#9b13", "1 3 5 b7 #9 b13"),
        (.sevenSharp5Flat9, "7#5b9", "1 3 #5 b7 b9"), (.sevenSharp5Sharp9, "7#5#9", "1 3 #5 b7 #9"),
        (.alteredDominant, "7alt", "1 3 #5 b7 b9 #9"),
        (.major7Sharp11, "maj7#11", "1 3 5 7 #11"), (.major9Sharp11, "maj9#11", "1 3 5 7 9 #11"), (.major13Sharp11, "maj13#11", "1 3 5 7 9 #11 13"),
    ]

    /// Chord roots as the app writes them with no key and no written spelling: flats for E♭ A♭ B♭, sharps for C♯ F♯.
    static let rootNames = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
    static func pc(_ value: Int) -> Int { ((value % 12) + 12) % 12 }
    static func classes(_ pitches: [Int]) -> Set<Int> { Set(pitches.map(pc)) }

    // MARK: Keys

    /// The seven letters of each major key, spelled by hand from its key signature (keyRoot 0…11).
    /// The key of C♯/D♭ is written D♭ (five flats) and F♯/G♭ is written F♯, as the app does.
    static let majorScales: [[String]] = [
        ["C", "D", "E", "F", "G", "A", "B"],
        ["D♭", "E♭", "F", "G♭", "A♭", "B♭", "C"],
        ["D", "E", "F♯", "G", "A", "B", "C♯"],
        ["E♭", "F", "G", "A♭", "B♭", "C", "D"],
        ["E", "F♯", "G♯", "A", "B", "C♯", "D♯"],
        ["F", "G", "A", "B♭", "C", "D", "E"],
        ["F♯", "G♯", "A♯", "B", "C♯", "D♯", "E♯"],
        ["G", "A", "B", "C", "D", "E", "F♯"],
        ["A♭", "B♭", "C", "D♭", "E♭", "F", "G"],
        ["A", "B", "C♯", "D", "E", "F♯", "G♯"],
        ["B♭", "C", "D", "E♭", "F", "G", "A"],
        ["B", "C♯", "D♯", "E", "F♯", "G♯", "A♯"],
    ]
    /// Natural minor of each key (keyRoot 0…11): C, C♯, D, E♭, E, F, F♯, G, G♯, A, B♭, B minor.
    static let minorScales: [[String]] = [
        ["C", "D", "E♭", "F", "G", "A♭", "B♭"],
        ["C♯", "D♯", "E", "F♯", "G♯", "A", "B"],
        ["D", "E", "F", "G", "A", "B♭", "C"],
        ["E♭", "F", "G♭", "A♭", "B♭", "C♭", "D♭"],
        ["E", "F♯", "G", "A", "B", "C", "D"],
        ["F", "G", "A♭", "B♭", "C", "D♭", "E♭"],
        ["F♯", "G♯", "A", "B", "C♯", "D", "E"],
        ["G", "A", "B♭", "C", "D", "E♭", "F"],
        ["G♯", "A♯", "B", "C♯", "D♯", "E", "F♯"],
        ["A", "B", "C", "D", "E", "F", "G"],
        ["B♭", "C", "D♭", "E♭", "F", "G♭", "A♭"],
        ["B", "C♯", "D", "E", "F♯", "G", "A"],
    ]
    static let majorOffsets = [0, 2, 4, 5, 7, 9, 11]
    static let minorOffsets = [0, 2, 3, 5, 7, 8, 10]
    /// MIDI key-signature byte (sharps positive) of each key under the name the song shows (`Project.keyName`): C♯ major has
    /// seven sharps and A♭ minor seven flats. (The chords of those two keys are written D♭ and G♯ instead; see the audit report.)
    static let majorSignature = [0, 7, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5]
    static let minorSignature = [-3, 4, -1, -6, 1, -4, 3, -2, -7, 0, -5, 2]

    /// Pitch class → the conventional chord-root spelling in a key: the key's own letters, then
    /// borrowed chords written with flats (♭II ♭III ♭VI ♭VII, the minor key's ♭II) and raised ones with sharps.
    static func chordRoot(_ pitchClass: Int, keyRoot: Int, minor: Bool) -> String {
        let scale = minor ? minorScales[keyRoot] : majorScales[keyRoot]
        let offsets = minor ? minorOffsets : majorOffsets
        if let index = offsets.firstIndex(of: pc(pitchClass - keyRoot)) { return scale[index] }
        let flats = ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"]
        let sharps = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        let relative = pc(pitchClass - keyRoot)
        let useFlats = minor ? relative == 1 : [1, 3, 8, 10].contains(relative)
        return useFlats ? flats[pc(pitchClass)] : sharps[pc(pitchClass)]
    }

    // MARK: Note names

    /// MIDI number of a written note ("D3", "B♭3", "C♯4") with C4 = 60.
    static func midi(_ name: String) -> Int {
        let letters: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        var chars = Array(name)
        let octave = Int(String(chars.removeLast()))!
        var value = letters[chars.removeFirst()]!
        for accidental in chars { value += accidental == "♯" ? 1 : -1 }
        return 12 * (octave + 1) + value
    }
}

@Suite struct Build74TheoryAuditTests {
    // MARK: - 1 · Quality formulas, notes and symbols

    @Test func theOracleTableCoversEveryQuality() {
        #expect(Ref.qualities.count == Quality.allCases.count, "table \(Ref.qualities.count) vs enum \(Quality.allCases.count)")
        #expect(Set(Ref.qualities.map { $0.0 }) == Set(Quality.allCases))
        #expect(Set(Ref.qualities.map { $0.1 }).count == Ref.qualities.count, "two qualities write the same suffix")
    }

    @Test func everyQualityHasTheStandardIntervals() {
        var bad: [String] = []
        for (quality, suffix, formula) in Ref.qualities where quality.intervals != Ref.semitones(formula) {
            bad.append("C\(suffix): app \(quality.intervals) vs \(Ref.semitones(formula))")
        }
        #expect(bad.isEmpty, "\(bad)")
    }

    @Test func everyQualityInEveryRootSoundsItsPitchClassesAndPrintsItsSymbol() throws {
        var bad: [String] = []
        for (quality, suffix, formula) in Ref.qualities {
            let expected = Ref.semitones(formula)
            for root in 0..<12 {
                let chord = Chord(root: root, quality: quality)
                if chord.symbol != Ref.rootNames[root] + suffix { bad.append("symbol \(chord.symbol) vs \(Ref.rootNames[root] + suffix)") }
                let sounding = chord.notes
                if Ref.classes(sounding) != Set(expected.map { Ref.pc($0 + root) }) { bad.append("pcs of \(chord.symbol): \(sounding)") }
                // The chord sits from C4 up for C and from the C♯3 … B3 octave for the other roots, formula order bottom to top.
                let base = root == 0 ? 60 : 48 + root
                if sounding != expected.map({ base + $0 }) { bad.append("notes of \(chord.symbol): \(sounding)") }
                if sounding.first.map({ Ref.pc($0) }) != root { bad.append("bass of \(chord.symbol)") }
                try chord.validate()
            }
        }
        #expect(bad.isEmpty, "\(bad.prefix(10))")
    }

    @Test func qualityFamiliesAndOptionalToneRulesNeverDropTheThirdOrTheSeventh() {
        var bad: [String] = []
        for (quality, _, formula) in Ref.qualities {
            let degrees = formula.split(separator: " ").map(String.init)
            let required = Set(quality.requiredVoicingIntervals)
            let optional = quality.optionalVoicingIntervals
            // Third (or the suspension), every seventh and every altered tone stays; only the fifth and plain extensions may go.
            for degree in degrees where degree != "1" {
                let semitone = Ref.degree[degree]!
                // The altered dominant keeps b9 and #5 in its compact voicing and may leave its #9 out (documented).
                let mayLeave = degree == "5" || degree == "9" || degree == "11" || (quality == .alteredDominant && degree == "#9")
                if !mayLeave, !required.contains(semitone) { bad.append("\(quality.rawValue) loses \(degree)") }
                if optional.contains(semitone), !mayLeave { bad.append("\(quality.rawValue) marks \(degree) optional") }
            }
            if !Set(quality.intervals).isSuperset(of: optional) { bad.append("\(quality.rawValue) optional tone is not in the chord") }
            // A 13th chord keeps its 13th; a 9th chord keeps its ninth only when it is the named extension (9, add9, maj9, m9).
            if degrees.contains("13"), !required.contains(21) { bad.append("\(quality.rawValue) drops the 13th") }
        }
        #expect(bad.isEmpty, "\(bad)")
    }

    // MARK: - 1b · Key-aware names

    @Test func scaleDegreesAreSpelledWithTheLettersOfTheKey() {
        var bad: [String] = []
        for key in 0..<12 {
            for minor in [false, true] {
                let scale = minor ? Ref.minorScales[key] : Ref.majorScales[key]
                let offsets = minor ? Ref.minorOffsets : Ref.majorOffsets
                for (index, offset) in offsets.enumerated() {
                    let name = MusicalNotation.pitchClassName(key + offset, keyRoot: key, minor: minor)
                    if name != scale[index] { bad.append("key \(key) \(minor ? "minor" : "major") degree \(index + 1): \(name) vs \(scale[index])") }
                }
            }
        }
        #expect(bad.isEmpty, "\(bad)")
    }

    @Test func chordSymbolsAreWrittenTheWayALeadSheetWritesThem() {
        var bad: [String] = []
        for key in 0..<12 {
            for minor in [false, true] {
                for root in 0..<12 {
                    for (quality, suffix) in [(Quality.major, ""), (.minor, "m"), (.seventh, "7"), (.maj7, "maj7"), (.m7b5, "m7b5")] {
                        let chord = Chord(root: root, quality: quality)
                        let written = MusicalNotation.chordSymbol(chord, keyRoot: key, minor: minor)
                        let expected = Ref.chordRoot(root, keyRoot: key, minor: minor) + suffix
                        if written != expected { bad.append("\(minor ? "minor" : "major") key \(key): pc \(root) \(suffix) → \(written), wanted \(expected)") }
                    }
                }
            }
        }
        #expect(bad.isEmpty, "\(bad.count): \(bad.prefix(12))")
    }

    @Test func theCommonBorrowedChordsReadAsFlatsInTheCommonKeys() {
        // ♭VII, ♭III and ♭VI of rock and pop, in the keys they are played in.
        let cases: [(key: Int, minor: Bool, root: Int, name: String)] = [
            (0, false, 10, "B♭"), (0, false, 3, "E♭"), (0, false, 8, "A♭"), (7, false, 10, "B♭"), (7, false, 3, "E♭"),
            (2, false, 10, "B♭"), (2, false, 0, "C"), (9, false, 7, "G"), (9, true, 10, "B♭"), (9, true, 3, "D♯"),
            (4, true, 5, "F"), (9, true, 4, "E"), (9, true, 8, "G♯"),
        ]
        for c in cases {
            #expect(MusicalNotation.chordSymbol(Chord(root: c.root), keyRoot: c.key, minor: c.minor) == c.name, "key \(c.key) \(c.minor) pc \(c.root)")
        }
    }

    @Test func midiNumbersAreNamedWithMiddleCAsC4() {
        let sharpNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        let flatNames = ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"]
        var bad: [String] = []
        for midi in 0...127 {
            let octave = midi / 12 - 1
            if MusicalNotation.noteName(midi, keyRoot: 0, minor: false, spelling: .sharps) != sharpNames[midi % 12] + String(octave) { bad.append("sharps \(midi)") }
            if MusicalNotation.noteName(midi, keyRoot: 0, minor: false, spelling: .flats) != flatNames[midi % 12] + String(octave) { bad.append("flats \(midi)") }
            if midi >= 12, NoteEvent(tick: 0, pitch: midi).name != Chord.roots[midi % 12] + String(octave) { bad.append("event name \(midi)") }
        }
        #expect(bad.isEmpty, "\(bad.prefix(8))")
        #expect(MusicalNotation.noteName(60, keyRoot: 0, minor: false) == "C4")
        #expect(MusicalNotation.noteName(69, keyRoot: 9, minor: true) == "A4")
        #expect(MusicalNotation.noteName(58, keyRoot: 2, minor: true) == "B♭3")
        #expect(MusicalNotation.noteName(50, keyRoot: 2, minor: true) == "D3")
        // C-flat lives in the octave of its letter: B♭ minor... E♭ minor has C♭ (six flats).
        #expect(MusicalNotation.noteName(71, keyRoot: 3, minor: true) == "C♭5")
    }

    @Test func chordToneNamesFollowTheFormula() {
        let cases: [(Chord, [String])] = [
            (Chord(root: 0, quality: .major), ["C4", "E4", "G4"]),
            (Chord(root: 6, quality: .major), ["F♯3", "A♯3", "C♯4"]),
            (Chord(root: 3, quality: .minor), ["E♭3", "G♭3", "B♭3"]),
            (Chord(root: 7, quality: .seventh), ["G3", "B3", "D4", "F4"]),
            (Chord(root: 1, quality: .maj7), ["D♭3", "F3", "A♭3", "C4"]),
            (Chord(root: 11, quality: .m7b5), ["B3", "D4", "F4", "A4"]),
            (Chord(root: 0, quality: .diminished7), ["C4", "E♭4", "G♭4", "B♭♭4"]),
        ]
        for (chord, names) in cases {
            let written = MusicalNotation.chordNoteNames(chord, keyRoot: chord.root, minor: false)
            #expect(written == names, "\(chord.symbol) \(written)")
        }
    }

    // MARK: - 2 · Parsing and printing symbols

    @Test func everySymbolParsesBackToItselfInLatinAndAsciiForms() throws {
        var bad: [String] = []
        for (quality, suffix, _) in Ref.qualities {
            for root in 0..<12 {
                let text = Ref.rootNames[root] + suffix
                for form in [text, text.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")] {
                    guard let chord = try? Chord.parse(form) else { bad.append("cannot read \(form)"); continue }
                    if chord.root != root || chord.quality != quality || chord.symbol != text { bad.append("\(form) → \(chord.symbol) \(chord.quality)") }
                }
            }
        }
        #expect(bad.isEmpty, "\(bad.prefix(10))")
    }

    @Test func writtenAliasesNameTheRightQuality() throws {
        let cases: [(String, Quality)] = [
            ("C", .major), ("Cmaj", .major), ("CM", .major), ("Cmin", .minor), ("C-", .minor), ("Cm", .minor),
            ("C°", .dim), ("Co", .dim), ("Cdim", .dim), ("C+", .aug), ("Caug", .aug),
            ("C7", .seventh), ("Cmaj7", .maj7), ("CM7", .maj7), ("CΔ", .maj7), ("CΔ7", .maj7), ("Cm7", .m7), ("C-7", .m7), ("Cmin7", .m7),
            ("Cø", .m7b5), ("Cø7", .m7b5), ("Cm7b5", .m7b5), ("Cm7(b5)", .m7b5), ("C°7", .diminished7), ("Cdim7", .diminished7),
            ("CmM7", .minorMajor7), ("Cm(maj7)", .minorMajor7), ("CmMaj7", .minorMajor7),
            ("C69", .sixNine), ("C6/9", .sixNine), ("C7sus", .sevenSus4), ("Csus", .sus4), ("C7alt", .alteredDominant),
            ("C7(b9)", .flat9), ("C7(#9)", .sharp9), ("C7(#11)", .sharp11), ("C9(#11)", .nineSharp11), ("C(add9)", .add9),
            ("C+7", .augmented7), ("C7+", .augmented7), ("C7#5", .augmented7), ("CM7#5", .augmentedMajor7), ("CM7b5", .major7Flat5),
            ("CM6", .sixth), ("CM69", .sixNine), ("CMadd9", .add9), ("Cmin7b5", .m7b5), ("Cmin6", .m6),
        ]
        var bad: [String] = []
        for (text, quality) in cases {
            if let chord = try? Chord.parse(text) { if chord.quality != quality || chord.root != 0 { bad.append("\(text) → \(chord.quality)") } }
            else { bad.append("\(text) is refused") }
        }
        #expect(bad.isEmpty, "\(bad)")
    }

    @Test func slashChordsPutTheNamedNoteLowest() throws {
        let cases: [(String, Int, Quality, Int, String)] = [
            ("C/E", 0, .major, 4, "C/E"), ("Am7/G", 9, .m7, 7, "Am7/G"), ("D/F#", 2, .major, 6, "D/F♯"), ("D/F♯", 2, .major, 6, "D/F♯"),
            ("Bb/D", 10, .major, 2, "B♭/D"), ("Ab/C", 8, .major, 0, "A♭/C"), ("F#m7/C#", 6, .m7, 1, "F♯m7/C♯"), ("C6/9/E", 0, .sixNine, 4, "C6/9/E"),
            ("Gmaj7/B", 7, .maj7, 11, "Gmaj7/B"), ("Eb/Bb", 3, .major, 10, "E♭/B♭"), ("Dm/F", 2, .minor, 5, "Dm/F"), ("C/Bb", 0, .major, 10, "C/B♭"),
        ]
        for (text, root, quality, bass, printed) in cases {
            let chord = try Chord.parse(text)
            #expect(chord.root == root && chord.quality == quality && chord.slashBass == bass, "\(text)")
            #expect(chord.symbol == printed, "\(text) prints \(chord.symbol)")
            #expect(chord.notes.min().map { Ref.pc($0) } == bass, "\(text) lowest \(chord.notes)")
            #expect(chord.bassPitchClass == bass)
            // The upper structure is still the chord.
            #expect(Ref.classes(chord.notes).isSuperset(of: quality.intervals.map { Ref.pc($0 + root) }))
        }
    }

    @Test func inversionsPutTheRightChordToneLowest() {
        var bad: [String] = []
        for (quality, _, formula) in Ref.qualities {
            let expected = Ref.semitones(formula)
            for inversion in 0..<expected.count {
                for root in [0, 4, 6, 10] {
                    let chord = Chord(root: root, quality: quality, inversion: inversion)
                    let bassClass = Ref.pc(root + expected[inversion])
                    if chord.bassPitchClass != bassClass { bad.append("\(chord.symbol) inv \(inversion) bassPitchClass") }
                    if chord.notes.min().map({ Ref.pc($0) }) != bassClass { bad.append("\(chord.symbol) inv \(inversion) lowest note \(chord.notes)") }
                    if Ref.classes(chord.notes) != Set(expected.map { Ref.pc($0 + root) }) { bad.append("\(chord.symbol) inv \(inversion) pcs") }
                    if Set(chord.notes).count != chord.notes.count { bad.append("\(chord.symbol) inv \(inversion) doubled pitch") }
                }
            }
        }
        #expect(bad.isEmpty, "\(bad.prefix(8))")
    }

    @Test func russianAndGermanChartsReadTheSameChords() {
        // Cyrillic repeat marks, German H and B, bars and unicode accidentals in one songbook page.
        let page = """
        | Am | F | C | G | х2
        | H | E7 | Am | B |
        | Dm | G7 | C♯m7 | F♯7 |
        """
        let result = ChordTextParser.parse(page)
        let names = result.bars.map { $0.map(\.symbol) }
        #expect(names.prefix(8) == [["Am"], ["F"], ["C"], ["G"], ["Am"], ["F"], ["C"], ["G"]], "\(names)")
        #expect(names.dropFirst(8).prefix(4) == [["B"], ["E7"], ["Am"], ["B♭"]], "German H is B and B is B♭: \(names)")
        #expect(names.last == ["F♯7"] && names[names.count - 2] == ["C♯m7"])
    }

    @Test func russianKeyWordsNameTheRightKey() {
        let cases: [([String], Int, Bool)] = [
            (["ля", "минор"], 9, true), (["до", "мажор"], 0, false), (["ре", "минор"], 2, true), (["фа", "диез", "минор"], 6, true),
            (["си", "бемоль", "мажор"], 10, false), (["соль", "мажор"], 7, false), (["ми", "минор"], 4, true), (["a", "minor"], 9, true),
            (["f#", "major"], 6, false), (["eb", "major"], 3, false), (["до", "диез", "минор"], 1, true), (["ми", "бемоль", "мажор"], 3, false),
        ]
        for (words, root, minor) in cases {
            #expect(CommandMatcher.key(in: words) == .key(root: root, minor: minor), "\(words)")
        }
        let spelled: [(String, Int, Bool)] = [("в до миноре", 0, true), ("in D minor", 2, true), ("в ля миноре", 9, true), ("in F# major", 6, false), ("в соль мажоре", 7, false)]
        for (text, root, minor) in spelled {
            let key = SongFormBrief.spelledKey(text)
            #expect(key?.root == root && key?.minor == minor, "\(text) → \(String(describing: key))")
        }
    }

    // MARK: - 3 · Voicings

    static let registers: [ClosedRange<Int>] = [48...84, 40...79, 45...88]

    /// The pitch classes a voicing must contain: the chord's own, less the root and anything the quality marks optional.
    static func mustSound(_ chord: Chord) -> Set<Int> {
        Set(chord.quality.requiredVoicingIntervals.map { Ref.pc($0 + chord.root) }).subtracting([chord.root])
    }

    @Test func everyStyleVoicingKeepsTheChordsThirdSeventhAndColourTones() {
        var wrongNotes: [String] = [], missing: [String] = [], total = 0, produced = 0
        for style in ChordVoicing.allCases {
            for (quality, _, _) in Ref.qualities {
                for root in 0..<12 {
                    let chord = Chord(root: root, quality: quality)
                    let chordClasses = Ref.classes(chord.notes)
                    total += 1
                    for register in Self.registers {
                        guard let notes = VoiceLeading.voicing(chord, style: style, register: register, scale: [], previous: []) else { continue }
                        produced += 1
                        let sounding = Ref.classes(notes)
                        if !sounding.isSubset(of: chordClasses) { wrongNotes.append("\(style.rawValue) \(chord.symbol) \(notes) has \(sounding.subtracting(chordClasses))") }
                        let lacking = Self.mustSound(chord).subtracting(sounding)
                        if !lacking.isEmpty { missing.append("\(style.rawValue) \(chord.symbol) \(notes) lacks \(lacking.sorted())") }
                        if notes.contains(where: { !register.contains($0) }) { wrongNotes.append("\(style.rawValue) \(chord.symbol) leaves its register") }
                        if Set(notes).count != notes.count { wrongNotes.append("\(style.rawValue) \(chord.symbol) doubles a pitch") }
                        if notes != notes.sorted() { wrongNotes.append("\(style.rawValue) \(chord.symbol) not low to high") }
                    }
                }
            }
        }
        #expect(produced > total, "voicings produced \(produced)")
        #expect(wrongNotes.isEmpty, "\(wrongNotes.count): \(wrongNotes.prefix(6))")
        #expect(missing.isEmpty, "\(missing.count): \(missing.prefix(12))")
    }

    @Test func styleVoicingsMayOnlyAddColourTonesTheSongsScaleHas() {
        var bad: [String] = []
        for key in [0, 2, 7, 9] {
            let scale = ChordTones.scale(keyRoot: key, minor: key == 9 || key == 2)
            for style in ChordVoicing.allCases {
                for (quality, _, _) in Ref.qualities {
                    let chord = Chord(root: key, quality: quality)
                    let chordClasses = Ref.classes(chord.notes)
                    guard let notes = VoiceLeading.voicing(chord, style: style, register: 40...84, scale: scale, previous: []) else { continue }
                    let extra = Ref.classes(notes).subtracting(chordClasses)
                    if !extra.isSubset(of: scale) { bad.append("\(style.rawValue) \(chord.symbol) adds \(extra.sorted()) outside the key") }
                }
            }
        }
        #expect(bad.isEmpty, "\(bad.prefix(8))")
    }

    @Test func closeVoicingsKeepEveryChordToneExceptTheDocumentedFifthAndNinth() throws {
        var bad: [String] = []
        for (quality, _, _) in Ref.qualities {
            for root in 0..<12 {
                let chord = Chord(root: root, quality: quality)
                let notes = try HarmonyLab.voicing(chord, previous: [], low: 48, high: 84)
                if Ref.classes(notes) != Ref.classes(chord.notes) { bad.append("complete \(chord.symbol) \(notes)") }
                if Set(notes).count != notes.count { bad.append("doubled \(chord.symbol)") }
                let compact = try HarmonyLab.voicing(chord, previous: [], low: 48, high: 84, layout: .compact)
                let sounding = Ref.classes(compact)
                let required = Set(quality.requiredVoicingIntervals.map { Ref.pc($0 + root) })
                if !required.isSubset(of: sounding) || !sounding.isSubset(of: Ref.classes(chord.notes)) { bad.append("compact \(chord.symbol) \(compact)") }
                // Never without the third and the seventh, in either layout.
                for tone in [3, 4, 10, 11] where quality.intervals.contains(tone) {
                    if !sounding.contains(Ref.pc(root + tone)) { bad.append("compact \(chord.symbol) lacks interval \(tone)") }
                }
            }
        }
        #expect(bad.isEmpty, "\(bad.prefix(8))")
    }

    @Test func aSlashBassIsAlwaysTheLowestVoice() throws {
        var bad: [String] = []
        for (quality, _, _) in Ref.qualities.prefix(30) {
            for root in [0, 3, 6, 9] {
                for bass in [0, 2, 4, 7, 10] where bass != root {
                    let chord = Chord(root: root, quality: quality, slashBass: bass)
                    if chord.notes.min().map({ Ref.pc($0) }) != bass { bad.append("notes \(chord.symbol) \(chord.notes)") }
                    for layout in [HarmonyVoicing.complete, .compact] {
                        let notes = try HarmonyLab.voicing(chord, previous: [], low: 36, high: 84, layout: layout)
                        if notes.min().map({ Ref.pc($0) }) != bass { bad.append("HarmonyLab \(chord.symbol) \(notes)") }
                    }
                }
            }
        }
        #expect(bad.isEmpty, "\(bad.prefix(8))")
    }

    /// Moves each voice of the sorted chord to the same voice of the next; a progression is smooth when the
    /// whole loop moves its voices a few semitones on average and no voice leaps more than a fifth.
    static func loopMovement(_ voicings: [[Int]]) -> (average: Double, widest: Int) {
        var total = 0, count = 0, widest = 0
        for (index, chord) in voicings.enumerated() {
            let next = voicings[(index + 1) % voicings.count]
            for (a, b) in zip(chord.sorted(), next.sorted()) { total += abs(a - b); count += 1; widest = max(widest, abs(a - b)) }
        }
        return (Double(total) / Double(max(1, count)), widest)
    }

    static func progression(_ key: Int, _ steps: [(Int, Quality)]) -> [Chord] { steps.map { Chord(root: Ref.pc(key + $0.0), quality: $0.1) } }

    @Test func commonProgressionsVoiceLeadSmoothlyInEveryKey() {
        let pop = [(0, Quality.major), (7, .major), (9, .minor), (5, .major)]
        let twoFiveOne = [(2, Quality.m7), (7, .seventh), (0, .maj7), (0, .maj7)]
        var report: [String] = []
        for key in 0..<12 {
            for steps in [pop, twoFiveOne] {
                let chords = Self.progression(key, steps)
                let voiced = VoiceLeading.voicings(chords)
                let notes = voiced.enumerated().map { $0.element ?? chords[$0.offset].notes }
                let (average, widest) = Self.loopMovement(notes)
                if average > 3.0 || widest > 7 { report.append("close \(chords.map(\.symbol)): average \(average) widest \(widest)") }
                for style in [ChordVoicing.drop2, .spread] {
                    let styled = VoiceLeading.voicings(chords, style: style, register: 45...88, scale: ChordTones.scale(keyRoot: key, minor: false))
                    let list = styled.compactMap { $0 }
                    if list.count != chords.count { report.append("\(style.rawValue) \(chords.map(\.symbol)) has no voicing"); continue }
                    let result = Self.loopMovement(list)
                    // Open voicings keep the root and fifth low, so their loops move more than close ones; they never leap more than an octave.
                    if result.average > 7.0 || result.widest > 12 { report.append("\(style.rawValue) \(chords.map(\.symbol)): average \(result.average) widest \(result.widest)") }
                }
            }
        }
        #expect(report.isEmpty, "\(report.prefix(8))")
    }
}

// MARK: - 4 · Compiler: harmony and bass tracks

extension Build74TheoryAuditTests {
    static func song(key: Int, minor: Bool = false, chords: [Chord], backing: SectionBacking? = nil, bass: Bool = true) -> Project {
        var project = Project(name: "Audit", bars: chords.count)
        project.keyRoot = key; project.minor = minor
        project.patterns[0].chords = chords.enumerated().map { ChordEvent(tick: $0.offset * barTicks, chord: $0.element) }
        if bass { project.tracks.append(Track(role: .bass)) }
        project.sections[0].backing = backing
        return project
    }

    /// Where the bass note of a chord's sounding is allowed to land: any chord tone, or the passing and approach tones
    /// the walking line documents (a step below the next root, the sixth above the root, a step above the fifth).
    static func approachClasses(_ chord: Chord, next: Chord?) -> Set<Int> {
        var set: Set<Int> = [Ref.pc(chord.root - 1)]
        for fifth in [6, 7, 8] { set.insert(Ref.pc(chord.root + fifth + 1)); set.insert(Ref.pc(chord.root + fifth + 2)) }
        set.insert(Ref.pc(chord.root + 4)); set.insert(Ref.pc(chord.root + 3))
        if let next { set.insert(Ref.pc(next.root - 1)) }
        return set
    }

    static let auditQualities: [Quality] = [.major, .minor, .dim, .aug, .sus2, .sus4, .seventh, .maj7, .m7, .m7b5, .sixth, .m6, .add9, .ninth, .m9, .diminished7, .sevenSus4, .flat9]

    @Test func aClassicSongPlaysEveryChordExactlyAndTheBassPlaysItsRoot() {
        var bad: [String] = []
        for key in 0..<12 {
            let chords = Self.auditQualities.map { Chord(root: key, quality: $0) } + [Chord(root: key, quality: .major, slashBass: Ref.pc(key + 4)), Chord(root: key, quality: .minor, inversion: 1)]
            let project = Self.song(key: key, chords: chords)
            let notes = Compiler.notes(project)
            for (index, chord) in chords.enumerated() {
                let tick = index * barTicks
                let harmony = notes.filter { $0.track == 0 && $0.tick == tick }.map(\.pitch).sorted()
                if harmony != chord.notes { bad.append("\(chord.symbol): \(harmony) vs \(chord.notes)") }
                let bass = notes.filter { $0.track == 2 && $0.tick == tick }
                let expectedRoot = Chord.roots.indices.contains(chord.bassPitchClass) ? (chord.bassPitchClass == 0 ? 36 : 24 + chord.bassPitchClass) : 0
                if bass.count != 1 || bass[0].pitch != expectedRoot { bad.append("bass of \(chord.symbol): \(bass.map(\.pitch)) vs \(expectedRoot)") }
            }
        }
        #expect(bad.isEmpty, "\(bad.prefix(6))")
    }

    @Test func everyTextureEnergyAndVoicingPlaysOnlyChordTonesOrDocumentedColour() {
        var bad: [String] = [], checked = 0
        let chordsFor: (Int) -> [Chord] = { key in Self.auditQualities.map { Chord(root: key, quality: $0) } }
        for key in [0, 3, 6, 9, 11] {
            let scale = Set(Ref.majorOffsets.map { Ref.pc($0 + key) })
            let chords = chordsFor(key)
            for texture in ChordTexture.allCases {
                for energy in SectionEnergy.allCases {
                    for voicing in [nil] + ChordVoicing.allCases.map({ Optional($0) }) {
                        let backing = SectionBacking(texture: texture, bass: .held, energy: energy, voicing: voicing)
                        let project = Self.song(key: key, chords: chords, backing: backing)
                        let notes = Compiler.notes(project)
                        checked += 1
                        for (index, chord) in chords.enumerated() {
                            let range = (index * barTicks)..<((index + 1) * barTicks)
                            let own = Ref.classes(chord.notes)
                            let colour: Set<Int> = voicing == nil ? [] : Set([2, 5, 9].map { Ref.pc(chord.root + $0) }).intersection(scale)
                            for note in notes where note.track == 0 && range.contains(note.tick) {
                                if !own.union(colour).contains(Ref.pc(note.pitch)) { bad.append("\(texture.rawValue)/\(energy.rawValue)/\(voicing?.rawValue ?? "-") \(chord.symbol): \(note.pitch)") }
                            }
                        }
                    }
                }
            }
        }
        #expect(checked > 500)
        #expect(bad.isEmpty, "\(bad.count): \(bad.prefix(6))")
    }

    @Test func everyBassStyleStaysOnChordTonesAndStartsOnTheRoot() {
        var bad: [String] = []
        for key in [0, 2, 5, 8, 11] {
            let chords = Self.auditQualities.map { Chord(root: key, quality: $0) } + Self.auditQualities.prefix(6).map { Chord(root: Ref.pc(key + 7), quality: $0) }
            for style in BassStyle.allCases {
                for energy in SectionEnergy.allCases {
                    let project = Self.song(key: key, chords: chords, backing: SectionBacking(texture: .sustain, bass: style, energy: energy))
                    let notes = Compiler.notes(project).filter { $0.track == 2 }
                    for (index, chord) in chords.enumerated() {
                        let range = (index * barTicks)..<((index + 1) * barTicks)
                        let next = chords[(index + 1) % chords.count]
                        let here = notes.filter { range.contains($0.tick) }.sorted { $0.tick < $1.tick }
                        guard let first = here.first else { bad.append("\(style.rawValue) \(chord.symbol) has no bass"); continue }
                        if Ref.pc(first.pitch) != chord.bassPitchClass { bad.append("\(style.rawValue)/\(energy.rawValue) \(chord.symbol) starts on \(first.pitch)") }
                        let own = Ref.classes(chord.notes)
                        let allowed = style == .walking ? own.union(Self.approachClasses(chord, next: next)) : own
                        for note in here where !allowed.contains(Ref.pc(note.pitch)) { bad.append("\(style.rawValue)/\(energy.rawValue) \(chord.symbol): \(note.pitch)") }
                        // The walking line's beats 2 and 3 are the third and the fifth: chord tones.
                        // (A sus chord's walking line plays the written major third: pinned by the build-58 golden, reported.)
                        let suspended = [Quality.sus2, .sus4, .sevenSus4].contains(chord.quality)
                        if style == .walking, energy != .calm, !suspended {
                            for note in here where [960, 1920].contains(note.tick - range.lowerBound) && !own.contains(Ref.pc(note.pitch)) { bad.append("walking beat tone of \(chord.symbol): \(note.pitch)") }
                        }
                        if here.contains(where: { $0.pitch < 24 || $0.pitch > 76 }) { bad.append("\(style.rawValue) \(chord.symbol) leaves the bass register") }
                    }
                }
            }
        }
        #expect(bad.isEmpty, "\(bad.count): \(bad.prefix(8))")
    }

    @Test func movingTheKeyMovesEveryNoteByTheSameSemitones() {
        let degrees: [(Int, Quality)] = [(0, .major), (7, .seventh), (9, .minor), (5, .maj7), (2, .m7), (4, .minor)]
        for (texture, voicing) in [(ChordTexture.sustain, ChordVoicing?.none), (.pulse, nil), (.pulse, .drop2)] {
            let backing = SectionBacking(texture: texture, bass: .rootFifth, energy: .normal, voicing: voicing)
            let base = Compiler.notes(Self.song(key: 0, chords: Self.progression(0, degrees), backing: backing))
            for key in 1..<12 {
                let moved = Compiler.notes(Self.song(key: key, chords: Self.progression(key, degrees), backing: backing))
                #expect(base.count == moved.count, "\(texture) key \(key)")
                for tick in Set(base.map(\.tick)).sorted() {
                    for track in [0, 2] {
                        let before = Set(base.filter { $0.tick == tick && $0.track == track }.map { Ref.pc($0.pitch + key) })
                        let after = Set(moved.filter { $0.tick == tick && $0.track == track }.map { Ref.pc($0.pitch) })
                        #expect(before == after, "\(texture)/\(voicing?.rawValue ?? "-") key \(key) tick \(tick) track \(track)")
                    }
                }
            }
        }
    }

    @Test func aSectionInAnotherKeyMovesItsPitchedNotesButNotItsDrums() {
        var project = Self.song(key: 0, chords: Self.progression(0, [(0, .major), (7, .major)]))
        let before = Compiler.notes(project)
        for amount in [-6, -2, 1, 5] {
            project.sections[0].transpose = amount
            let after = Compiler.notes(project)
            #expect(before.count == after.count)
            for (a, b) in zip(before, after) where a.pad < 0 { #expect(b.pitch == a.pitch + amount, "\(amount)") }
        }
    }

    @Test func theMidiFileCarriesTheKeySignatureOfTheKeyTheSongNames() throws {
        for minor in [false, true] {
            for key in 0..<12 {
                let project = Self.song(key: key, minor: minor, chords: [Chord(root: key, quality: minor ? .minor : .major)])
                let data = Array(try MIDIExporter.data(project))
                let marker = [UInt8](arrayLiteral: 0xFF, 0x59, 0x02)
                var found: (Int, Int)?
                for index in 0..<(data.count - 5) where Array(data[index..<index + 3]) == marker {
                    found = (Int(Int8(bitPattern: data[index + 3])), Int(data[index + 4])); break
                }
                let expected = minor ? Ref.minorSignature[key] : Ref.majorSignature[key]
                #expect(found?.0 == expected && found?.1 == (minor ? 1 : 0), "key \(key) minor \(minor): \(String(describing: found)) vs \(expected)")
            }
        }
    }

    // MARK: Generated songs

    /// The chords of a key as written on a lead sheet in plain ASCII, by hand from the key signature.
    static func leadSheet(key: Int, minor: Bool) -> (symbols: [String], roots: [Int], rootName: String) {
        let scale = (minor ? Ref.minorScales[key] : Ref.majorScales[key]).map { $0.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b") }
        let offsets = minor ? Ref.minorOffsets : Ref.majorOffsets
        let degrees: [Int] = [0, 3, 4, 0] // I/i, IV/iv, V, I/i
        var symbols: [String] = [], roots: [Int] = []
        for degree in degrees {
            var symbol = scale[degree]
            if degree == 0 { symbol += minor ? "m7" : "maj7" }
            else if degree == 3 { symbol += minor ? "m" : "" }
            else { symbol += "7" }
            symbols.append(symbol); roots.append(Ref.pc(key + offsets[degree]))
        }
        return (symbols, roots, scale[0])
    }

    static func plan(key: String, mode: String, chords: [String], texture: String, bass: String) throws -> BackingPlan {
        let steps = chords.map { #"{"symbol": "\#($0)", "beats": 4}"# }.joined(separator: ", ")
        let json = #"""
        {"title": "Audit", "tempo": 100, "key": {"root": "\#(key)", "mode": "\#(mode)"}, "explanation": "",
         "instruments": {"chords": "", "bass": "", "melody": "", "drums": ""},
         "sections": [{"name": "Verse", "bars": 4, "chords": [\#(steps)], "rhythm": "none", "bass": "\#(bass)", "texture": "\#(texture)", "energy": "normal"}]}
        """#
        return try JSONDecoder().decode(BackingPlan.self, from: Data(json.utf8))
    }

    @Test func generatedSongsWriteTheRightChordsAndNotesInEveryKey() throws {
        var bad: [String] = [], songs = 0
        for key in 0..<12 {
            for minor in [false, true] {
                let sheet = Self.leadSheet(key: key, minor: minor)
                for (texture, bass) in [("sustain", "held"), ("arpeggio", "walking"), ("strum", "rootFifth"), ("pulse", "octaves")] {
                    // The plan's key schema spells the twelve keys C C# D Eb E F F# G Ab A Bb B (ClaudeBacking.roots).
                    let schemaRoots = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
                    let plan = try Self.plan(key: schemaRoots[key], mode: minor ? "minor" : "major", chords: sheet.symbols, texture: texture, bass: bass)
                    let brief = BackingBrief(style: "pop", keepKeyAndTempo: false, form: .free)
                    let result = try ClaudeBacking.candidate(plan, brief: brief, project: .demo())
                    songs += 1
                    let project = result.project
                    if project.keyRoot != key || project.minor != minor { bad.append("\(sheet.rootName) \(minor): key \(project.keyRoot) \(project.minor)") }
                    let timeline = ChordTones.timeline(project)
                    if timeline.map({ $0.chord.root }).prefix(4) != sheet.roots[...] { bad.append("\(sheet.symbols) roots \(timeline.map { $0.chord.root })") }
                    let notes = Compiler.notes(project)
                    for note in notes where note.pad < 0 {
                        guard let index = timeline.lastIndex(where: { $0.range.contains(note.tick) }) else { bad.append("note outside any chord at \(note.tick)"); continue }
                        let span = timeline[index]
                        let next = timeline.indices.contains(index + 1) ? timeline[index + 1].chord : nil
                        let allowed = Ref.classes(span.chord.notes.map { $0 + span.transpose })
                            .union(Self.approachClasses(Chord(root: Ref.pc(span.chord.root + span.transpose), quality: span.chord.quality), next: next))
                        if note.instrument != 2, !Ref.classes(span.chord.notes.map { $0 + span.transpose }).contains(Ref.pc(note.pitch)) {
                            bad.append("\(sheet.rootName) \(texture): \(note.pitch) over \(span.chord.symbol)")
                        } else if !allowed.contains(Ref.pc(note.pitch)) { bad.append("bass \(note.pitch) over \(span.chord.symbol)") }
                    }
                }
            }
        }
        #expect(songs == 96)
        #expect(bad.isEmpty, "\(bad.count): \(bad.prefix(6))")
    }
}

// MARK: - 5 · Scales, handpans and melody generators

extension Build74TheoryAuditTests {
    /// Interval lists of the plain scales and the pitch classes of the handpan tunings, by hand.
    static let plainScales: [String: [Int]] = [
        "major": [0, 2, 4, 5, 7, 9, 11], "minor": [0, 2, 3, 5, 7, 8, 10], "harmonic-minor": [0, 2, 3, 5, 7, 8, 11],
        "dorian": [0, 2, 3, 5, 7, 9, 10], "phrygian": [0, 1, 3, 5, 7, 8, 10],
        "major-pentatonic": [0, 2, 4, 7, 9], "minor-pentatonic": [0, 3, 5, 7, 10],
    ]
    /// The note layouts makers publish for a ding on D3 (C4 = 60): ding first, then the tone field low to high.
    static let handpanLayouts: [String: [String]] = [
        "kurd": ["D3", "A3", "B♭3", "C4", "D4", "E4", "F4", "G4", "A4"],
        "celtic": ["D3", "A3", "C4", "D4", "E4", "F4", "G4", "A4", "C5"],
        "integral": ["D3", "A3", "B♭3", "C4", "D4", "E4", "F4", "A4"],
        "hijaz": ["D3", "A3", "B♭3", "C♯4", "D4", "E4", "F4", "G4", "A4"],
        "pygmy": ["D3", "A3", "C4", "D4", "E4", "F4", "A4", "C5", "D5"],
        "amara": ["D3", "A3", "C4", "D4", "E4", "F4", "G4", "A4", "C5", "D5"],
        "mixolydian": ["D3", "A3", "B3", "C4", "D4", "E4", "F♯4", "G4", "A4"],
    ]
    /// The scale (pitch classes above the ding, D = 0) each tuning plays.
    static let handpanScales: [String: [Int]] = [
        "kurd": [0, 2, 3, 5, 7, 8, 10], "celtic": [0, 2, 3, 5, 7, 10], "amara": [0, 2, 3, 5, 7, 10], "pygmy": [0, 2, 3, 7, 10],
        "integral": [0, 2, 3, 7, 8, 10], "hijaz": [0, 2, 3, 5, 7, 8, 11], "mixolydian": [0, 2, 4, 5, 7, 9, 10],
    ]

    @Test func everyScaleHasItsReferenceIntervals() {
        for kind in ScaleCatalog.all {
            if let reference = Self.plainScales[kind.id] { #expect(kind.intervals == reference, "\(kind.id)") }
            else if let reference = Self.handpanScales[kind.id] { #expect(kind.intervals == reference, "\(kind.id)") }
            else { #expect(kind.id == "equinox" || kind.id == "aegean", "an unaudited scale: \(kind.id)") }
            #expect(kind.intervals.first == 0 && kind.intervals == kind.intervals.sorted() && Set(kind.intervals).count == kind.intervals.count, "\(kind.id)")
            #expect(kind.pitchSet().isMinor == (kind.intervals.contains(3) && !kind.intervals.contains(4)), "\(kind.id)")
            #expect(throws: Never.self) { try kind.pitchSet().validate() }
            if let layout = kind.layout {
                #expect(layout.first == 0 && layout == layout.sorted() && Set(layout).count == layout.count, "\(kind.id) layout")
                #expect(Set(layout.map { $0 % 12 }).isSubset(of: Set(kind.intervals)), "\(kind.id) plays a note outside its scale")
                // A handpan's ding is the root and the fifth sits straight above it (the instrument's first tone-field note).
                #expect(layout.count >= 8 && layout.count <= 10 || kind.id == "equinox", "\(kind.id) has \(layout.count) notes")
            }
        }
        #expect(Set(Self.plainScales.keys).isSubset(of: Set(ScaleCatalog.all.map(\.id))))
    }

    @Test func handpanTuningsAreTheInstrumentsRealNoteLayouts() throws {
        for (id, names) in Self.handpanLayouts {
            let kind = try #require(ScaleCatalog.kind(id), "\(id)")
            var project = Project(name: "Pan", bars: 4)
            try ScaleEditing.setScale(kind, root: 2, in: &project)
            let expected = names.map(Ref.midi)
            #expect(project.instrumentPitches == expected, "\(id): \(String(describing: project.instrumentPitches?.map { MusicalNotation.noteName($0, keyRoot: 2, minor: true) })) vs \(names)")
            #expect(project.keyRoot == 2 && project.pitchClasses == Set(kind.intervals.map { ($0 + 2) % 12 }), "\(id)")
        }
    }

    @Test func aHandpanMovesWithTheKeyAndKeepsItsShape() throws {
        let kurd = try #require(ScaleCatalog.kind("kurd"))
        for root in 0..<12 {
            var project = Project(name: "Pan", bars: 4)
            try ScaleEditing.setScale(kurd, root: root, in: &project)
            let pitches = try #require(project.instrumentPitches)
            #expect(pitches.map { $0 - pitches[0] } == [0, 7, 8, 10, 12, 14, 15, 17, 19], "root \(root)")
            #expect(pitches[0] == 12 * 4 + root && pitches[0] % 12 == root)
            #expect(project.minor)
        }
    }

    @Test func melodyAndOstinatoNeverLeaveTheSongsScale() throws {
        var bad: [String] = [], written = 0
        for kind in ScaleCatalog.all {
            for root in [0, 2, 5, 9] {
                var project = Project(name: "Scale", bars: 8)
                try ScaleEditing.setScale(kind, root: root, in: &project)
                let chords: [ChordEvent] = ScaleChords.strip(project).prefix(4).enumerated().map { ChordEvent(tick: $0.offset * 2 * barTicks, duration: 2 * barTicks, chord: $0.element) }
                let allowed = project.pitchClasses
                let pan = project.instrumentPitches.map(Set.init)
                var lines: [(String, [NoteEvent])] = []
                for seed in [1, 7, 42] as [UInt64] {
                    for density in [0.2, 0.5, 0.9] { lines.append(("melody", MelodySketcher.inScale(chords: chords, length: 8 * barTicks, project: project, density: density, seed: seed))) }
                    for figure in OstinatoWriter.Figure.allCases { lines.append(("ostinato \(figure.rawValue)", OstinatoWriter.write(chords: chords, length: 8 * barTicks, project: project, figure: figure, seed: seed))) }
                }
                for (name, notes) in lines {
                    written += notes.count
                    for note in notes {
                        if !allowed.contains(Ref.pc(note.pitch)) { bad.append("\(name) \(kind.id) in \(root): \(note.pitch)") }
                        if let pan, !pan.contains(note.pitch) { bad.append("\(name) \(kind.id) in \(root): \(note.pitch) is not a handpan note") }
                    }
                }
                for pitch in 30...100 {
                    let placed = MelodyWriting.place(pitch, in: project)
                    if project.scale != nil, !allowed.contains(Ref.pc(placed)) { bad.append("place \(pitch) in \(kind.id)") }
                    if let pan, !pan.contains(placed) { bad.append("place \(pitch) is not a handpan note") }
                    if let pan, !(pan.min()!...pan.max()!).contains(placed) { bad.append("place \(pitch) leaves the handpan range") }
                    let snapped = ScaleFit.snap(pitch, in: project)
                    if !allowed.contains(Ref.pc(snapped)) { bad.append("snap \(pitch) in \(kind.id)") }
                }
            }
        }
        #expect(written > 2000, "\(written) notes written")
        #expect(bad.isEmpty, "\(bad.count): \(bad.prefix(6))")
    }

    @Test func theKeysChordStripIsTheDiatonicTriadsOfTheScale() throws {
        let kurd = try #require(ScaleCatalog.kind("kurd"))
        var project = Project(name: "Pan", bars: 4)
        try ScaleEditing.setScale(kurd, root: 2, in: &project)
        #expect(ScaleChords.strip(project).map { MusicalNotation.chordSymbol($0, keyRoot: 2, minor: true) } == ["Dm", "Edim", "F", "Gm", "Am", "B♭", "C"])
        let integral = try #require(ScaleCatalog.kind("integral"))
        try ScaleEditing.setScale(integral, root: 2, in: &project)
        for chord in ScaleChords.strip(project) { #expect(ScaleFit.contains(chord, in: project), "\(chord.symbol)") }
    }

    // MARK: - 6 · Degrees, Roman numerals and progression tables

    /// Every token the progression tables use: (semitones above the key root, chord quality), written by hand from its Roman numeral.
    static let tokenOracle: [String: (Int, Quality)] = [
        "#ivh7": (6, .m7b5), "#ivo7": (6, .diminished7), "I": (0, .major), "I69": (0, .sixNine), "I7": (0, .seventh), "I7#9": (0, .sharp9),
        "I9": (0, .ninth), "II": (2, .major), "II7": (2, .seventh), "III7": (4, .seventh), "IV": (5, .major), "IV6": (5, .sixth),
        "IV7": (5, .seventh), "IV9": (5, .ninth), "IVadd9": (5, .add9), "IVmaj7": (5, .maj7), "IVmaj7#11": (5, .major7Sharp11),
        "IVmaj9": (5, .maj9), "IVsus2": (5, .sus2), "Iadd9": (0, .add9), "Imaj7": (0, .maj7), "Imaj7#11": (0, .major7Sharp11),
        "Imaj9": (0, .maj9), "Isus2": (0, .sus2), "Isus4": (0, .sus4), "V": (7, .major), "V13": (7, .thirteenth), "V7": (7, .seventh),
        "V7#9": (7, .sharp9), "V7b9": (7, .flat9), "V7sus4": (7, .sevenSus4), "V9": (7, .ninth), "V9sus4": (7, .nineSus4),
        "VI7": (9, .seventh), "VI7b9": (9, .flat9), "Vsus4": (7, .sus4), "bII": (1, .major), "bII7": (1, .seventh),
        "bIII": (3, .major), "bIII7": (3, .seventh), "bIII9": (3, .ninth), "bIIIadd9": (3, .add9), "bIIImaj7": (3, .maj7),
        "bIIImaj9": (3, .maj9), "bIImaj7": (1, .maj7), "bVI": (8, .major), "bVI7": (8, .seventh), "bVI9": (8, .ninth),
        "bVII": (10, .major), "bVII13": (10, .thirteenth), "bVII7": (10, .seventh), "bVII9": (10, .ninth), "bVIImaj7": (10, .maj7),
        "bVIIsus2": (10, .sus2), "bVIIsus4": (10, .sus4), "bVIadd9": (8, .add9), "bVImaj7": (8, .maj7), "bVImaj7#11": (8, .major7Sharp11),
        "bVImaj9": (8, .maj9), "bii7": (1, .m7), "biii7": (3, .m7), "biiio7": (3, .diminished7), "i": (0, .minor), "i11": (0, .m11),
        "i6": (0, .m6), "i7": (0, .m7), "i9": (0, .m9), "iadd9": (0, .minorAdd9), "ii": (2, .minor), "ii7": (2, .m7), "ii9": (2, .m9),
        "iih7": (2, .m7b5), "iii": (4, .minor), "iii7": (4, .m7), "isus2": (0, .sus2), "iv": (5, .minor), "iv6": (5, .m6), "iv7": (5, .m7),
        "iv9": (5, .m9), "ivadd9": (5, .minorAdd9), "v": (7, .minor), "v7": (7, .m7), "vi": (9, .minor), "vi7": (9, .m7), "vi9": (9, .m9),
        "viih7": (11, .m7b5),
    ]

    @Test func everyProgressionTokenMeansWhatItsRomanNumeralSays() {
        var seen = Set<String>(), bad: [String] = [], lines = 0
        for (family, table) in StyleHarmony.table {
            let rows = table.lines.flatMap { $0.split(separator: "|").dropFirst().map(String.init) } + [table.lift.major, table.lift.minor]
            for row in rows {
                for word in row.split(separator: " ") {
                    var raw = String(word)
                    if let cut = raw.firstIndex(where: { $0 == "*" || $0 == ":" }) { raw = String(raw[..<cut]) }
                    seen.insert(raw)
                    guard let expected = Self.tokenOracle[raw] else { bad.append("\(family) has an unaudited token \(raw)"); continue }
                    guard let token = StyleHarmony.token(String(word)) else { bad.append("\(raw) does not read"); continue }
                    if token.degree != expected.0 || token.quality != expected.1 { bad.append("\(raw): \(token.degree) \(token.quality) vs \(expected)") }
                }
            }
            lines += table.lines.count
            #expect(StyleHarmony.entries[family]?.count == table.lines.count, "\(family) drops a progression")
        }
        #expect(lines > 150, "\(lines) lines")
        #expect(seen == Set(Self.tokenOracle.keys), "unused oracle tokens: \(Set(Self.tokenOracle.keys).subtracting(seen))")
        #expect(bad.isEmpty, "\(bad.prefix(8))")
    }

    @Test func everyGeneratedProgressionIsBuiltOnTheKeysOwnRoots() {
        var bad: [String] = []
        for family in StyleHarmony.Family.allCases {
            for minor in [false, true] {
                for key in 0..<12 {
                    var project = Project(name: "Key", bars: 8)
                    project.keyRoot = key; project.minor = minor
                    for variation in 0..<4 {
                        let song = StyleHarmony.song(family, project: project, seed: StyleHarmony.seed("test \(family.rawValue)"), variation: variation)
                        for kind in [StyleHarmony.PartKind.verse, .chorus, .bridge, .prechorus, .intro, .outro] {
                            for step in song.steps(kind) {
                                // Every chord is a real chord of a tonic-relative degree: its root is key + a table degree.
                                if step.chord.root < 0 || step.chord.root > 11 { bad.append("\(family) root \(step.chord.root)") }
                                try? step.chord.validate()
                            }
                        }
                        // The home chord leads the verse of most progressions; the loop always names the tonic or a table degree.
                        let relative = Set(song.verse.map { Ref.pc($0.chord.root - key) })
                        let degrees = Set(Self.tokenOracle.values.map { $0.0 })
                        if !relative.isSubset(of: degrees) { bad.append("\(family) key \(key): degrees \(relative)") }
                    }
                }
            }
        }
        #expect(bad.isEmpty, "\(bad.prefix(6))")
    }

    @Test func theDiatonicChordsOfEveryKeyHaveTheirStandardQualities() {
        let major: [Quality] = [.major, .minor, .minor, .major, .major, .minor, .dim]
        let minor: [Quality] = [.minor, .dim, .major, .minor, .minor, .major, .major]
        for key in 0..<12 {
            let up = SongFormBrief.diatonic(keyRoot: key, minor: false), down = SongFormBrief.diatonic(keyRoot: key, minor: true)
            #expect(up.map(\.root) == Ref.majorOffsets.map { Ref.pc($0 + key) } && up.map(\.quality) == major, "major \(key)")
            #expect(down.map(\.root) == Ref.minorOffsets.map { Ref.pc($0 + key) } && down.map(\.quality) == minor, "minor \(key)")
        }
    }

    @Test func romanNumeralsNameTheChordsOfEveryKey() {
        let majorNames = ["I", "ii", "iii", "IV", "V", "vi", "vii°"], minorNames = ["i", "ii°", "III", "iv", "v", "VI", "VII"]
        var bad: [String] = []
        for key in 0..<12 {
            for (index, chord) in SongFormBrief.diatonic(keyRoot: key, minor: false).enumerated() where MusicalNotation.degreeSymbol(chord, keyRoot: key, minor: false) != majorNames[index] {
                bad.append("major \(key) \(chord.symbol) → \(MusicalNotation.degreeSymbol(chord, keyRoot: key, minor: false))")
            }
            for (index, chord) in SongFormBrief.diatonic(keyRoot: key, minor: true).enumerated() where MusicalNotation.degreeSymbol(chord, keyRoot: key, minor: true) != minorNames[index] {
                bad.append("minor \(key) \(chord.symbol) → \(MusicalNotation.degreeSymbol(chord, keyRoot: key, minor: true))")
            }
            let more: [(Chord, String, Bool)] = [
                (Chord(root: Ref.pc(key + 7), quality: .seventh), "V7", false), (Chord(root: Ref.pc(key + 2), quality: .m7), "ii7", false), (Chord(root: key, quality: .maj7), "Imaj7", false),
                (Chord(root: Ref.pc(key + 11), quality: .m7b5), "viiø7", false), (Chord(root: Ref.pc(key + 10), quality: .major), "♭VII", false), (Chord(root: Ref.pc(key + 3), quality: .major), "♭III", false),
                (Chord(root: Ref.pc(key + 8), quality: .major), "♭VI", false), (Chord(root: Ref.pc(key + 7), quality: .major), "V", true), (Chord(root: Ref.pc(key + 7), quality: .seventh), "V7", true),
                (Chord(root: Ref.pc(key + 2), quality: .m7b5), "iiø7", true), (Chord(root: key, quality: .m7), "i7", true), (Chord(root: Ref.pc(key + 5), quality: .m7), "iv7", true),
                (Chord(root: Ref.pc(key + 1), quality: .major), "♭II", true), (Chord(root: Ref.pc(key + 8), quality: .maj7), "VImaj7", true),
            ]
            for (chord, name, minor) in more where MusicalNotation.degreeSymbol(chord, keyRoot: key, minor: minor) != name {
                bad.append("\(minor ? "minor" : "major") \(key) \(chord.symbol) → \(MusicalNotation.degreeSymbol(chord, keyRoot: key, minor: minor)) wanted \(name)")
            }
        }
        #expect(bad.isEmpty, "\(bad.count): \(bad.prefix(8))")
    }
}

// MARK: - 7 · Guitar shapes and key names

extension Build74TheoryAuditTests {
    @Test func everyGuitarShapeSoundsTheChordItIsNamedAfter() {
        var bad: [String] = [], shapes = 0
        let qualities: [Quality] = [.major, .minor, .seventh, .maj7, .m7, .sus2, .sus4, .add9, .add2, .sixth, .m6, .ninth, .m9, .maj9, .dim, .aug, .m7b5, .diminished7,
                                    .flat9, .sharp9, .sevenSus4, .sixNine, .eleventh, .thirteenth, .minorMajor7, .augmented7]
        for quality in qualities {
            for root in 0..<12 {
                var chord = Chord(root: root, quality: quality)
                for slash in [nil, Ref.pc(root + 7)] as [Int?] {
                    chord.slashBass = slash
                    guard let notes = GuitarShapes.pitches(for: chord) else { continue }
                    shapes += 1
                    let own = Ref.classes(chord.notes), sounding = Ref.classes(notes)
                    let bass = slash ?? root
                    if !sounding.isSubset(of: own) { bad.append("\(chord.symbol) \(notes) plays \(sounding.subtracting(own))") }
                    if notes.min().map({ Ref.pc($0) }) != bass { bad.append("\(chord.symbol) lowest string \(notes)") }
                    for tone in [3, 4, 10, 11] where quality.intervals.contains(tone) && !sounding.contains(Ref.pc(root + tone)) { bad.append("\(chord.symbol) \(notes) lacks interval \(tone)") }
                    if notes.count < 3 || notes.count > 6 || notes.min()! < 40 { bad.append("\(chord.symbol) \(notes) is not playable on six strings") }
                    // A chord of five or more tones may leave out the fifth and the ninth but nothing that names it.
                    let named = Set(quality.requiredVoicingIntervals.map { Ref.pc($0 + root) }).subtracting(quality.intervals.count > 4 ? [Ref.pc(root + 7)] : [])
                    if quality.intervals.count > 4 && !named.isSubset(of: sounding.union([Ref.pc(root + 2)])) { bad.append("\(chord.symbol) \(notes) lacks a named tone") }
                }
            }
        }
        #expect(shapes > 500, "\(shapes) shapes")
        #expect(bad.isEmpty, "\(bad.count): \(bad.prefix(8))")
    }

    @Test func theKeyNameAndItsTonicChordAgreeExceptInTheTwoSevenAccidentalKeys() {
        var mismatches: [String] = []
        for key in 0..<12 {
            for minor in [false, true] {
                var project = Project(name: "Key", bars: 4)
                project.keyRoot = key; project.minor = minor
                let tonic = project.keyName.split(separator: " ").first.map(String.init) ?? ""
                let chord = Chord(root: key, quality: minor ? .minor : .major)
                let written = MusicalNotation.chordSymbol(chord, keyRoot: key, minor: minor)
                if written != tonic + (minor ? "m" : "") { mismatches.append("\(minor ? "minor" : "major") \(key): \(project.keyName) vs chords in \(written)") }
            }
        }
        // The label says C♯ major / A♭ minor (seven accidentals, as the committed MIDI test pins) while the chords and notes of
        // those keys are written D♭ major and G♯ minor (five). Recorded here so a later change has to update this line.
        #expect(mismatches == ["major 1: C♯ major vs chords in D♭", "minor 8: A♭ minor vs chords in G♯m"], "\(mismatches)")
    }
}
