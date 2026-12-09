import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · Step 0 goldens, taken on build-58 code before any build-59 change.
///
/// Songs that use the build-58 fields (feel, a part's feel, the strum hand, the studio mix and a
/// recorded LGS2 studio sound) must keep byte-identical compiled and performed notes and a
/// byte-identical WAV export, so build 59 cannot change how a 58 song sounds. The fixtures live in
/// `Fixtures/Build58Golden/`:
/// - `notes.json`: `Compiler.notes` of each song (the Grid, MIDI and analysis view);
/// - `performed.json`: `PlaybackFeel.performed` over the whole song (what live playback and every
///   export play, after the feel moved timing and velocity);
/// - `audio.json`: SHA-256 of the 24-bit WAV `OfflineRenderer` writes, per platform, and the coarse
///   loudness envelope checked on every platform (the same harness as the build-57 goldens).
///
/// The studio sounds are synthetic LGS2 banks built with integer arithmetic only (no libm), so the
/// bank is the same on every platform; they are loaded under the real 58 ids `piano-v2` and
/// `steel-guitar`, exactly as a 58 song names them. Track ids are pinned: the feel seeds its dice
/// and the kernel spread from them.
///
/// Regenerate only after an intended change, with its own switch so the build-57 goldens are never
/// rewritten by accident: `GRILLA_WRITE_GOLDENS58=1 swift test --filter Build58Golden`.
@Suite(.serialized) struct Build58GoldenTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Build58Golden")
    static var writing: Bool { ProcessInfo.processInfo.environment["GRILLA_WRITE_GOLDENS58"] == "1" }

    @Test func compiledAndPerformedNotesMatchTheBuild58Goldens() throws {
        let songs = try Golden58.songs()
        let files: [(String, [(String, [CompiledNote])])] = [
            ("notes", songs.map { name, project in (name, Compiler.notes(project)) }),
            ("performed", songs.map { name, project in (name, PlaybackFeel.performed(project, range: 0..<project.length)) }),
        ]
        for (file, entries) in files {
            let text = GoldenNotes.text(entries)
            let url = Self.folder.appendingPathComponent(file + ".json")
            if Self.writing {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url)
                continue
            }
            let stored = try String(contentsOf: url, encoding: .utf8)
            if stored != text { Issue.record("\(GoldenNotes.difference(stored, text, file: file)) (build-58 golden)") }
        }
    }

    @Test func wavExportsMatchTheBuild58Goldens() async throws {
        let library = try Golden58.library()
        #expect(library.studioSounds == ["piano-v2", "steel-guitar"], "Both synthetic studio banks build")
        let url = Self.folder.appendingPathComponent("audio.json")
        var manifest = (try? GoldenAudio.Manifest.read(url)) ?? GoldenAudio.Manifest()
        manifest.settings = Golden58.settings
        if !Self.writing { #expect(!manifest.renders.isEmpty, "audio.json is missing; run with GRILLA_WRITE_GOLDENS58=1") }
        let platform = GoldenAudio.platform
        for render in try Golden58.renders() {
            let result = try await Golden58.render(render.project, range: render.range, library: library)
            let range = [render.range.lowerBound, render.range.upperBound]
            if Self.writing {
                var entry = manifest.renders[render.name] ?? GoldenAudio.Entry(range: range, frames: result.frames, sha256: [:], envelope: [])
                if entry.frames != result.frames || entry.range != range { entry.sha256 = [:] }
                entry.range = range; entry.frames = result.frames
                entry.sha256[platform] = result.sha256; entry.envelope = result.envelope
                manifest.renders[render.name] = entry
                continue
            }
            guard let entry = manifest.renders[render.name] else { Issue.record("No build-58 audio golden for \(render.name)"); continue }
            #expect(entry.frames == result.frames, "\(render.name): frame count")
            if let expected = entry.sha256[platform] {
                #expect(expected == result.sha256, "\(render.name): the WAV changed on \(platform)")
            }
            #expect(GoldenAudio.envelopesMatch(entry.envelope, result.envelope), "\(render.name): the loudness envelope changed")
        }
        if Self.writing { try manifest.write(url) }
    }

    /// The synthetic banks are integer-only: a second build is identical, and a studio track routes
    /// to its bank (the v1 fallback would sound different and change the WAV hash anyway).
    @Test func theSyntheticStudioBanksAreDeterministic() throws {
        #expect(try Golden58.piano().encode() == Golden58.piano().encode())
        #expect(try Golden58.guitar().encode() == Golden58.guitar().encode())
        #expect(Golden58.piano().layers == [60, 104, 127] && Golden58.guitar().layers == [60, 104, 127])
        let library = try Golden58.library()
        let song = try #require(try Golden58.songs().first { $0.0 == "studio-piano" }?.1)
        let routed = try library.withRoutes(for: song) { tracks, _ in tracks?[0] }
        #expect(routed != nil && library.playsStudioSound(song.tracks[0]))
    }
}

