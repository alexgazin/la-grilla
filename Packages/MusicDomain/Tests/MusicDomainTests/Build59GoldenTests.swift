import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 60 · Step 0 goldens, taken on build-59 code before any build-60 change.
///
/// Three songs pin how a build-59 song sounds and saves, so build 60 (audio strips, streamed takes,
/// live tune, session players, loops) cannot change it. The fixtures live in `Fixtures/Build59Golden/`:
/// - `notes.json`: `Compiler.notes` of each song;
/// - `performed.json`: `PlaybackFeel.performed` over the whole song (what live playback and every
///   export play);
/// - `projects.json`: the song's file as `JSONEncoder` writes it (sorted keys), with every UUID
///   replaced by its order of first appearance and `modified` by 0, so a new key or a changed
///   encoding in a 59 song shows up (build 60 writes new keys only for songs that use them);
/// - `audio.json`: SHA-256 of the 24-bit WAV `OfflineRenderer` writes, per platform, and the coarse
///   loudness envelope checked on every platform (the harness of the build-57 and 58 goldens).
///
/// The songs:
/// - `instruments-59`: catalog instruments on synthetic LGS3 banks built with integer arithmetic
///   only (the fixture catalog of `InstrumentFixtures`: strings, tenor sax and the brushes kit with
///   an own pad), with sung bends and vibrato on the melody;
/// - `audio-54-studio`: a build-54 song with two synthetic Float32 takes (48 and 44.1 kHz), clip
///   gains and fades, track gains and pans, a muted track and the studio on (its lanes stay dry);
/// - `voice-midi-bends`: a voice → MIDI melody with bends, vibrato and confidence on its notes and
///   the source recording in the song.
///
/// Track ids are pinned (the feel and the kernel spread seed from them). Regenerate only after an
/// intended change, with its own switch: `GRILLA_WRITE_GOLDENS59=1 swift test --filter Build59Golden`.
@Suite(.serialized) struct Build59GoldenTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Build59Golden")
    static var writing: Bool { ProcessInfo.processInfo.environment["GRILLA_WRITE_GOLDENS59"] == "1" }

    @Test func compiledAndPerformedNotesMatchTheBuild59Goldens() throws {
        try InstrumentFixtures.with {
            let songs = try Golden59.songs()
            let files: [(String, [(String, [CompiledNote])])] = [
                ("notes", songs.map { song in (song.name, Compiler.notes(song.project)) }),
                ("performed", songs.map { song in (song.name, PlaybackFeel.performed(song.project, range: 0..<song.project.length)) }),
            ]
            for (file, entries) in files {
                try Self.check(GoldenNotes.text(entries), file: file) { stored, now in GoldenNotes.difference(stored, now, file: file) }
            }
        }
    }

    @Test func build59SongsSaveTheSameFile() throws {
        try InstrumentFixtures.with {
            let songs = try Golden59.songs()
            var lines = ["{"]
            for (index, song) in songs.enumerated() {
                let name = String(decoding: try JSONEncoder().encode(song.name), as: UTF8.self)
                lines.append("\(name): " + (try Golden59.normalizedJSON(song.project)) + (index + 1 < songs.count ? "," : ""))
                // The file opens as the same song.
                let reopened = try ProjectDocument.decode(try JSONEncoder().encode(song.project))
                #expect(reopened == song.project, "\(song.name) reopens unchanged")
                #expect(reopened.schemaVersion == (song.project.hasAudioTracks ? 16 : 15), "\(song.name) keeps its schema")
            }
            lines.append("}")
            try Self.check(lines.joined(separator: "\n") + "\n", file: "projects") { stored, now in
                GoldenNotes.difference(stored, now, file: "projects").replacingOccurrences(of: "compiled notes", with: "saved songs")
            }
        }
    }

    @Test func wavExportsMatchTheBuild59Goldens() async throws {
        try await InstrumentFixtures.with {
            let library = try Golden59.library()
            #expect(library.studioSounds == ["strings-ensemble", "sax-tenor", "kit-brushes"], "The three synthetic LGS3 banks build")
            let url = Self.folder.appendingPathComponent("audio.json")
            var manifest = (try? GoldenAudio.Manifest.read(url)) ?? GoldenAudio.Manifest()
            manifest.settings = Golden59.settings
            if !Self.writing { #expect(!manifest.renders.isEmpty, "audio.json is missing; run with GRILLA_WRITE_GOLDENS59=1") }
            let platform = GoldenAudio.platform
            let takes = try Golden59.takes()
            for render in try Golden59.renders() {
                let result = try await Golden59.render(render.project, range: render.range, library: library, takes: takes)
                let range = [render.range.lowerBound, render.range.upperBound]
                if Self.writing {
                    var entry = manifest.renders[render.name] ?? GoldenAudio.Entry(range: range, frames: result.frames, sha256: [:], envelope: [])
                    if entry.frames != result.frames || entry.range != range { entry.sha256 = [:] }
                    entry.range = range; entry.frames = result.frames
                    entry.sha256[platform] = result.sha256; entry.envelope = result.envelope
                    manifest.renders[render.name] = entry
                    continue
                }
                guard let entry = manifest.renders[render.name] else { Issue.record("No build-59 audio golden for \(render.name)"); continue }
                #expect(entry.frames == result.frames, "\(render.name): frame count")
                if let expected = entry.sha256[platform] {
                    #expect(expected == result.sha256, "\(render.name): the WAV changed on \(platform)")
                }
                #expect(GoldenAudio.envelopesMatch(entry.envelope, result.envelope), "\(render.name): the loudness envelope changed")
            }
            if Self.writing { try manifest.write(url) }
        }
    }

    /// The songs really use the 59 features the goldens are meant to pin.
    @Test func theGoldenSongsUseTheirFeatures() throws {
        try InstrumentFixtures.with {
            let songs = Dictionary(uniqueKeysWithValues: try Golden59.songs().map { ($0.name, $0.project) })
            let instruments = try #require(songs["instruments-59"])
            #expect(instruments.tracks[0].studioSound == "strings-ensemble" && instruments.tracks[1].studioSound == "kit-brushes")
            #expect(instruments.tracks[1].studioKitOwnPads == [4], "The own pad stays the musician's")
            #expect(!instruments.kernelNoteCurves(Compiler.notes(instruments)).curves.isEmpty, "The melody bends")
            let library = try Golden59.library()
            #expect(library.tiers(for: instruments).values.allSatisfy { $0 == .core })
            let audio = try #require(songs["audio-54-studio"])
            #expect(audio.audioTracks?.count == 3 && audio.audioTracks?[2].mute == true && audio.studioMix != nil)
            #expect(Set((audio.audioAssets ?? []).map(\.sampleRate)) == [44_100, 48_000])
            let voice = try #require(songs["voice-midi-bends"])
            #expect(voice.tracks.last?.clips.first?.sourceAssetID == voice.audioAssets?.first?.id)
            #expect(voice.patterns.flatMap { $0.notes ?? [] }.contains { $0.expression?.bend != nil && $0.confidence != nil })
        }
    }

    private static func check(_ text: String, file: String, difference: (String, String) -> String) throws {
        let url = folder.appendingPathComponent(file + ".json")
        if writing {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            return
        }
        let stored = try String(contentsOf: url, encoding: .utf8)
        if stored != text { Issue.record("\(difference(stored, text)) (build-59 golden)") }
    }
}

