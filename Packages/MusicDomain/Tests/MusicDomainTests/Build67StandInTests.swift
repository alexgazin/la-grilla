import Foundation
import Testing
@testable import MusicDomain

/// 67 · The rapcore Claude wrote picked the pick bass, which ships only in a pack: without the pack it
/// played its synth fallback (the "Dendy" sound). A recorded bass plays it until the pack is there.
/// And a chillout chorus Claude gave a drum'n'bass beat kept it against its half-time feel.
@Suite struct Build67StandInTests {
    static func plan(bass: String, rhythm: String = "live-rock-2", feel: String? = nil) throws -> BackingPlan {
        let profile = feel.map { #", "styleProfile": {"density": "sparse", "family": "", "feel": "\#($0)", "harmonicRhythm": "slow", "kit": "lofi", "space": "hall", "substitutions": [], "voices": []}"# } ?? ""
        let json = #"""
        {"title": "Test", "tempo": 95, "key": {"root": "D", "mode": "minor"}, "explanation": "",
         "instruments": {"bass": "\#(bass)", "chords": "electric-overdrive", "drums": "kit-rock"},
         "sections": [
           {"name": "Verse", "bars": 4, "chords": [{"symbol": "Dm", "beats": 8}, {"symbol": "Bb", "beats": 8}], "rhythm": "\#(rhythm)", "bass": "rootFifth", "texture": "stabs", "energy": "normal"},
           {"name": "Chorus", "bars": 4, "chords": [{"symbol": "F", "beats": 8}, {"symbol": "C", "beats": 8}], "rhythm": "\#(rhythm)", "bass": "rootFifth", "texture": "stabs", "energy": "dense"}
         ]\#(profile)}
        """#
        return try JSONDecoder().decode(BackingPlan.self, from: Data(json.utf8))
    }

    static func bassSound(_ project: Project) -> String? { project.tracks.first { $0.role == .bass }?.studioSound }

    @Test func aPackOnlyInstrumentHasARecordedStandIn() throws {
        let pick = try #require(InstrumentCatalog.entry("bass-pick"))
        #expect(pick.isPackOnly)
        let standIn = try #require(InstrumentCatalog.current.standIn(for: pick))
        #expect(standIn.family == pick.family && standIn.core != nil, "\(standIn.id)")
        for entry in InstrumentCatalog.current.all where entry.isPackOnly && !entry.isKit {
            if let other = InstrumentCatalog.current.standIn(for: entry) {
                #expect(other.core != nil && other.family == entry.family, "\(entry.id) → \(other.id)")
            }
        }
    }

    @Test func claudesPickBassPlaysRecordedWithoutItsPack() throws {
        let brief = BackingBrief(style: "рэпкор с тяжёлыми гитарами", keepKeyAndTempo: false, form: .free)
        let result = try ClaudeBacking.candidate(try Self.plan(bass: "bass-pick"), brief: brief, project: .demo())
        let sound = try #require(Self.bassSound(result.project))
        #expect(sound != "bass-pick" && InstrumentCatalog.entry(sound)?.core != nil, "\(sound)")
        #expect(result.instruments.allSatisfy { $0.id != "bass-pick" })
        #expect(result.project.tracks.allSatisfy { $0.studioSound != "bass-pick" }, "The bass line track plays the stand-in too")
        #expect(result.repairs.contains { $0.contains("Pick bass") })
    }

    @Test func withItsPackThePickBassStays() throws {
        var brief = BackingBrief(style: "рэпкор с тяжёлыми гитарами", keepKeyAndTempo: false, form: .free)
        brief.installedPacks = [try #require(InstrumentCatalog.entry("bass-pick")?.full?.packID)]
        let result = try ClaudeBacking.candidate(try Self.plan(bass: "bass-pick"), brief: brief, project: .demo())
        #expect(Self.bassSound(result.project) == "bass-pick")
    }

    @Test func aSongThatAlreadyPlaysThePickBassKeepsIt() throws {
        var project = Project.demo()
        let index = try #require(project.tracks.firstIndex { $0.role == .bass })
        project.tracks[index].studioSound = "bass-pick"
        let result = try ClaudeBacking.candidate(try Self.plan(bass: "bass-pick"), brief: BackingBrief(style: "rock", keepKeyAndTempo: false, form: .free), project: project)
        #expect(Self.bassSound(result.project) == "bass-pick", "The musician's own choice is not swapped")
    }

    @Test func aHalfTimeChilloutNeverKeepsADrumAndBassBeat() throws {
        var notes: [String] = []
        let style = try #require(MusicStyleProfile.resolve(words: "космический чиллаут с лёгким битом",
                                                           plan: try Self.plan(bass: "bass-flatwound", rhythm: "dnb-liquid", feel: "halfTime").styleProfile, repairs: &notes))
        let dnb = try #require(BeatPreset.preset("dnb-liquid"))
        #expect(!style.fits(dnb))
        let better = try #require(style.rhythm(bpm: 86, like: dnb))
        #expect(![BeatPreset.Genre.dnb, .rock, .funk].contains(better.genre), "\(better.id)")
    }

    @Test func londonJazzNeverClimaxesOnDrumAndBass() {
        for words in ["лондонский джаз, духовые, ханг", "London jazz, broken beat"] {
            var notes: [String] = []
            let style = MusicStyleProfile.resolve(words: words, plan: nil, repairs: &notes)
            if let style, style.subFamily == .londonJazz { #expect(!style.curatedBeats.contains("dnb-liquid"), "\(words)") }
        }
    }

    @Test func powerChordsAreUnderstood() throws {
        for symbol in ["E5", "D5", "F#5", "Bb5/D", "Epower"] {
            let chord = try Chord.parse(symbol)
            #expect(chord.effectiveIntervals == [0, 7, 12], "\(symbol)")
        }
        #expect(try Chord.parse("E5").symbol == "E5")
        #expect(try Chord.parse(Chord.parse("A5").symbol) == Chord.parse("A5"), "The symbol reads back")
    }

    @Test func aMetalSongsDIGuitarStandsInWithDistortion() throws {
        let json = #"""
        {"title": "Metal", "tempo": 168, "key": {"root": "E", "mode": "minor"}, "explanation": "",
         "instruments": {"chords": "electric-di", "drums": "kit-rock"},
         "sections": [{"name": "Verse", "bars": 4, "chords": [{"symbol": "E5", "beats": 8}, {"symbol": "F5", "beats": 8}], "rhythm": "rock-punk", "bass": "rootFifth", "texture": "stabs", "energy": "dense", "strumHand": "tight"}]}
        """#
        let plan = try JSONDecoder().decode(BackingPlan.self, from: Data(json.utf8))
        let result = try ClaudeBacking.candidate(plan, brief: BackingBrief(style: "металл, тяжёлый и быстрый", keepKeyAndTempo: false, form: .free), project: .demo())
        let chords = try #require(result.project.tracks.first { $0.role == .harmony }?.studioSound)
        #expect(InstrumentCatalog.entry(chords)?.tags.contains("distortion") == true, "\(chords)")
        #expect(!result.repairs.contains { $0.contains("not understood") }, "\(result.repairs)")
        #expect(!result.repairs.contains { $0.contains("strumming hand") }, "No note for a hand the texture does not use")
    }

    @Test func aDillaSongKeepsItsDustyBoomBap() throws {
        var notes: [String] = []
        let style = try #require(MusicStyleProfile.resolve(words: "бит в духе J Dilla и MF Doom", plan: nil, repairs: &notes))
        #expect(style.fits(try #require(BeatPreset.preset("boombap-dusty"))))
    }

    @Test func theChosenInstrumentComesBackOnceItsPackPlays() throws {
        let brief = BackingBrief(style: "рэпкор с тяжёлыми гитарами", keepKeyAndTempo: false, form: .free)
        let result = try ClaudeBacking.candidate(try Self.plan(bass: "bass-pick"), brief: brief, project: .demo())
        let pack = try #require(InstrumentCatalog.entry("bass-pick")?.full?.packID)
        #expect(result.upgrades.contains { $0.wanted == "bass-pick" && $0.packID == pack })
        var song = result.project
        #expect(PackUpgrade.apply(result.upgrades, playing: [], to: &song).isEmpty, "Nothing changes before the pack plays")
        #expect(PackUpgrade.apply(result.upgrades, playing: [pack], to: &song).count >= 1)
        #expect(Self.bassSound(song) == "bass-pick")

        var edited = result.project
        let index = try #require(edited.tracks.firstIndex { $0.role == .bass })
        edited.tracks[index].studioSound = "bass-flatwound"
        _ = PackUpgrade.apply(result.upgrades, playing: [pack], to: &edited)
        #expect(Self.bassSound(edited) == "bass-flatwound", "The musician's own change stays")
        try song.validate()
    }

    @Test func aCopiedSongUpgradesByItsStandIn() throws {
        let result = try ClaudeBacking.candidate(try Self.plan(bass: "bass-pick"), brief: BackingBrief(style: "rock", keepKeyAndTempo: false, form: .free), project: .demo())
        var copy = result.project
        for index in copy.tracks.indices { copy.tracks[index].id = UUID() }
        let pack = try #require(InstrumentCatalog.entry("bass-pick")?.full?.packID)
        _ = PackUpgrade.apply(result.upgrades, playing: [pack], to: &copy)
        #expect(Self.bassSound(copy) == "bass-pick")
    }
}