// MARK: - Songs

enum Golden58 {
    static let settings = "OfflineRenderer · 48 kHz · 24 bit · tail 1 s · no dither · synthetic LGS2 banks piano-v2 and steel-guitar (Golden58.library)"

    /// Track ids from the song's salt and the track index, so the feel's dice are the same on every run.
    static func pin(_ project: inout Project, salt: UInt8) {
        for index in project.tracks.indices {
            project.tracks[index].id = UUID(uuid: (0x58, salt, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, UInt8(index)))
        }
    }

    /// The demo with a melody across all three velocity layers.
    static func melodyDemo() throws -> Project {
        var project = Project.demo()
        try project.addMelody(name: "Studio line")
        let melody = project.tracks.count - 1
        let line: [(Int, Int, Int)] = [(0, 72, 40), (2, 76, 92), (4, 79, 120), (6, 84, 70), (8, 83, 110), (10, 79, 50), (12, 76, 100), (14, 72, 127)]
        for clip in project.tracks[melody].clips {
            guard let index = project.patterns.firstIndex(where: { $0.id == clip.patternID }) else { continue }
            project.patterns[index].notes = line.map { step, pitch, velocity in
                NoteEvent(tick: step * ppq % clip.length, duration: ppq + ppq / 2, pitch: pitch, velocity: velocity)
            }
        }
        return project
    }

    /// The golden cycle with drums and a strummed texture.
    static func strummed(_ hand: StrumHand) throws -> Project {
        var project = try GoldenSongs.cycle()
        GoldenSongs.demoDrums(&project)
        try BackingEditor.update([project.sections[0].id], in: &project) { backing in
            backing.texture = .strum
            backing.bass = .walking
            backing.strumHand = hand
        }
        return project
    }

    /// Every song uses at least one build-58 field; none uses a build-59 field.
    static func songs() throws -> [(String, Project)] {
        var demo = Project.demo()
        pin(&demo, salt: 1)
        demo.feel = .natural

        var handpan = try GoldenSongs.handpan()
        pin(&handpan, salt: 2)
        handpan.feel = .loose
        handpan.sections[1].backing?.feel = FeelLevel.none
        handpan.sections[2].backing?.feel = .light

        var steel = try strummed(.lazy)
        pin(&steel, salt: 3)
        steel.feel = .natural
        steel.studioMix = StudioMix(room: .spacious, glue: true)
        steel.masterFX = MasterFX(limiter: true)
        steel.tracks[0].studioSound = "steel-guitar"

        var tight = try strummed(.tight)
        pin(&tight, salt: 4)
        tight.sections[0].backing?.feel = .light

        // A song on the grid with a studio sound: the studio tracks get the light spread only.
        var piano = try melodyDemo()
        pin(&piano, salt: 5)
        piano.tracks[0].studioSound = "piano-v2"
        piano.tracks[piano.tracks.count - 1].studioSound = "piano-v2"
        piano.studioMix = StudioMix(room: .dry, glue: false)

        var room = try GoldenSongs.handpan()
        pin(&room, salt: 6)
        room.studioMix = StudioMix(room: .little, glue: true)

        let songs = [("feel-demo-natural", demo), ("feel-handpan-parts", handpan), ("strum-steel-lazy", steel),
                     ("strum-tight-light", tight), ("studio-piano", piano), ("studio-mix-handpan", room)]
        for (_, project) in songs { try project.validate() }
        return songs
    }

    struct Render { let name: String; let project: Project; let range: Range<Int> }

    static func renders() throws -> [Render] {
        let songs = try songs()
        func song(_ name: String) throws -> Project {
            guard let project = songs.first(where: { $0.0 == name })?.1 else { throw MusicError.invalidProject }
            return project
        }
        return [
            Render(name: "feel-demo-natural", project: try song("feel-demo-natural"), range: 0..<4 * barTicks),
            // A range export from the middle: the feel and the spread are decided on absolute ticks.
            Render(name: "feel-handpan-parts", project: try song("feel-handpan-parts"), range: 2 * barTicks..<6 * barTicks),
            Render(name: "strum-steel-lazy", project: try song("strum-steel-lazy"), range: 0..<4 * barTicks),
            Render(name: "studio-piano", project: try song("studio-piano"), range: 0..<4 * barTicks),
            Render(name: "studio-mix-handpan", project: try song("studio-mix-handpan"), range: 4 * barTicks..<8 * barTicks),
        ]
    }

