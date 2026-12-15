import Foundation
import Testing
@testable import MusicDomain

/// 73 · A distorted guitar plays power chords and palm-muted chugs on a track of its own, in the sound of the chord
/// track; the chord track rests where it plays; the clean comping of GuitarSet no longer plays through an overdrive.
struct Build73GuitarTests {
    static let progression: [BackingEditor.ChordSlot] = [
        .init(Chord(root: 9, quality: .minor), beats: 4), .init(Chord(root: 5, quality: .major), beats: 4),
        .init(Chord(root: 0, quality: .major), beats: 4), .init(Chord(root: 7, quality: .major), beats: 4),
    ]

    static func song(_ sound: String? = "electric-overdrive", energy: SectionEnergy? = nil, name: String? = nil) throws -> Project {
        var project = Project(name: "Rock", bars: 4)
        let id = project.sections[0].id
        try BackingEditor.writeChords(progression, sectionID: id, fill: true, in: &project)
        if let sound { try project.setInstrument(sound, track: 0) }
        if let energy { try BackingEditor.update([id], in: &project) { $0.energy = energy } }
        if let name { project.sections[0].name = name }
        return project
    }

    static func rhythm(_ project: Project) -> Int? { project.tracks.firstIndex { $0.name == GuitarPhrases.trackName } }

    static func notes(_ project: Project, track: Int) -> [NoteEvent] {
        let ids = Set(project.tracks[track].clips.map(\.patternID))
        var all: [NoteEvent] = []
        for pattern in project.patterns where ids.contains(pattern.id) { all += pattern.notes ?? [] }
        return all.sorted { (a: NoteEvent, b: NoteEvent) -> Bool in
            if a.tick != b.tick { return a.tick < b.tick }
            return a.pitch < b.pitch
        }
    }

    @Test func onlyADistortedGuitarIsPlayed() throws {
        #expect(DistortedGuitar.plays(try Self.song()))
        for sound in [nil, "steel-guitar", "piano-v2", "electric-clean", "hang"] as [String?] {
            var project = try Self.song(sound)
            let before = project
            #expect(!DistortedGuitar.plays(project), "\(sound ?? "classic")")
            #expect(DistortedGuitar.perform(&project).isEmpty)
            #expect(project == before)
        }
    }

    @Test func theRiffIsPowerChordsLowOnTheNeck() throws {
        var project = try Self.song()
        let written = DistortedGuitar.perform(&project)
        #expect(written == [project.sections[0].id])
        let track = try #require(Self.rhythm(project))
        let played = Self.notes(project, track: track)
        #expect(!played.isEmpty)
        #expect(played.allSatisfy { (40...64).contains($0.pitch) }, "E2 up to the octave above D#3: \(played.map(\.pitch))")
        // Every hit is the root and the fifth, with the octave when it rings: never a third or a seventh.
        let groups = Dictionary(grouping: played, by: \.tick)
        for (tick, hit) in groups {
            let low = hit.map(\.pitch).min()!
            let classes = Set(hit.map { ($0.pitch - low) % 12 })
            #expect(classes.isSubset(of: [0, 7]), "Tick \(tick): \(hit.map(\.pitch))")
            #expect(hit.count == 2 || hit.count == 3)
        }
    }