// MARK: - Songs

enum Golden59 {
    static let settings = "OfflineRenderer · 48 kHz · 24 bit · tail 1 s · no dither · synthetic LGS3 banks strings-ensemble, sax-tenor, kit-brushes and integer Float32 takes (Golden59) · InstrumentFixtures catalog"

    struct Song { let name: String; let project: Project }
    struct Render { let name: String; let project: Project; let range: Range<Int> }

    /// Track ids from the song's salt and the track index, so the feel's dice are the same on every run.
    static func pin(_ project: inout Project, salt: UInt8) {
        for index in project.tracks.indices {
            project.tracks[index].id = UUID(uuid: (0x59, salt, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, UInt8(index)))
        }
    }

    static let ownPad = 4
    static let voiceAsset = UUID(uuid: (0x59, 0xA0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))
    static let takeA = UUID(uuid: (0x59, 0xA1, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))
    static let takeB = UUID(uuid: (0x59, 0xA2, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))

    /// Catalog instruments, a recorded kit with an own pad, and a melody with sung expression.
    /// Call inside `InstrumentFixtures.with`.
    static func instruments() throws -> Project {
        var project = try Golden58.melodyDemo()
        pin(&project, salt: 1)
        project.tracks[1].padSamples = [ownPad: try ownSample().asset]
        project.patterns[1].drums += (0..<4).map { DrumEvent(tick: $0 * barTicks + 2880, pad: ownPad, velocity: 96) }
        try project.setInstrument("strings-ensemble", track: 0)
        try project.setInstrument("sax-tenor", track: project.tracks.count - 1)
        try project.setKit("kit-brushes")
        let melody = project.tracks.count - 1
        let pattern = try require59(project.patterns.firstIndex { $0.id == project.tracks[melody].clips[0].patternID })
        project.patterns[pattern].notes?[0].expression = NoteExpression(bend: [BendPoint(tick: 0, cents: -120), BendPoint(tick: 160, cents: 0)])
        project.patterns[pattern].notes?[2].expression = NoteExpression(vibrato: Vibrato(rateHz: 5.5, depthCents: 35, delayTicks: 240))
        project.patterns[pattern].notes?[5].expression = NoteExpression(bend: [BendPoint(tick: 0, cents: 0), BendPoint(tick: 240, cents: 200)],
                                                                        vibrato: Vibrato(rateHz: 6, depthCents: 20, delayTicks: 120))
        return project
    }

