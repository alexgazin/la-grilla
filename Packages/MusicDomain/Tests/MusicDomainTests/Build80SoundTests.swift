import Foundation
import Testing
@testable import MusicDomain

/// 80 · The musician's report on sounds: a plastic distortion, console-like drums in acoustic songs, no tabla, no guitar-body
/// percussion, no low-tuned riffs. Recordings: `scripts/instruments/derive.py`.
@Suite struct Build80SoundTests {
    static func song(_ style: String, mood: String = "", tempo: Int? = nil, rhythm: String? = nil) throws -> Project {
        var brief = BackingBrief(style: style, form: .free); brief.mood = mood
        var plan = RulesBackingComposer.plan(brief, project: .demo())
        if let tempo { plan.tempo = tempo }
        if let rhythm { for i in plan.sections.indices { plan.sections[i].rhythm = rhythm } }
        return try DrumPhrases.$current.withValue(try phrases()) { try ClaudeBacking.candidate(plan, brief: brief, project: .demo()).project }
    }
    static func phrases() throws -> DrumPhrases {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try DrumPhrases.decode(Data(contentsOf: root.appendingPathComponent("Resources/Phrases/drums.json")))
    }
    static func drums(_ project: Project) -> [Pattern] {
        let used = Set(project.tracks.filter { $0.role == .drums }.flatMap(\.clips).map(\.patternID))
        return project.patterns.filter { used.contains($0.id) && !$0.drums.isEmpty }
    }

    // MARK: Drums

    @Test(arguments: ["acoustic handpan", "handpan ambient with a soft beat", "acoustic song with a beat"])
    func anAcousticSongIsPlayedByADrummer(_ style: String) throws {
        let project = try Self.song(style, tempo: 90)
        let patterns = Self.drums(project)
        #expect(!patterns.isEmpty && patterns.allSatisfy { $0.template?.hasPrefix(DrumPhrases.templatePrefix) == true }, "\(patterns.map { $0.template ?? "-" })")
        let velocities = Set(patterns.flatMap(\.drums).map(\.velocity)), offGrid = patterns.flatMap(\.drums).filter { $0.tick % 240 != 0 }.count
        #expect(velocities.count > 15 && offGrid > 20, "as played: \(velocities.count) velocities, \(offGrid) hits off the grid")
    }

    @Test func anAcousticSongIsPlayedCalmerThanASoulSong() throws {
        func density(_ calm: Bool) throws -> Double {
            var plan = DrumPhrases.Plan(index: 0, styles: ["soul", "pop", "country"], role: .chorus); plan.drummer = 7; plan.calm = calm
            let all = try Self.phrases()
            return Double(all.beat(plan: &plan, length: 8 * barTicks, bpm: 95, energy: .normal, avoid: [], avoidTakes: [], dice: FeelDice(base: 3)).count) / 8
        }
        #expect(try density(true) < density(false))
    }

    // MARK: Tabla

    @Test(arguments: ["tabla and sitar fusion", "Anoushka Shankar style raga", "индийская фьюжн с таблой", "solo tabla"])
    func theWordsAskForATabla(_ style: String) throws {
        #expect(BeatPreset.asksForTabla(style), "\(style)")
        let project = try Self.song(style, tempo: 100, rhythm: "pop-four")
        #expect(project.tracks.first { $0.role == .drums }?.studioSound == "kit-tabla", "\(style): \(project.tracks.map { $0.studioSound ?? "-" })")
        let patterns = Self.drums(project)
        #expect(!patterns.isEmpty && patterns.allSatisfy { $0.template?.hasPrefix("tabla-") == true }, "\(patterns.map { $0.template ?? "-" })")
        try project.validate()
        // 84: only the drum track was checked, and a piano and a bass played along with the solo tabla. In a fusion the band plays.
        let heard = Set(Compiler.notes(project).map(\.track)), others = project.tracks.enumerated().filter { $0.element.role != .drums && !$0.element.mute && heard.contains($0.offset) }.map { $0.element.studioSound ?? "-" }
        #expect(others.isEmpty == (style == "solo tabla"), "\(style): \(others)")
    }

    /// 82 · A tabla cycle chosen by hand brings the tabla (it got the congas), and no style picks one for another kit.
    @Test func aTablaCyclePlaysOnTheTablaOnly() {
        let cycles = BeatPreset.library.filter(\.isTabla)
        #expect(cycles.count == 3 && cycles.allSatisfy { $0.recordedKit == "kit-tabla" })
        #expect(BeatPreset.presets(.world).contains { !$0.isTabla && $0.recordedKit != "kit-tabla" })
    }

