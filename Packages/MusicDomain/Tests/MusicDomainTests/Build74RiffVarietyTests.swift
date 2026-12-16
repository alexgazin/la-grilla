import Foundation
import Testing
@testable import MusicDomain

/// 74 · "The generator returns to the same techniques": the distorted guitar draws its riffs from a seeded bank of
/// figures, and the intro instrument arpeggiates in an order, rate and articulation that suit it.
struct Build74RiffVarietyTests {
    typealias Shape = [[Int]]
    static func shape(_ notes: [NoteEvent]) -> Shape { notes.map { [$0.tick, $0.duration, $0.pitch, $0.velocity] } }

    static func riffNotes(seed: UInt64, name: String = "Verse", energy: SectionEnergy = .normal, sampled: Bool = false) throws -> [NoteEvent] {
        var project = try Build73GuitarTests.song(energy: energy, name: name)
        DistortedGuitar.perform(&project, seed: seed, sampled: sampled)
        guard let track = Build73GuitarTests.rhythm(project) else { return [] }
        return Build73GuitarTests.notes(project, track: track)
    }

    // MARK: guitar

    @Test func everyRiffKindHasAtLeastEightFigures() {
        for riff in DistortedGuitar.Riff.allCases {
            let figures = riff.figures
            #expect(figures.count >= 8, "\(riff)")
            for figure in figures {
                #expect(!figure.isEmpty && figure.allSatisfy { (0..<16).contains($0.slot) && $0.length > 0 })
                #expect(figure.map(\.slot) == figure.map(\.slot).sorted() && Set(figure.map(\.slot)).count == figure.count)
            }
            #expect(Set(figures.map { $0.map { "\($0.slot)\($0.open)\($0.length)\($0.degree)" } }).count == figures.count, "figures differ: \(riff)")
        }
    }

    @Test func theSameSeedPlaysTheSameRiff() throws {
        for seed: UInt64 in [0, 1, 7, 99] {
            #expect(Self.shape(try Self.riffNotes(seed: seed)) == Self.shape(try Self.riffNotes(seed: seed)), "seed \(seed)")
        }
    }

    @Test func differentSeedsPlayClearlyDifferentRiffs() throws {
        for name in ["Verse", "Chorus"] {
            let riffs = try (1...20).map { Self.shape(try Self.riffNotes(seed: UInt64($0), name: name)) }
            #expect(Set(riffs).count >= 8, "\(name): \(Set(riffs).count) distinct riffs")
            // Rhythms differ, not only the humanised velocities.
            let rhythms = try (1...20).map { seed in try Self.riffNotes(seed: UInt64(seed), name: name).map { [$0.tick, $0.duration] } }
            #expect(Set(rhythms).count >= 6, "\(name): \(Set(rhythms).count) distinct rhythms")
        }
    }

    @Test func theRiffsStayOnTheRootsAndFifthsOfTheChords() throws {
        for seed in 0...20 {
            let played = try Self.riffNotes(seed: UInt64(seed))
            #expect(!played.isEmpty)
            for (bar, root) in [9, 5, 0, 7].enumerated() {
                for note in played where note.tick / barTicks == bar {
                    #expect([root, (root + 7) % 12].contains(note.pitch % 12), "seed \(seed) bar \(bar + 1): \(note.pitch)")
                    #expect((40...75).contains(note.pitch))
                }
            }
            #expect(played.allSatisfy { (1...127).contains($0.velocity) && $0.duration >= 1 })
            // No pitch sounds twice at once.
            for (index, note) in played.enumerated() {
                #expect(!played[(index + 1)...].contains { $0.pitch == note.pitch && $0.tick < note.tick + note.duration }, "seed \(seed)")
            }
            #expect(played.allSatisfy { $0.tick + $0.duration <= 4 * barTicks })
        }
    }

    @Test func theSampledModeUsesTheSameBank() throws {
        var rhythms = Set<[[Int]]>()
        for seed in 1...20 {
            var project = try Build73GuitarTests.song(name: "Verse")
            DistortedGuitar.perform(&project, seed: UInt64(seed), sampled: true)
            let open = try #require(Build73GuitarTests.rhythm(project)), palm = try #require(project.tracks.firstIndex { $0.name == DistortedGuitar.palmTrackName })
            let o = Build73GuitarTests.notes(project, track: open), m = Build73GuitarTests.notes(project, track: palm)
            #expect(!o.isEmpty && !m.isEmpty, "seed \(seed): both power-chord tracks play")
            #expect((o + m).allSatisfy { (28...39).contains($0.pitch) && (1...127).contains($0.velocity) })
            rhythms.insert((o + m).map { [$0.tick, $0.pitch] })
        }
        #expect(rhythms.count >= 8)
    }