    /// A build-54 song: three audio tracks over the demo with the studio on.
    static func audio() throws -> Project {
        var project = Project.demo()
        pin(&project, salt: 2)
        let a = try record(takeA), b = try record(takeB)
        let voice = try AudioTrackEditing.addTrack(named: "Voice", to: &project)
        let guitar = try AudioTrackEditing.addTrack(named: "Guitar", to: &project)
        let quiet = try AudioTrackEditing.addTrack(named: "Muted", to: &project)
        let first = try AudioTrackEditing.place(a, on: voice, at: 0, latency: 0.1, in: &project)
        try AudioTrackEditing.trimEnd(first, by: 0.4, in: &project)
        try AudioTrackEditing.setGain(first, to: -3, in: &project)
        try AudioTrackEditing.setFades(first, fadeIn: 0.05, fadeOut: 0.2, in: &project)
        let second = try AudioTrackEditing.duplicate(first, by: 2 * barTicks, in: &project)
        try AudioTrackEditing.setGain(second, to: 2, in: &project)
        try AudioTrackEditing.setFades(second, fadeIn: 0, fadeOut: 0.5, in: &project)
        let strum = try AudioTrackEditing.place(b, on: guitar, at: barTicks + 960, latency: 0, in: &project)
        try AudioTrackEditing.setGain(strum, to: -1, in: &project)
        _ = try AudioTrackEditing.place(a, on: quiet, at: barTicks, latency: 0, in: &project)
        AudioTrackEditing.setMix(voice, gain: -4, pan: -0.3, in: &project)
        AudioTrackEditing.setMix(guitar, gain: -9, pan: 0.6, in: &project)
        AudioTrackEditing.setMix(quiet, gain: 0, mute: true, in: &project)
        project.studioMix = StudioMix(room: .little, glue: true)
        project.masterFX = MasterFX(limiter: true)
        return project
    }

    /// A sung melody turned into notes: bends, vibrato and confidence, with its recording kept.
    static func voice() throws -> Project {
        var project = Project.demo()
        try project.addMelody(name: "Voice")
        pin(&project, salt: 3)
        project.audioAssets = [AudioAssetRecord(id: voiceAsset, sha256: String(repeating: "5", count: 64), byteCount: 384_064, sampleRate: 48_000,
                                                duration: 2, origin: .microphone, inputLatencySeconds: 0.012, tempoBPM: 120)]
        let melody = project.tracks.count - 1
        project.tracks[melody].clips[0].sourceAssetID = voiceAsset
        let pattern = try require59(project.patterns.firstIndex { $0.id == project.tracks[melody].clips[0].patternID })
        let sung: [(tick: Int, duration: Int, pitch: Int, cents: [(Int, Double)], vibrato: Double)] = [
            (0, 720, 67, [(0, -60), (90, 0)], 0), (960, 480, 69, [], 30), (1920, 960, 71, [(0, 0), (600, 15), (900, -100)], 25),
            (3840, 1440, 72, [(0, -200), (240, 0)], 40), (5760, 480, 71, [], 0), (6720, 1440, 67, [(0, 0), (1200, -50)], 35),
        ]
        project.patterns[pattern].notes = sung.map { note in
            var event = NoteEvent(tick: note.tick, duration: note.duration, pitch: note.pitch, velocity: 90)
            event.confidence = 0.92
            let bend = note.cents.isEmpty ? nil : note.cents.map { BendPoint(tick: $0.0, cents: $0.1) }
            let vibrato = note.vibrato > 0 ? Vibrato(rateHz: 5.2, depthCents: note.vibrato, delayTicks: 180) : nil
            if bend != nil || vibrato != nil { event.expression = NoteExpression(bend: bend, vibrato: vibrato) }
            return event
        }
        return project
    }