    @Test func aRefusedTablaIsNotPlayed() throws {
        #expect(!BeatPreset.asksForTabla("handpan, no tabla") && !BeatPreset.asksForTabla("rock") && !BeatPreset.asksForTabla("vegetable soup"))
    }

    @Test func theTanpuraHumsTheTonicAndIsNoMelody() throws {
        let project = try Self.song("tabla and sitar fusion", tempo: 90)
        let index = try #require(project.tracks.firstIndex { $0.studioSound == TanpuraDrone.sound }, "\(project.tracks.map { $0.studioSound ?? "-" })")
        let notes = Compiler.notes(project).filter { $0.track == index }
        #expect(!notes.isEmpty && notes.allSatisfy { ($0.pitch - project.keyRoot) % 12 == 0 && (48...59).contains($0.pitch) })
        #expect(Texture.isBed(project.tracks[index]))
        #expect(notes.allSatisfy { Double($0.duration) * 60 / project.bpm / Double(ppq) <= 7.5 }, "plucked again before the recording ends")
        #expect(try Self.song("rock", tempo: 120).tracks.allSatisfy { $0.studioSound != TanpuraDrone.sound })
    }

    // MARK: Guitars

    @Test func theStyleChoosesTheAmplifierAndTheTuning() {
        #expect(DistortedGuitar.voice(for: "in the style of Korn") == .low && DistortedGuitar.voice(for: "Limp Bizkit groove") == .low && DistortedGuitar.voice(for: "Falling in Reverse breakdown") == .low)
        #expect(DistortedGuitar.voice(for: "heavy metal") == .highgain && DistortedGuitar.voice(for: "punk") == .highgain)
        #expect(DistortedGuitar.voice(for: "classic rock") == .crunch && DistortedGuitar.voice(for: "AC DC") == .crunch && DistortedGuitar.voice(for: "rock, no metal") == .crunch)
    }

    @Test func theSampledChordsAreInTheApp() throws {
        for voice in DistortedGuitar.Voice.allCases {
            for id in [voice.open, voice.palm] {
                let entry = try #require(InstrumentCatalog.entry(id), "\(id)")
                #expect(entry.core != nil && entry.full != nil && !entry.claudeVisible, "\(id)")
            }
        }
    }

    @Test func aLowTunedSongPlaysTheSevenStringsLowRootsWithSpaceBetweenHits() throws {
        for seed in UInt64(1)...6 {
            var project = try Build73GuitarTests.song(energy: .normal, name: "Verse")
            #expect(!DistortedGuitar.perform(&project, seed: seed, sampled: true, voice: .low).isEmpty)
            let guitars = project.tracks.indices.filter { [DistortedGuitar.powerOpen, DistortedGuitar.powerPalm].contains(project.tracks[$0].studioSound ?? "") }
            #expect(guitars.count == 2)
            let notes = Compiler.notes(project).filter { guitars.contains($0.track) }
            #expect(!notes.isEmpty && notes.allSatisfy { (23...45).contains($0.pitch) } && notes.contains { $0.pitch < 28 }, "\(Set(notes.map(\.pitch)).sorted())")
            try project.validate()
        }
        for riff in DistortedGuitar.Riff.allCases {
            for figure in riff.lowFigures { #expect(!figure.isEmpty && figure.allSatisfy { (0..<16).contains($0.slot) } && Set(figure.map(\.slot)).count == figure.count) }
        }
        #expect(DistortedGuitar.riff(kind: .bridge, energy: .normal, voice: .low) == .lift && DistortedGuitar.riff(kind: .bridge, energy: .normal) == .chug)
    }

    @Test func classicRockPlaysTheCrunchAmp() throws {
        let project = try Self.song("classic rock"), heard = Set(Compiler.notes(project).map(\.track))
        let sounds = project.tracks.indices.filter { heard.contains($0) && !project.tracks[$0].mute }.compactMap { project.tracks[$0].studioSound }
        // 84: "or no overdriven guitar at all" was true for a song without any distorted guitar; and what sounds counts, not a track's name.
        #expect(sounds.contains("electric-crunch-open") && !sounds.contains("electric-overdrive"), "\(sounds)")
    }

    @Test func percussiveFingerstyleDrumsOnTheGuitar() throws {
        let project = try Self.song("percussive fingerstyle guitar", tempo: 95)
        #expect(project.tracks.first { $0.role == .drums }?.studioSound == "kit-guitar-body", "\(project.tracks.map { $0.studioSound ?? "-" })")
    }
}