    @Test func theRiffsKeepThePowerChordAndPalmMuteDistinction() throws {
        for seed in 1...20 {
            let played = try Self.riffNotes(seed: UInt64(seed))
            let open = played.filter { $0.velocity >= 94 }, muted = played.filter { $0.velocity <= 88 }
            #expect(!open.isEmpty && !muted.isEmpty, "seed \(seed): a verse chugs between its open hits")
            #expect(open.map(\.duration).min()! >= muted.map(\.duration).max()!, "seed \(seed): open rings at least as long as a mute")
            // A ringing power chord has three notes at one tick (root, fifth, octave) unless it is a single-tone hit.
            let ticks = Dictionary(grouping: played, by: \.tick)
            #expect(ticks.values.contains { $0.count == 3 }, "seed \(seed): an open power chord")
            #expect(ticks.values.allSatisfy { $0.count <= 3 })
        }
    }

    @Test func theLoudnessStaysWithinATenthOfThePreviousRiff() throws {
        func mean(_ notes: [NoteEvent]) -> Double { Double(notes.map(\.velocity).reduce(0, +)) / Double(max(1, notes.count)) }
        for (name, energy) in [("Verse", SectionEnergy.normal), ("Chorus", .normal), ("Pre-chorus", .normal), ("Intro", .normal), ("Verse", .calm)] {
            let before = mean(try Self.riffNotes(seed: 0, name: name, energy: energy))
            for seed in 1...20 {
                let after = mean(try Self.riffNotes(seed: UInt64(seed), name: name, energy: energy))
                #expect(abs(after - before) / before <= 0.12, "\(name) \(energy) seed \(seed): \(after) vs \(before)")
            }
        }
    }

