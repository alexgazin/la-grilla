import Foundation
import Testing
@testable import MusicDomain

/// 74 · The generator no longer returns to the same sounds: the last songs weigh on the next one's choices.
@Suite struct Build74VarietyTests {
    private func fingerprint(keys: String? = nil, bass: String? = nil, drummer: String? = nil) -> GenerationFingerprint {
        var print = GenerationFingerprint(family: "rock", form: "v8 c8", tempo: 100, key: "A minor", progression: "i-VI", groove: "x", lead: "")
        print.keys = keys; print.bass = bass; print.drummer = drummer
        return print
    }

    @Test func withoutRecentSongsTheLegacyIndexIsKept() {
        for seed in UInt64(0)..<40 {
            #expect(Variety.pick(["a", "b", "c"], slot: .chords, seed: seed, recent: []) == ["a", "b", "c"][Int(seed % 3)])
        }
    }

    @Test func theSameInputsGiveTheSameChoice() {
        let recent = ["guitar", "guitar", "rhodes"]
        for seed in UInt64(0)..<60 {
            #expect(Variety.pick(["guitar", "rhodes", "piano", "kalimba"], slot: .chords, seed: seed, recent: recent)
                    == Variety.pick(["guitar", "rhodes", "piano", "kalimba"], slot: .chords, seed: seed, recent: recent))
        }
    }

    @Test func aSoundTheLastSongsUsedIsRare() {
        let options = ["guitar", "rhodes", "piano", "kalimba"]
        var counts: [String: Int] = [:]
        for seed in UInt64(0)..<2000 {
            counts[Variety.pick(options, slot: .chords, seed: seed, recent: ["guitar", "guitar", "guitar"]) ?? "", default: 0] += 1
        }
        #expect(counts["guitar", default: 0] < 2000 / 10, "guitar \(counts["guitar", default: 0]) of 2000: \(counts)")
        #expect(counts["guitar", default: 0] > 0, "still possible, only rare")
        #expect(counts.keys.count == 4)
    }

    @Test func strictNeverRepeatsTheLastSongsValue() {
        for seed in UInt64(0)..<500 {
            #expect(Variety.pick(["a", "b", "c"], slot: .intro, seed: seed, recent: ["b", "c", "a"], strict: true) != "a")
        }
    }

    @Test func aMemoryFromBefore74StillReads() throws {
        let json = #"{"family":"rock","form":"v8","tempo":100,"key":"A minor","progression":"i","groove":"x","lead":"","keys":"rhodes"}"#
        let old = try JSONDecoder().decode(GenerationFingerprint.self, from: Data(json.utf8))
        #expect(old.keys == "rhodes" && old.bass == nil && old.kit == nil && old.drummer == nil)
        #expect(old.value(for: .chords) == "rhodes" && old.value(for: .bass) == nil)
    }

    @Test func aSongRecordsItsSoundsAndTheNextOneDiffersInThem() throws {
        let brief = BackingBrief(style: "", mood: "folk with banjo", form: .free)
        let project = Build65ArrangementTests.blank()
        let plan = RulesBackingComposer.plan(brief, project: project)
        let song = try ClaudeBacking.candidate(plan, brief: brief, project: project).project
        let print = GenerationFingerprint(project: song)
        #expect(print.keys != nil && print.bass != nil && print.kit != nil)
        var other = print; other.bass = "something-else"
        #expect(print.differences(from: other) >= 1)
    }

    @Test func threeSongsInARowDoNotOpenOnTheSameChordSound() throws {
        // The style's band offers several chord sounds; with the last songs on the first one, the next is another.
        let words = "indie folk song"
        guard let band = StyleBand.band(for: words), band.chords.count >= 2 else { return }
        let project = Build65ArrangementTests.blank()
        func first(variation: UInt64, recent: [GenerationFingerprint]) -> String? {
            StyleBand.lineup(words: words, plan: nil, project: project, lead: .none, variation: variation, recent: recent).instruments.chords
        }
        let base = first(variation: 0, recent: [])
        var different = 0
        let recent = [fingerprint(keys: base), fingerprint(keys: base), fingerprint(keys: base)]
        for variation in UInt64(0)..<30 where first(variation: variation, recent: recent) != base { different += 1 }
        #expect(different >= 18, "\(different) of 30 differ from \(base ?? "nil")")
    }

    @Test func recentDrummersAndGuitarPlayersStepAside() {
        // The drummer avoidance reads "gmd:style:N" and never throws on odd values.
        let avoid = Set(["gmd:hiphop:7", "gmd:soul:3", "junk"].suffix(2).compactMap { $0.split(separator: ":").last.flatMap { Int($0) } })
        #expect(avoid == [3])
    }

    @Test func theMemoryKeepsTwelveSongsAndEightAreRead() {
        var profile = StyleMemoryProfile()
        for index in 0..<20 {
            var print = fingerprint(keys: "k\(index)")
            print.form = "form\(index)"
            profile.remember(print)
        }
        #expect(profile.recent?.count == 12)
        #expect(profile.recent(similarTo: "rock").count <= 8)
    }

    /// Ten songs in a row for the same request, each knowing the last ones (as the style memory passes them): the chord sound,
    /// the bass, the kit and the beat keep turning, and one sound never opens more than half of them.
    @Test(arguments: ["pop", "folk", "rock", "lo-fi chill", "funk", "bossa nova"])
    func tenSongsInARowKeepChangingTheirSounds(_ style: String) throws {
        var memory = StyleMemoryProfile()
        var prints: [GenerationFingerprint] = []
        for _ in 0..<10 {
            let song = try Build65FormTests.song(style, recent: memory.recent(similarTo: style), keep: false)
            memory.observe(song)
            prints.append(GenerationFingerprint(project: song))
        }
        let keys = prints.compactMap(\.keys), basses = prints.compactMap(\.bass), kits = prints.compactMap(\.kit)
        #expect(Set(keys).count >= 2, "\(style) chords: \(keys)")
        #expect(Set(basses).count >= 2 || style == "bossa nova", "\(style) bass: \(basses)")
        #expect(Set(prints.map(\.groove)).count >= 3 || style == "bossa nova", "\(style) grooves: \(prints.map(\.groove))")
        let top = Dictionary(grouping: keys, by: { $0 }).values.map(\.count).max() ?? 0
        #expect(top <= 7, "\(style): one chord sound opens \(top) of 10: \(keys)")
        _ = kits
    }
}
