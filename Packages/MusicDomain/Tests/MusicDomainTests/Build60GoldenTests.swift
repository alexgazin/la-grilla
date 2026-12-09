import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 61 · Step 0 goldens, taken on build-60 code (0f83daf) before any build-61 change.
///
/// Four songs pin how a build-60 song sounds and saves, so build 61 (hosted instrument slots and their
/// delay compensation, the render front, the tempo trim, mastering 2.0, stems on audio tracks, 256 bars)
/// cannot change it. The fixtures live in `Fixtures/Build60Golden/`, in the format of the build-59 goldens:
/// - `notes.json`: `Compiler.notes` of each song (session players and loops included);
/// - `performed.json`: `PlaybackFeel.performed` over the whole song;
/// - `projects.json`: the song's file (sorted keys, UUIDs numbered by first appearance, `modified` 0);
/// - `audio.json`: SHA-256 of the 24-bit WAV `OfflineRenderer` writes, per platform, and the coarse
///   loudness envelope checked on every platform.
///
/// The songs (the three with audio tracks are schema 17; players and loops store without a schema change):
/// - `vocal-chain-60`: a vocal track on the Pop chain (high-pass, EQ, de-esser, compressor, saturation and
///   its sends), an instrument track on the Radio chain with a tempo delay send, a vocal track with live
///   tune on (chord tones) and one with live tune set but off; the studio on;
/// - `comp-harmony-60`: a vocal track comped from two takes (a take group, a crossfade), its sung notes, a
///   harmony line a third above (its render placed through `TunedTakeSource`) and an artificial double;
/// - `vocoder-60`: an instrument audio track through the vocoder on the song's chords;
/// - `players-loops-60`: session players on every part, a melody loop and a beat loop from the fixture
///   library, and the guide voice on the melody.
///
/// Track, clip, take and line ids are pinned (the feel, the double's seeds and the spread read them). Write
/// once with `GRILLA_WRITE_GOLDENS60=1 swift test --filter Build60Golden`; afterwards it compares byte for byte.
@Suite(.serialized) struct Build60GoldenTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Build60Golden")
    static var writing: Bool { ProcessInfo.processInfo.environment["GRILLA_WRITE_GOLDENS60"] == "1" }

    @Test func compiledAndPerformedNotesMatchTheBuild60Goldens() throws {
        let songs = try Golden60.songs()
        let notes = songs.map { song in (song.name, Compiler.notes(song.project)) }
        let performed = songs.map { song in (song.name, PlaybackFeel.performed(song.project, range: 0..<song.project.length)) }
        for (file, entries) in [("notes", notes), ("performed", performed)] {
            try Self.check(GoldenNotes.text(entries), file: file) { stored, now in GoldenNotes.difference(stored, now, file: file) }
        }
    }

    @Test func build60SongsSaveTheSameFile() throws {
        let songs = try Golden60.songs()
        var lines = ["{"]
        for (index, song) in songs.enumerated() {
            let name = String(decoding: try JSONEncoder().encode(song.name), as: UTF8.self)
            lines.append("\(name): " + (try Golden59.normalizedJSON(song.project)) + (index + 1 < songs.count ? "," : ""))
            let reopened = try ProjectDocument.decode(try JSONEncoder().encode(song.project))
            #expect(reopened == song.project, "\(song.name) reopens unchanged")
            #expect(reopened.schemaVersion == (song.project.usesAudio2 ? 17 : 15), "\(song.name) keeps its schema")
        }
        lines.append("}")
        try Self.check(lines.joined(separator: "\n") + "\n", file: "projects") { stored, now in
            GoldenNotes.difference(stored, now, file: "projects").replacingOccurrences(of: "compiled notes", with: "saved songs")
        }
    }

    @Test func wavExportsMatchTheBuild60Goldens() async throws {
        let url = Self.folder.appendingPathComponent("audio.json")
        var manifest = (try? GoldenAudio.Manifest.read(url)) ?? GoldenAudio.Manifest()
        manifest.settings = Golden60.settings
        if !Self.writing { #expect(!manifest.renders.isEmpty, "audio.json is missing; run with GRILLA_WRITE_GOLDENS60=1") }
        let platform = GoldenAudio.platform
        for render in try Golden60.renders() {
            let result = try await Golden60.render(render.project, range: render.range, takes: try Golden60.takes(for: render.project))
            let range = [render.range.lowerBound, render.range.upperBound]
            if Self.writing {
                var entry = manifest.renders[render.name] ?? GoldenAudio.Entry(range: range, frames: result.frames, sha256: [:], envelope: [])
                if entry.frames != result.frames || entry.range != range { entry.sha256 = [:] }
                entry.range = range; entry.frames = result.frames
                entry.sha256[platform] = result.sha256; entry.envelope = result.envelope
                manifest.renders[render.name] = entry
                continue
            }
            guard let entry = manifest.renders[render.name] else { Issue.record("No build-60 audio golden for \(render.name)"); continue }
            #expect(entry.frames == result.frames, "\(render.name): frame count")
            if let expected = entry.sha256[platform] {
                #expect(expected == result.sha256, "\(render.name): the WAV changed on \(platform)")
            }
            #expect(GoldenAudio.envelopesMatch(entry.envelope, result.envelope), "\(render.name): the loudness envelope changed")
        }
        if Self.writing { try manifest.write(url) }
    }

    /// The songs really use the build-60 features the goldens are meant to pin.
    @Test func theGoldenSongsUseTheirFeatures() throws {
        let songs = Dictionary(uniqueKeysWithValues: try Golden60.songs().map { ($0.name, $0.project) })
        let chain = try #require(songs["vocal-chain-60"])
        let lanes = try #require(chain.audioTracks)
        #expect(lanes[0].inserts == VocalChainPreset.pop.chain && lanes[1].inserts == VocalChainPreset.radio.chain)
        #expect(lanes[2].tune?.enabled == true && lanes[3].tune?.enabled == false && chain.studioMix != nil)
        #expect(!AudioTrackKernel.plan(chain).lanes.allSatisfy { $0.strip.isDry }, "the chains reach the kernel's strips")
        let comp = try #require(songs["comp-harmony-60"])
        let voice = try #require(comp.audioTracks?.first)
        #expect(voice.takeGroups?.first?.comp.count == 2 && voice.harmonies?.count == 1 && voice.double?.mode == .artificial && comp.voiceTakes != nil)
        let placed = AudioTrackKernel.plan(comp, harmonies: Golden60.harmonyPlacements(comp))
        #expect(placed.clips.contains { $0.assetID == Golden60.harmonyTake } && placed.clips.contains { $0.adtCents != 0 })
        let vocoder = try #require(songs["vocoder-60"])
        #expect(vocoder.audioTracks?.first?.vocoder?.enabled == true)
        let band = try #require(songs["players-loops-60"])
        #expect(band.sections.allSatisfy { $0.backing?.players != nil })
        #expect(Set(band.tracks.flatMap { $0.clips.compactMap(\.loopID) }) == ["fx.melody.1", "fx.beat.1"])
        #expect(band.tracks.contains { $0.guideVoice != nil })
        for project in songs.values { #expect(project.usesAudio2 || project.sections.contains { $0.backing?.players != nil }) }
    }

    private static func check(_ text: String, file: String, difference: (String, String) -> String) throws {
        let url = folder.appendingPathComponent(file + ".json")
        if writing {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            return
        }
        let stored = try String(contentsOf: url, encoding: .utf8)
        if stored != text { Issue.record("\(difference(stored, text)) (build-60 golden)") }
    }
}

// MARK: - Songs

enum Golden60 {
    static let settings = "OfflineRenderer · 48 kHz · 24 bit · tail 1 s · no dither · built-in voices (empty SampleLibrary) · integer Float32 takes and harmony render (Golden60)"

    struct Song { let name: String; let project: Project }
    struct Render { let name: String; let project: Project; let range: Range<Int> }

    static func id(_ salt: UInt8, _ kind: UInt8, _ index: Int) -> UUID {
        UUID(uuid: (0x60, salt, kind, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, UInt8(index >> 8), UInt8(index & 0xFF)))
    }

    /// MIDI and audio track ids from the song's salt, so the feel's dice and the double's seeds repeat.
    static func pin(_ project: inout Project, salt: UInt8) {
        for index in project.tracks.indices { project.tracks[index].id = id(salt, 1, index) }
        for index in (project.audioTracks ?? []).indices { project.audioTracks![index].id = id(salt, 2, index) }
    }

    /// Clip ids from the salt (the 54 `place` makes random ones).
    static func pinClips(_ project: inout Project, salt: UInt8) {
        var count = 0
        for track in (project.audioTracks ?? []).indices {
            for clip in project.audioTracks![track].clips.indices { project.audioTracks![track].clips[clip].id = id(salt, 3, count); count += 1 }
        }
    }

    static let voiceTake = UUID(uuid: (0x60, 0xA0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))
    static let secondTake = UUID(uuid: (0x60, 0xA1, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))
    static let guitarTake = UUID(uuid: (0x60, 0xA2, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))
    static let harmonyTake = UUID(uuid: (0x60, 0xA3, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, 1))

    /// Vocal chains, an instrument chain with a delay send, live tune on and off, the studio on.
    static func vocalChain() throws -> Project {
        var project = Project.demo()
        let take = try record(voiceTake), guitar = try record(guitarTake)
        let voice = try AudioTrackEditing.addTrack(named: "Voice", kind: .vocal, to: &project)
        let strum = try AudioTrackEditing.addTrack(named: "Guitar", kind: .instrument, input: .stereo, to: &project)
        let tuned = try AudioTrackEditing.addTrack(named: "Tuned", kind: .vocal, to: &project)
        let plain = try AudioTrackEditing.addTrack(named: "Tune off", kind: .vocal, to: &project)
        try AudioTrackEditing.setPreset(.pop, track: voice, in: &project)
        try AudioTrackEditing.setPreset(.radio, track: strum, in: &project)
        try AudioTrackEditing.setSends(AudioSends(room: 0.25, delay: 0.3), track: strum, in: &project)
        try AudioTrackEditing.setTune(LiveTuneSettings(enabled: true, scale: .chordTones, speed: 0.3), track: tuned, in: &project)
        try AudioTrackEditing.setTune(LiveTuneSettings(), track: plain, in: &project)
        _ = try AudioTrackEditing.place(take, on: voice, at: 0, latency: 0.01, in: &project)
        _ = try AudioTrackEditing.place(guitar, on: strum, at: barTicks, latency: 0, in: &project)
        _ = try AudioTrackEditing.place(take, on: tuned, at: 2 * barTicks, latency: 0, in: &project)
        _ = try AudioTrackEditing.place(take, on: plain, at: barTicks + 960, latency: 0, in: &project)
        AudioTrackEditing.setMix(voice, gain: -4, pan: -0.2, in: &project)
        AudioTrackEditing.setMix(strum, gain: -8, pan: 0.5, in: &project)
        AudioTrackEditing.setMix(plain, gain: -10, in: &project)
        project.studioMix = StudioMix(room: .little, glue: true)
        project.masterFX = MasterFX(limiter: true)
        pin(&project, salt: 1)
        pinClips(&project, salt: 1)
        return project
    }

    /// A comp of two takes with a crossfade, sung notes, a harmony line and an artificial double.
    static func compHarmony() throws -> Project {
        var project = Project.demo()
        let first = try record(voiceTake), second = try record(secondTake)
        let voice = try AudioTrackEditing.addTrack(named: "Lead", kind: .vocal, to: &project)
        project.audioAssets = [first, second]
        let one = TakeRef(id: id(2, 4, 0), assetID: voiceTake, offset: 0, number: 1)
        let two = TakeRef(id: id(2, 4, 1), assetID: secondTake, offset: 0.25, number: 2)
        let comp = [CompSegment(start: 0, end: barTicks, take: one.id), CompSegment(start: barTicks, end: 2 * barTicks, take: two.id)]
        project.audioTracks![0].takeGroups = [TakeGroup(id: id(2, 5, 0), start: 0, length: 2 * barTicks, takes: [one, two], comp: comp, crossfadeMs: 20)]
        var tail = AudioClip(assetID: voiceTake, start: 2 * barTicks, offset: 0.5, duration: 2.5)
        tail.gain = -2; tail.fadeOut = 0.3; tail.id = id(2, 3, 0)
        project.audioTracks![0].clips = [tail]
        let pitches: [Double] = [64, 67, 65, 64, 62, 60, 62, 64]
        let sung = pitches.enumerated().map { index, pitch in
            SungNote(id: id(2, 6, index), onset: 0.1 + Double(index) * 0.5, duration: 0.42, pitch: pitch, confidence: 0.9)
        }
        project.voiceTakes = [VoiceTakeData(assetID: voiceTake, analysisVersion: 1, notes: sung)]
        AudioTrackEditing.normalize(&project)
        _ = try HarmonyWriter.addLine(.thirdAbove, track: voice, to: &project)
        project.audioTracks![0].harmonies![0].id = id(2, 7, 0)
        for index in project.audioTracks![0].harmonies![0].notes.indices { project.audioTracks![0].harmonies![0].notes[index].id = id(2, 8, index) }
        try AudioTrackEditing.setDouble(DoubleSettings(mode: .artificial, cents: 12, delayMs: 22, width: 0.8, gainDB: -6), track: voice, in: &project)
        AudioTrackEditing.setMix(voice, gain: -5, in: &project)
        pin(&project, salt: 2)
        return project
    }

    /// An instrument audio track through the vocoder, carried by the song's chords.
    static func vocoder() throws -> Project {
        var project = Project.demo()
        let take = try record(guitarTake)
        let track = try AudioTrackEditing.addTrack(named: "Robot", kind: .instrument, to: &project)
        _ = try AudioTrackEditing.place(take, on: track, at: 0, latency: 0, in: &project)
        _ = try AudioTrackEditing.place(take, on: track, at: 2 * barTicks, latency: 0, in: &project)
        project.audioTracks![0].vocoder = VocoderSettings(enabled: true, kind: .vocoder, carrier: .chords, sound: .warmPad)
        AudioTrackEditing.normalize(&project)
        pin(&project, salt: 3)
        pinClips(&project, salt: 3)
        return project
    }

    /// Session players on every part, two fixture loops and the guide voice on the melody.
    static func playersLoops() throws -> Project {
        var project = Project.demo()
        try project.addMelody(name: "Voice")
        pin(&project, salt: 4)
        SessionPlayers.turnOn(in: &project)
        let library = LoopLibrary.fixture
        let melody = try require60(library.loops.first { $0.id == "fx.melody.1" })
        let beat = try require60(library.loops.first { $0.id == "fx.beat.1" })
        let lead = project.tracks[project.tracks.count - 1].id
        try LoopLibrary.insert(melody, LoopInsertion(bar: 0, target: .track(lead)), in: &project)
        try LoopLibrary.insert(beat, LoopInsertion(bar: 2), in: &project)
        let index = try require60(project.tracks.firstIndex { $0.id == lead })
        project.tracks[index].guideVoice = GuideVoiceSettings()
        pin(&project, salt: 4)
        return project
    }

    /// Every song uses build-60 features; none uses a build-61 field. Validated.
    static func songs() throws -> [Song] {
        let songs = [Song(name: "vocal-chain-60", project: try vocalChain()), Song(name: "comp-harmony-60", project: try compHarmony()),
                     Song(name: "vocoder-60", project: try vocoder()), Song(name: "players-loops-60", project: try playersLoops())]
        for song in songs { try song.project.validate() }
        return songs
    }

    static func renders() throws -> [Render] {
        let songs = try songs()
        func song(_ name: String) throws -> Project { try require60(songs.first { $0.name == name }?.project) }
        return [
            Render(name: "vocal-chain-60", project: try song("vocal-chain-60"), range: 0..<4 * barTicks),
            Render(name: "comp-harmony-60", project: try song("comp-harmony-60"), range: 0..<4 * barTicks),
            // A range export from the middle: the comp seam, the harmony and the double are cut like clips.
            Render(name: "comp-harmony-60-range", project: try song("comp-harmony-60"), range: barTicks + 480..<3 * barTicks),
            Render(name: "vocoder-60", project: try song("vocoder-60"), range: 0..<4 * barTicks),
            Render(name: "players-loops-60", project: try song("players-loops-60"), range: 0..<4 * barTicks),
        ]
    }

    /// Where the comp song's harmony line plays (its render starts at the song's start).
    static func harmonyPlacements(_ project: Project) -> [UUID: VocalExtras.HarmonyRender] {
        guard let line = project.audioTracks?.first?.harmonies?.first else { return [:] }
        return [line.id: VocalExtras.HarmonyRender(takeID: harmonyTake, startTick: 0, seconds: 2)]
    }

    /// The takes a song plays: the integer takes, and the harmony render where the song has a line.
    static func takes(for project: Project) throws -> any AudioTakeSource {
        var library = AudioTakeLibrary()
        for id in [voiceTake, secondTake, guitarTake] {
            let take = samples(id)
            let read = try AudioTakeReader.samples(AudioTakeReader.caf(take.samples, rate: take.rate))
            guard read.samples == take.samples else { throw SampleError.invalid }
            library.insert(id, samples: take.samples, rate: take.rate)
        }
        let placements = harmonyPlacements(project)
        guard !placements.isEmpty else { return library }
        let render = samples(harmonyTake)
        return TunedTakeSource(base: library, extra: [harmonyTake: TunedTake(samples: render.samples, rate: render.rate)], harmonies: placements)
    }

    static func render(_ project: Project, range: Range<Int>, takes: any AudioTakeSource) async throws -> GoldenAudio.Result {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grilla-golden60-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings = WAVSettings(sampleRate: 48000, bitDepth: 24, tailSeconds: 1, dither: false)
        let receipt = try await OfflineRenderer.render(project, to: url, settings: settings, range: range, takes: takes)
        let data = try Data(contentsOf: url)
        return GoldenAudio.Result(frames: receipt.frames, sha256: try AssetIntegrity.sha256(data), envelope: GoldenAudio.envelope(data))
    }

    // MARK: Takes (integer arithmetic only, exact in Float32)

    /// Integer waves, every value k / 8192: a sung-like triangle (5 s), a second take (5 s), a strummed saw
    /// at 44.1 kHz (3 s) and the harmony render (2 s).
    static func samples(_ id: UUID) -> (samples: [Float], rate: Double) {
        switch id {
        case secondTake: return (wave(frames: 240_000, period: 196, amplitude: 2_200, attack: 600, saw: false), 48_000)
        case guitarTake: return (wave(frames: 132_300, period: 167, amplitude: 2_600, attack: 220, saw: true), 44_100)
        case harmonyTake: return (wave(frames: 96_000, period: 174, amplitude: 1_600, attack: 900, saw: false), 48_000)
        default: return (wave(frames: 240_000, period: 218, amplitude: 2_400, attack: 480, saw: false), 48_000)
        }
    }

    static func wave(frames: Int, period: Int, amplitude: Int, attack: Int, saw: Bool) -> [Float] {
        (0..<frames).map { frame in
            let phase = frame % period, half = period / 2
            let triangle = phase < half ? 4 * phase * amplitude / period - amplitude : 3 * amplitude - 4 * phase * amplitude / period
            let value = saw ? 2 * phase * amplitude / period - amplitude : triangle
            let envelope = frame < attack ? frame * 64 / attack : 64 - (frame - attack) * 48 / (frames - attack)
            return Float(value * envelope / 64) / 8_192
        }
    }

    static func record(_ id: UUID) throws -> AudioAssetRecord {
        let take = samples(id)
        let data = AudioTakeReader.caf(take.samples, rate: take.rate)
        return AudioAssetRecord(id: id, sha256: try AssetIntegrity.sha256(data), byteCount: data.count, sampleRate: take.rate,
                                duration: Double(take.samples.count) / take.rate, origin: .syntheticFixture)
    }
}

/// `#require` for helpers outside a test body.
private func require60<T>(_ value: T?) throws -> T {
    guard let value else { throw MusicError.invalidProject }
    return value
}