    static func render(_ project: Project, range: Range<Int>, library: SampleLibrary) async throws -> GoldenAudio.Result {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grilla-golden58-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings = WAVSettings(sampleRate: 48000, bitDepth: 24, tailSeconds: 1, dither: false)
        let receipt = try await OfflineRenderer.render(project, to: url, settings: settings, range: range, samples: library)
        let data = try Data(contentsOf: url)
        return GoldenAudio.Result(frames: receipt.frames, sha256: try AssetIntegrity.sha256(data), envelope: GoldenAudio.envelope(data))
    }

    // MARK: Synthetic LGS2 banks (integer arithmetic only)

    static func library() throws -> SampleLibrary {
        var library = SampleLibrary()
        for (id, pcm, ringsOut) in [("piano-v2", piano(), false), ("steel-guitar", guitar(), true)] {
            guard let bank = try PreparedStudioBank.make(id: id, pcm: pcm, ringsOut: ringsOut) else { throw SampleError.invalid }
            library.insertStudio(bank)
        }
        return library
    }

    static let tops = [60, 104, 127]
    static let levels = [4_000, 9_000, 16_000]

    /// 8 pitches a fifth apart × 3 layers, two variants in the middle layer, a sustain loop on every
    /// zone. Periods are 32 kHz frames per cycle of each pitch (C2, G2, D3, A3, E4, B4, F♯5, C♯6).
    static func piano() -> StudioSoundPCM {
        let pitches = [36, 43, 50, 57, 64, 71, 78, 85], periods = [489, 327, 218, 145, 97, 65, 43, 29]
        var zones: [StudioSoundPCM.Zone] = []
        for (index, pitch) in pitches.enumerated() {
            for (layer, top) in tops.enumerated() {
                for variant in 0..<(layer == 1 ? 2 : 1) {
                    let amplitude = levels[layer] + 700 * variant
                    zones.append(.init(pitch: pitch, velocityTop: top, variant: variant,
                                       samples: saw(period: periods[index], amplitude: amplitude, frames: 9_600, decayEnd: 4_800),
                                       loopStart: 6_400))
                }
            }
        }
        return StudioSoundPCM(rate: 32_000, zones: zones)
    }

    /// 6 pitches × 3 layers of a plucked triangle that dies away (the bank rings out, no loops).
    static func guitar() -> StudioSoundPCM {
        let pitches = [40, 47, 54, 61, 68, 75], periods = [388, 259, 173, 115, 77, 51]
        var zones: [StudioSoundPCM.Zone] = []
        for (index, pitch) in pitches.enumerated() {
            for (layer, top) in tops.enumerated() {
                zones.append(.init(pitch: pitch, velocityTop: top, samples: triangle(period: periods[index], amplitude: levels[layer], frames: 8_000)))
            }
        }
        return StudioSoundPCM(rate: 32_000, zones: zones)
    }

    /// A sawtooth with a 64-frame attack, a linear fall to 40 % at `decayEnd`, then held (Q15 envelope).
    static func saw(period: Int, amplitude: Int, frames: Int, decayEnd: Int) -> [Int16] {
        (0..<frames).map { frame in
            let phase = frame % period
            let wave = 2 * phase * amplitude / period - amplitude
            let envelope: Int
            if frame < 64 { envelope = frame * 32_768 / 64 }
            else if frame < decayEnd { envelope = 32_768 - (frame - 64) * (32_768 - 13_107) / (decayEnd - 64) }
            else { envelope = 13_107 }
            return Int16(clamping: wave * envelope >> 15)
        }
    }

    /// A triangle with a 32-frame attack and a linear fall to silence over the zone.
    static func triangle(period: Int, amplitude: Int, frames: Int) -> [Int16] {
        (0..<frames).map { frame in
            let phase = frame % period, half = period / 2
            let wave = phase < half ? 4 * phase * amplitude / period - amplitude : 3 * amplitude - 4 * phase * amplitude / period
            let envelope = frame < 32 ? frame * 32_768 / 32 : (frames - frame) * 32_768 / frames
            return Int16(clamping: wave * envelope >> 15)
        }
    }
}