    /// Every song uses a build-59 feature (or the 54 audio path 60 rewrites); none uses a build-60 field.
    /// Call inside `InstrumentFixtures.with`.
    static func songs() throws -> [Song] {
        let songs = [Song(name: "instruments-59", project: try instruments()), Song(name: "audio-54-studio", project: try audio()),
                     Song(name: "voice-midi-bends", project: try voice())]
        for song in songs { try song.project.validate() }
        return songs
    }

    static func renders() throws -> [Render] {
        let songs = try songs()
        func song(_ name: String) throws -> Project { try require59(songs.first { $0.name == name }?.project) }
        return [
            Render(name: "instruments-59", project: try song("instruments-59"), range: 0..<4 * barTicks),
            Render(name: "audio-54-studio", project: try song("audio-54-studio"), range: 0..<4 * barTicks),
            // A range export from the middle: clips that started earlier begin later in their takes.
            Render(name: "audio-54-studio-range", project: try song("audio-54-studio"), range: barTicks + 480..<3 * barTicks),
            Render(name: "voice-midi-bends", project: try song("voice-midi-bends"), range: 0..<4 * barTicks),
        ]
    }

    static func render(_ project: Project, range: Range<Int>, library: SampleLibrary, takes: AudioTakeLibrary) async throws -> GoldenAudio.Result {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grilla-golden59-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings = WAVSettings(sampleRate: 48000, bitDepth: 24, tailSeconds: 1, dither: false)
        let receipt = try await OfflineRenderer.render(project, to: url, settings: settings, range: range, samples: library, takes: takes)
        let data = try Data(contentsOf: url)
        return GoldenAudio.Result(frames: receipt.frames, sha256: try AssetIntegrity.sha256(data), envelope: GoldenAudio.envelope(data))
    }