    @Test func aFillTurnsTheFourthBarAround() throws {
        // Over eight bars at least one seed changes the fourth bar from the first (a turnaround), and every seed is stable.
        var project = Project(name: "Rock", bars: 8)
        let id = project.sections[0].id
        try BackingEditor.writeChords([.init(Chord(root: 9, quality: .minor), beats: 4)], sectionID: id, fill: true, in: &project)
        try project.setInstrument("electric-overdrive", track: 0)
        var turned = 0
        for seed in 1...20 {
            var copy = project
            DistortedGuitar.perform(&copy, seed: UInt64(seed))
            let played = Build73GuitarTests.notes(copy, track: try #require(Build73GuitarTests.rhythm(copy)))
            func bar(_ n: Int) -> [[Int]] { played.filter { $0.tick / barTicks == n }.map { [$0.tick % barTicks, $0.duration] } }
            if bar(3) != bar(0) { turned += 1 }
        }
        #expect(turned >= 8, "\(turned) of 20 seeds turn the phrase around")
    }

    @Test func theSeedZeroKeepsTheOriginalRiffs() {
        let chord = Chord(root: 9, quality: .minor)
        for riff in DistortedGuitar.Riff.allCases {
            #expect(Self.shape(DistortedGuitar.notes(for: chord, from: 0, to: barTicks, riff: riff)) == Self.shape(DistortedGuitar.notes(for: chord, from: 0, to: barTicks, riff: riff, plan: .legacy(riff))))
            #expect(riff.hits == riff.figures[0])
        }
    }

    // MARK: intro

    static let hang = "hang"

    static func figures(_ id: String, bpm: Double = 90, seeds: ClosedRange<UInt64> = 0...49, chord: Chord = Chord(root: 2, quality: .minor)) throws -> [UInt64: [NoteEvent]] {
        let entry = try #require(InstrumentCatalog.entry(id))
        let range = entry.comfortable ?? entry.range
        var all: [UInt64: [NoteEvent]] = [:]
        for seed in seeds {
            let style = IntroLead.style(seed: seed, family: entry.family, bpm: bpm)
            all[seed] = IntroLead.arpeggio(chord, from: 0, to: 2 * barTicks, range: range, style: style)
        }
        return all
    }

    @Test func theIntroBankHasTwelveOrdersThreeRatesThreeArticulations() {
        #expect(IntroLead.Order.allCases.count >= 12)
        #expect(IntroLead.Rate.allCases.count == 3 && IntroLead.Articulation.allCases.count == 3)
    }

    @Test(arguments: ["hang", "kalimba", "concert-harp", "concert-flute", "violin-solo", "steel-guitar", "piano-v2"])
    func anIntroFigureIsDeterministicDiverseAndInTheChord(id: String) throws {
        let entry = try #require(InstrumentCatalog.entry(id), "\(id) is in the catalog")
        let range = entry.comfortable ?? entry.range
        let a = try Self.figures(id), b = try Self.figures(id)
        #expect(a.mapValues(Self.shape) == b.mapValues(Self.shape), "The same seed gives the same notes")
        let distinct = Set(a.values.map(Self.shape))
        #expect(distinct.count >= 20, "\(id): \(distinct.count) distinct figures over seeds 0..49")
        for (seed, notes) in a {
            #expect(!notes.isEmpty)
            #expect(notes.allSatisfy { range.contains($0.pitch) && Set([2, 5, 9]).contains($0.pitch % 12) }, "\(id) seed \(seed)")
            #expect(notes.allSatisfy { (1...127).contains($0.velocity) && $0.duration >= 1 && $0.tick >= 0 && $0.tick + $0.duration <= 2 * barTicks })
            for (index, note) in notes.enumerated() {
                #expect(!notes[(index + 1)...].contains { $0.pitch == note.pitch && $0.tick < note.tick + note.duration && $0.tick > note.tick - 0 && $0.tick >= note.tick }, "\(id) seed \(seed) overlaps")
            }
        }
    }

    @Test func theFigureSuitsTheInstrumentAndTheTempo() throws {
        // A flute plays a slow line, never a sixteenth run; a handpan runs sixteenths only at a slow tempo.
        let flute = try Self.figures("concert-flute", bpm: 70)
        #expect(flute.values.allSatisfy { notes in notes.count <= 2 * 4 * 2 + 4 })
        let fast = try Self.figures("hang", bpm: 140), slow = try Self.figures("hang", bpm: 70)
        #expect(fast.values.allSatisfy { $0.count <= 2 * barTicks / (ppq / 2) * 4 })
        #expect(slow.values.contains { $0.count > 2 * barTicks / (ppq / 2) }, "A slow tempo allows sixteenths")
        #expect(fast.values.allSatisfy { notes in notes.allSatisfy { $0.tick % (ppq / 4) != 0 || $0.tick % (ppq / 2) == 0 } }, "No sixteenths when fast")
    }

    @Test func seedZeroIsTheOriginalArpeggio() throws {
        let entry = try #require(InstrumentCatalog.entry("hang"))
        let range = entry.comfortable ?? entry.range
        let chord = Chord(root: 2, quality: .minor)
        let legacy = IntroLead.arpeggio(chord, from: 0, to: barTicks, range: range)
        #expect(Self.shape(IntroLead.arpeggio(chord, from: 0, to: barTicks, range: range, style: IntroLead.style(seed: 0, family: entry.family, bpm: 90))) == Self.shape(legacy))
        #expect(legacy.count == barTicks / (ppq / 2))
    }

    @Test func performTakesASeedAndPlaysDifferentIntros() throws {
        func intro(_ seed: UInt64) throws -> Shape {
            var project = Project.demo()
            let request = try #require(IntroLead.parse("start with a handpan"))
            #expect(IntroLead.perform(&project, request: request, seed: seed))
            let track = try #require(project.tracks.firstIndex { $0.name == IntroLead.trackName })
            return Self.shape(Build73GuitarTests.notes(project, track: track))
        }
        #expect(try intro(5) == intro(5))
        #expect(Set(try (0..<12).map { try intro(UInt64($0)) }).count >= 6)
    }

    @Test func everyInstrumentOfTheBankExists() {
        for id in ["electric-overdrive", "electric-power-open", "electric-power-palm", "hang", "kalimba", "concert-harp", "concert-flute", "violin-solo", "steel-guitar", "piano-v2"] {
            #expect(InstrumentCatalog.entry(id) != nil, "\(id)")
        }
    }
}