    @Test func theRootsFollowTheChords() throws {
        var project = try Self.song()
        DistortedGuitar.perform(&project)
        let played = Self.notes(project, track: try #require(Self.rhythm(project)))
        for (bar, root) in [9, 5, 0, 7].enumerated() {
            let inBar = played.filter { $0.tick / barTicks == bar }
            let lows = Set(inBar.map(\.pitch).filter { $0 < 52 }.map { $0 % 12 })
            #expect(lows.contains(root), "Bar \(bar + 1) plays the chord's root: \(lows)")
        }
    }

    @Test func theChordTrackRestsAndTheGuitarKeepsItsSound() throws {
        var project = try Self.song()
        let harmony = project.tracks[0].id
        DistortedGuitar.perform(&project)
        let track = try #require(Self.rhythm(project))
        #expect(project.tracks[track].studioSound == "electric-overdrive" && project.tracks[track].role == .melody)
        #expect(project.sections[0].backing?.restingTracks?.contains(harmony) == true)
        #expect(Compiler.notes(project).filter { $0.track == 0 }.isEmpty, "The chord track plays nothing where the guitar does")
        #expect(!Compiler.notes(project).filter { $0.track == track }.isEmpty)
    }

    @Test func mutedChugsAreShortAndOpenChordsRing() throws {
        var project = try Self.song(energy: .normal, name: "Verse")
        DistortedGuitar.perform(&project)
        let played = Self.notes(project, track: try #require(Self.rhythm(project)))
        let open = played.filter { $0.velocity >= 100 }, muted = played.filter { $0.velocity < 90 }
        #expect(!open.isEmpty && !muted.isEmpty, "A verse chugs between its open hits")
        #expect(open.map(\.duration).min()! > muted.map(\.duration).max()!, "Open hits ring longer than the muted ones")
        #expect(muted.allSatisfy { $0.duration < barTicks / 8 })
    }

    @Test func theEnergyAndThePartChooseTheRiff() {
        #expect(DistortedGuitar.riff(kind: .verse, energy: .normal) == .chug)
        #expect(DistortedGuitar.riff(kind: .chorus, energy: .normal) == .drive)
        #expect(DistortedGuitar.riff(kind: .verse, energy: .dense) == .drive)
        #expect(DistortedGuitar.riff(kind: .prechorus, energy: .normal) == .lift)
        #expect(DistortedGuitar.riff(kind: .intro, energy: .normal) == .sustain)
        #expect(DistortedGuitar.riff(kind: .chorus, energy: .calm) == .sustain)
        #expect(DistortedGuitar.Riff.chug.hits.count > DistortedGuitar.Riff.drive.hits.count)
        #expect(DistortedGuitar.Riff.drive.hits.count > DistortedGuitar.Riff.sustain.hits.count)
    }

    @Test func aChordThatChangesMidBarRingsInAtOnce() {
        let notes = DistortedGuitar.notes(for: Chord(root: 7, quality: .major), from: 2 * 960, to: 3840, riff: .chug)
        #expect(notes.first?.tick == 2 * 960, "The first hit lands on the chord change")
        #expect(notes.filter { $0.tick == 2 * 960 }.count == 3, "and it is an open power chord")
        #expect(notes.allSatisfy { $0.tick >= 2 * 960 && $0.tick + $0.duration <= 3840 })
    }

    @Test func theSameSongPlaysTheSameRiffAndEditorsKeepWorking() throws {
        var a = try Self.song(), b = try Self.song()
        b.id = a.id
        DistortedGuitar.perform(&a); DistortedGuitar.perform(&b)
        let first = Self.notes(a, track: try #require(Self.rhythm(a))), second = Self.notes(b, track: try #require(Self.rhythm(b)))
        func shape(_ notes: [NoteEvent]) -> [[Int]] { notes.map { [$0.tick, $0.duration, $0.pitch, $0.velocity] } }
        #expect(shape(first) == shape(second))
        try a.validate()
        // A second pass writes over its own track, it does not add another.
        DistortedGuitar.perform(&a)
        #expect(a.tracks.filter { $0.name == GuitarPhrases.trackName }.count == 1)
    }

    @Test func theCleanCompingNoLongerPlaysThroughAnOverdrive() throws {
        var project = try Self.song()
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.texture = .strum }
        #expect(GuitarPhrases.perform(&project, style: "rock band", seed: 1).isEmpty, "GuitarSet leaves the overdrive to the power-chord player")
        var clean = try Self.song("electric-clean")
        try BackingEditor.update([clean.sections[0].id], in: &clean) { $0.texture = .strum }
        // The clean guitar still gets a real comping where the library has cells for the style.
        _ = GuitarPhrases.perform(&clean, style: "rock band", seed: 1)
    }

    @Test func aLockedChordTrackKeepsItsNotes() throws {
        var project = try Self.song()
        project.tracks[0].locked = true
        let before = project
        #expect(DistortedGuitar.perform(&project).isEmpty)
        #expect(project == before)
    }
    @Test(arguments: [
        "in the spirit of Kasabian and Limp Bizkit", "Linkin Park style, heavy", "Static-X industrial", "alternative rock with big riffs",
        "в духе Linkin Park и Limp Bizkit", "альтернативный рок", "тяжёлый рок", "Korn and Slipknot", "System of a Down", "Rage Against the Machine",
        "like the Scorpions", "в стиле Скорпионс", "AC/DC riffs", "Metallica", "Nirvana", "Guns N' Roses", "Deep Purple", "Rammstein",
    ])
    func rockBandsNamedByArtistPlayADistortedGuitar(_ words: String) throws {
        let band = try #require(StyleBand.band(for: words), "\(words)")
        #expect(band.chords.contains { if case .instrument("electric-overdrive") = $0 { true } else { false } }, "\(words)")
        #expect(band.kit == "kit-rock" && band.beat)
    }

    @Test func softStylesAreNotTakenForAnOverdrive() {
        for words in ["ambient handpan meditation", "lo-fi chill", "jazz trio", "folk with acoustic guitar", "bossa nova"] {
            let band = StyleBand.band(for: words)
            #expect(band?.chords.contains { if case .instrument("electric-overdrive") = $0 { true } else { false } } != true, "\(words)")
        }
    }
    @Test func withItsPackTheOverdrivenGuitarStaysAndPlaysPowerChords() throws {
        var brief = BackingBrief(style: "rock", keepKeyAndTempo: false, form: .free)
        brief.installedPacks = [try #require(InstrumentCatalog.entry("electric-overdrive")?.full?.packID)]
        let result = try ClaudeBacking.candidate(try Build67StandInTests.plan(bass: "bass-finger"), brief: brief, project: .demo())
        #expect(result.project.tracks.first { $0.role == .harmony }?.studioSound == "electric-overdrive")
        let rhythm = try #require(Self.rhythm(result.project), "The riff plays on its own track")
        for section in result.project.sections {
            let played = Build68GuitarPhrasesTests.notes(result.project, track: rhythm, section: section)
            #expect(!played.isEmpty, "\(section.name)")
            for (tick, hit) in Dictionary(grouping: played, by: \.tick) {
                let low = hit.map(\.pitch).min() ?? 0
                #expect(Set(hit.map { ($0.pitch - low) % 12 }).isSubset(of: [0, 7]), "\(section.name) tick \(tick): \(hit.map(\.pitch))")
            }
        }
    }

    /// The overdriven guitar ships in the app (its core), so no pack is needed to hear it: it is never swapped for a
    /// recorded stand-in, whatever the audio engine is doing when the song is written.
    @Test func theOverdrivenGuitarNeverNeedsAStandIn() throws {
        let entry = try #require(InstrumentCatalog.entry("electric-overdrive"))
        #expect(!entry.isPackOnly && entry.core != nil)
        let brief = BackingBrief(style: "rock", keepKeyAndTempo: false, form: .free)
        let result = try ClaudeBacking.candidate(try Build67StandInTests.plan(bass: "bass-finger"), brief: brief, project: .demo())
        #expect(result.project.tracks.first { $0.role == .harmony }?.studioSound == "electric-overdrive")
        #expect(result.upgrades.allSatisfy { $0.wanted != "electric-overdrive" })
    }
    // MARK: The power-chord recordings (Carbonthief, CC0)

    @Test func theRecordingsAreCatalogInstrumentsOfTheirOwnPack() throws {
        let open = try #require(InstrumentCatalog.entry(DistortedGuitar.powerOpen))
        let palm = try #require(InstrumentCatalog.entry(DistortedGuitar.powerPalm))
        #expect(open.isPackOnly && palm.isPackOnly, "They come with their pack")
        #expect(open.full?.packID == "power-guitar-full" && palm.full?.packID == "power-guitar-full")
        #expect(open.range.contains(28) && open.range.contains(43) && palm.range.contains(39))
        #expect(open.source.license == "CC0-1.0" && open.source.collection == "carbonthief-7string")
        #expect(!open.claudeVisible && !palm.claudeVisible, "Claude does not pick them: the riff player does")
        #expect(DistortedGuitar.sampledPowerChords(installed: ["power-guitar-full"]))
        #expect(!DistortedGuitar.sampledPowerChords(installed: []) && !DistortedGuitar.sampledPowerChords(installed: ["electric-guitars-full"]))
    }

    @Test func withTheRecordingsEachHitIsOneNoteAndMutedHitsHaveATrackOfTheirOwn() throws {
        var project = try Self.song(energy: .normal, name: "Verse")
        let written = DistortedGuitar.perform(&project, sampled: true)
        #expect(written == [project.sections[0].id])
        let open = try #require(Self.rhythm(project))
        let palm = try #require(project.tracks.firstIndex { $0.name == DistortedGuitar.palmTrackName })
        #expect(project.tracks[open].studioSound == DistortedGuitar.powerOpen && project.tracks[palm].studioSound == DistortedGuitar.powerPalm)
        let section = project.sections[0]
        let opens = Build68GuitarPhrasesTests.notes(project, track: open, section: section)
        let mutes = Build68GuitarPhrasesTests.notes(project, track: palm, section: section)
        #expect(!opens.isEmpty && !mutes.isEmpty, "A verse chugs between its open hits")
        #expect((opens + mutes).allSatisfy { (28...39).contains($0.pitch) }, "Roots in the recordings' range: \((opens + mutes).map(\.pitch))")
        #expect(Dictionary(grouping: opens, by: \.tick).values.allSatisfy { $0.count == 1 }, "One note plays the whole chord")
        #expect(opens.map(\.tick).allSatisfy { tick in !mutes.contains { $0.tick == tick } }, "A hit is either open or muted")
        // The roots follow the chords A minor, F, C, G.
        for (bar, root) in [9, 5, 0, 7].enumerated() {
            let inBar = (opens + mutes).filter { $0.tick / barTicks == bar }
            #expect(inBar.allSatisfy { $0.pitch % 12 == root }, "Bar \(bar + 1): \(inBar.map(\.pitch))")
        }
        #expect(project.sections[0].backing?.restingTracks?.contains(project.tracks[0].id) == true)
        try project.validate()
    }

    @Test func aSongWithRoomForOnlyOneMoreTrackIsLeftAlone() throws {
        var project = try Self.song()
        while project.tracks.count < 7 { project.tracks.append(Track(role: .melody)) }
        let before = project
        #expect(DistortedGuitar.perform(&project, sampled: true).isEmpty)
        #expect(project == before)
    }

    @Test func claudeBackingUsesTheRecordingsOnlyWhenThePackIsInstalled() throws {
        var brief = BackingBrief(style: "rock", keepKeyAndTempo: false, form: .free)
        let without = try ClaudeBacking.candidate(try Build67StandInTests.plan(bass: "bass-finger"), brief: brief, project: .demo())
        #expect(without.project.tracks.allSatisfy { $0.studioSound != DistortedGuitar.powerOpen }, "Three-note power chords on the overdrive")
        brief.installedPacks = ["power-guitar-full"]
        let with = try ClaudeBacking.candidate(try Build67StandInTests.plan(bass: "bass-finger"), brief: brief, project: .demo())
        #expect(with.project.tracks.contains { $0.studioSound == DistortedGuitar.powerOpen })
        #expect(with.project.tracks.contains { $0.studioSound == DistortedGuitar.powerPalm })
        #expect(with.project.tracks.first { $0.role == .harmony }?.studioSound == "electric-overdrive", "The chord track keeps the overdrive and rests")
        #expect(with.upgrades.isEmpty || with.upgrades.allSatisfy { $0.wanted != DistortedGuitar.powerOpen })
    }
    @Test(arguments: ["rock anthem with big guitars", "рок с мощными гитарами", "punk with guitars and drums", "hard rock, loud guitars"])
    func aBareGuitarInARockRequestIsTheStylesElectricGuitar(_ words: String) throws {
        let run = try WholeSongPipeline.run(WholeSongBrief(text: words, language: .english), mode: .rules, defaults: SoundDefaults())
        let project = try #require(run.draft).project
        let chords = project.tracks.first { $0.role == .harmony }?.studioSound
        let guitars = project.tracks.compactMap(\.studioSound).filter { InstrumentCatalog.entry($0)?.family == .guitar }
        #expect(guitars.contains("electric-overdrive") && chords != "steel-guitar", "\(words): chords \(chords ?? "-"), guitars \(guitars)")
    }

    @Test(arguments: ["acoustic guitar rock", "rock with a nylon guitar", "folk with guitars", "рок с акустической гитарой", "flamenco guitar"])
    func aWordThatSaysWhichGuitarKeepsIt(_ words: String) {
        #expect(StyleBand.namesAcousticGuitar(words), "\(words)")
        #expect(!StyleBand.namesAcousticGuitar("rock anthem with big guitars") && !StyleBand.namesAcousticGuitar("тяжёлый рок с дисторшном"))
    }
}