    /// The JSON of a song with UUIDs numbered by first appearance and `modified` set to 0.
    static func normalizedJSON(_ project: Project) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var text = String(decoding: try encoder.encode(project), as: UTF8.self)
        let uuid = try NSRegularExpression(pattern: "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}")
        var numbers: [String: Int] = [:]
        var result = ""
        var cursor = text.startIndex
        for match in uuid.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let value = String(text[range])
            let number = numbers[value] ?? numbers.count + 1
            numbers[value] = number
            result += text[cursor..<range.lowerBound] + "U\(number)"
            cursor = range.upperBound
        }
        text = result + text[cursor...]
        let modified = try NSRegularExpression(pattern: "\"modified\":[-0-9.eE+]+")
        return modified.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\"modified\":0")
    }

    // MARK: Takes (integer arithmetic only, exact in Float32)

    /// A plucked triangle at 48 kHz (2 s) and a buzzier saw at 44.1 kHz (1.5 s), every value k / 8192.
    static func samples(_ id: UUID) -> (samples: [Float], rate: Double) {
        if id == takeB {
            let frames = 66_150, period = 201
            return ((0..<frames).map { frame in
                let wave = 2 * (frame % period) * 3_000 / period - 3_000
                let envelope = frame < 441 ? frame * 64 / 441 : 64 - (frame - 441) * 48 / (frames - 441)
                return Float(wave * envelope / 64) / 8_192
            }, 44_100)
        }
        let frames = 96_000, period = 218
        return ((0..<frames).map { frame in
            let phase = frame % period, half = period / 2
            let wave = phase < half ? 4 * phase * 2_500 / period - 2_500 : 7_500 - 4 * phase * 2_500 / period
            let envelope = frame < 480 ? frame * 64 / 480 : 64 - (frame - 480) * 56 / (frames - 480)
            return Float(wave * envelope / 64) / 8_192
        }, 48_000)
    }

    static func record(_ id: UUID) throws -> AudioAssetRecord {
        let take = samples(id)
        let data = AudioTakeReader.caf(take.samples, rate: take.rate)
        return AudioAssetRecord(id: id, sha256: try AssetIntegrity.sha256(data), byteCount: data.count, sampleRate: take.rate,
                                duration: Double(take.samples.count) / take.rate, origin: .syntheticFixture)
    }

    static func takes() throws -> AudioTakeLibrary {
        var library = AudioTakeLibrary()
        for id in [takeA, takeB] {
            let take = samples(id)
            // The stored file reads back to exactly these samples.
            let read = try AudioTakeReader.samples(AudioTakeReader.caf(take.samples, rate: take.rate))
            guard read.samples == take.samples else { throw SampleError.invalid }
            library.insert(id, samples: take.samples, rate: take.rate)
        }
        return library
    }

    // MARK: Synthetic LGS3 banks (integer arithmetic only)

    /// The three catalog banks and the own pad's sample. Call inside `InstrumentFixtures.with`.
    static func library() throws -> SampleLibrary {
        var library = SampleLibrary()
        for id in ["strings-ensemble", "sax-tenor"] {
            let pitches = [48, 60, 72, 84], periods = id == "sax-tenor" ? [244, 122, 61, 31] : [489, 245, 122, 61]
            var zones: [LGSampleZone3] = [], pcm: [Int16] = []
            for (index, pitch) in pitches.enumerated() {
                let wave = id == "sax-tenor"
                    ? Golden58.triangle(period: periods[index], amplitude: 9_000, frames: 9_600)
                    : Golden58.saw(period: periods[index], amplitude: 7_000, frames: 9_600, decayEnd: 4_800)
                zones.append(LGSampleZone3(pitch: pitch, velocityTop: 127, offset: pcm.count, frames: wave.count,
                                           loopStart: id == "sax-tenor" ? 0 : 6_400))
                pcm += wave
            }
            library.insertStudio(try bank(id, zones: zones, pcm: pcm, flags: id == "sax-tenor" ? [.ringsOut] : [], kitPads: nil))
        }
        // The kit: kick, snare, closed and open hat; the own pad (4) keeps its sample.
        var zones: [LGSampleZone3] = [], pcm: [Int16] = []
        for (pad, period) in [(0, 400), (1, 97), (2, 23), (3, 29)] {
            let hit = Golden58.triangle(period: period, amplitude: pad == 0 ? 14_000 : 8_000, frames: pad == 3 ? 6_000 : 3_000)
            zones.append(LGSampleZone3(pitch: pad, velocityTop: 127, offset: pcm.count, frames: hit.count))
            pcm += hit
        }
        library.insertStudio(try bank("kit-brushes", zones: zones, pcm: pcm, flags: [.kit], kitPads: [0, 1, 2, 3]))
        library.insert(try ownSample().bank)
        return library
    }

    /// The musician's own clap on pad 4: a one-shot with a pinned id (integer samples).
    static func ownSample() throws -> (asset: SampleAsset, bank: PreparedSampleBank) {
        var samples: [Int16] = []
        for frame in 0..<2_400 {
            let wave: Int = (frame * 2_741) % 6_000 - 3_000
            samples.append(Int16(wave * (2_400 - frame) / 2_400))
        }
        let pcm = SamplePCM(rate: 32_000, zones: [SamplePCM.Zone(pitch: 60, samples: samples)])
        let data = try pcm.encode(kind: .oneShot)
        let asset = try SampleAsset(kind: .oneShot, name: "My clap", bytes: data, id: UUID(uuid: (0x59, 0xB0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 4)))
        return (asset, try PreparedSampleBank(asset: asset, data: data))
    }

    static func bank(_ id: String, zones: [LGSampleZone3], pcm: [Int16], flags: InstrumentBankFlags, kitPads: Set<Int>?) throws -> PreparedStudioBank {
        guard let builder = InstrumentBankBuilder(rate: 32_000, zones: zones, residentFrames: pcm.count, flags: flags) else { throw SampleError.invalid }
        for (index, value) in pcm.enumerated() { builder.pcm[index] = value }
        guard let sealed = builder.seal(id: id),
              let bank = PreparedStudioBank.wrapping(sealed, layerCount: 1, tier: .core, kitPads: kitPads) else { throw SampleError.invalid }
        return bank
    }
}

/// `#require` for helpers outside a test body.
private func require59<T>(_ value: T?) throws -> T {
    guard let value else { throw MusicError.invalidProject }
    return value
}
