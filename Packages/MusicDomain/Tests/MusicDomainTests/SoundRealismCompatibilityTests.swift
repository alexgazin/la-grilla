import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 58 · Step 0 goldens, taken on build-57 code before any sound-realism change.
///
/// A song whose build-58 fields are all nil (feel, studio mix, strum hand, studio sound) must keep
/// byte-identical `Compiler.notes` and a byte-identical WAV export. The fixtures live in
/// `Fixtures/Build57Golden/`:
/// - `<group>.json`: the compiled notes of each project, one `[tick, duration, pitch, velocity,
///   track, pad, instrument]` row per note (plus the lyric when there is one), sorted by every field;
/// - `audio.json`: SHA-256 of the 24-bit WAV that `OfflineRenderer` writes, per platform
///   (`linux-x86_64`, `macos-arm64`…), and a coarse loudness envelope checked on every platform.
///
/// Regenerate only after an intended change: `GRILLA_WRITE_GOLDENS=1 swift test --filter SoundRealismCompatibility`.
/// Writing keeps the WAV hashes of other platforms, so a Mac run can add its own.
@Suite(.serialized) struct SoundRealismCompatibilityTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Build57Golden")
    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardizedFileURL
    static var writing: Bool { ProcessInfo.processInfo.environment["GRILLA_WRITE_GOLDENS"] == "1" }

    // MARK: Notes

    @Test func compiledNotesMatchTheBuild57Goldens() throws {
        let groups: [(file: String, projects: [(String, Project)])] = [
            ("demo", [("demo", Project.demo())]),
            ("templates", try GoldenSongs.templates()),
            ("backing-matrix", try GoldenSongs.backingMatrix()),
            ("handpan-57", [("handpan-57", try GoldenSongs.handpan())]),
            ("load-fixtures", try GoldenSongs.loadFixtures(Self.repository)),
        ]
        for group in groups {
            let text = GoldenNotes.text(group.projects.map { name, project in (name, Compiler.notes(project)) })
            let url = Self.folder.appendingPathComponent(group.file + ".json")
            if Self.writing {
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try Data(text.utf8).write(to: url)
                continue
            }
            let stored = try String(contentsOf: url, encoding: .utf8)
            if stored != text { Issue.record("\(GoldenNotes.difference(stored, text, file: group.file))") }
        }
    }

    // MARK: Audio

    @Test func wavExportsMatchTheBuild57Goldens() async throws {
        let renders = try GoldenSongs.audioRenders(Self.repository)
        let url = Self.folder.appendingPathComponent("audio.json")
        var manifest = (try? GoldenAudio.Manifest.read(url)) ?? GoldenAudio.Manifest()
        if !Self.writing { #expect(!manifest.renders.isEmpty, "audio.json is missing; run with GRILLA_WRITE_GOLDENS=1") }
        let platform = GoldenAudio.platform
        for render in renders {
            let result = try await GoldenAudio.render(render.project, range: render.range, name: render.name)
            if Self.writing {
                var entry = manifest.renders[render.name] ?? GoldenAudio.Entry(range: [render.range.lowerBound, render.range.upperBound], frames: result.frames, sha256: [:], envelope: [])
                if entry.frames != result.frames || entry.range != [render.range.lowerBound, render.range.upperBound] { entry.sha256 = [:] }
                entry.range = [render.range.lowerBound, render.range.upperBound]; entry.frames = result.frames
                entry.sha256[platform] = result.sha256; entry.envelope = result.envelope
                manifest.renders[render.name] = entry
                continue
            }
            guard let entry = manifest.renders[render.name] else { Issue.record("No audio golden for \(render.name)"); continue }
            #expect(entry.frames == result.frames, "\(render.name): frame count")
            if let expected = entry.sha256[platform] {
                #expect(expected == result.sha256, "\(render.name): the WAV changed on \(platform)")
            }
            #expect(GoldenAudio.envelopesMatch(entry.envelope, result.envelope), "\(render.name): the loudness envelope changed")
        }
        if Self.writing { try manifest.write(url) }
    }
}

// MARK: - Golden songs

/// Projects built only from deterministic inputs (no random UUID reaches the compiled notes: no
/// step chance anywhere), so the same code always compiles the same notes.
enum GoldenSongs {
    /// Every `ProjectTemplate`, in a major and a minor key.
    static func templates() throws -> [(String, Project)] {
        try ProjectTemplate.allCases.flatMap { template -> [(String, Project)] in
            let major = try ProjectTemplates.make(name: "Golden", bpm: 120, root: 0, minor: false, bars: 8, template: template)
            let minor = try ProjectTemplates.make(name: "Golden", bpm: 84, root: 9, minor: true, bars: 8, template: template)
            return [("\(template.rawValue)-C-major", major), ("\(template.rawValue)-A-minor", minor)]
        }
    }

    /// One chord cycle with whole-bar and half-bar chords, a seventh, a slash chord and an inversion.
    static func cycle() throws -> Project {
        var project = Project(name: "Golden cycle", bars: 4)
        project.tracks.append(Track(role: .bass))
        let slots: [BackingEditor.ChordSlot] = [
            .init(Chord(root: 0), beats: 4), .init(Chord(root: 9, quality: .m7), beats: 4),
            .init(Chord(root: 5), beats: 2), .init(Chord(root: 7, slashBass: 11), beats: 2),
            .init(Chord(root: 4, quality: .minor, inversion: 1), beats: 2), .init(Chord(root: 9, quality: .minor), beats: 2),
        ]
        try BackingEditor.writeChords(slots, sectionID: project.sections[0].id, fill: false, in: &project)
        return project
    }

    static func demoDrums(_ project: inout Project) {
        let drums = project.tracks[1].clips[0].patternID
        guard let index = project.patterns.firstIndex(where: { $0.id == drums }) else { return }
        for bar in 0..<4 {
            for tick in [0, 1920] { project.patterns[index].drums.append(DrumEvent(tick: bar * barTicks + tick, pad: 0)) }
            for tick in [960, 2880] { project.patterns[index].drums.append(DrumEvent(tick: bar * barTicks + tick, pad: 1)) }
            for tick in stride(from: 0, to: barTicks, by: 240) { project.patterns[index].drums.append(DrumEvent(tick: bar * barTicks + tick, pad: 2, velocity: tick % 480 == 0 ? 72 : 40)) }
        }
    }

    /// 8 textures × 7 bass styles at the written energy, plus calm and dense versions of every
    /// texture (with eighths in the bass) and of every bass style (with held chords), over drums.
    static func backingMatrix() throws -> [(String, Project)] {
        let base = try cycle()
        var result: [(String, Project)] = []
        func make(_ texture: ChordTexture, _ bass: BassStyle, _ energy: SectionEnergy, drums: Bool) throws -> (String, Project) {
            var project = base
            if drums { demoDrums(&project) }
            try BackingEditor.update([project.sections[0].id], in: &project) { backing in
                backing.texture = texture == .sustain ? nil : texture
                backing.bass = bass
                backing.energy = energy == .normal ? nil : energy
            }
            try project.validate()
            return ("\(texture.rawValue)·\(bass.rawValue)·\(energy.rawValue)", project)
        }
        for texture in ChordTexture.allCases { for bass in BassStyle.allCases { result.append(try make(texture, bass, .normal, drums: false)) } }
        for energy in [SectionEnergy.calm, .dense] {
            for texture in ChordTexture.allCases { result.append(try make(texture, .eighths, energy, drums: true)) }
            for bass in BassStyle.allCases { result.append(try make(.sustain, bass, energy, drums: true)) }
        }
        return result
    }

    /// A build-57 song: D Kurd handpan scale, the handpan ripple with a low ostinato, calm and dense
    /// parts, a ready acoustic beat, a melody, transitions (fill and crash, a band stop, a sweep),
    /// a reverb send, the hall space and the limiter.
    static func handpan() throws -> Project {
        var project = Project(name: "Golden handpan", bars: 4)
        project.bpm = 90; project.keyRoot = 2; project.minor = true
        guard let kurd = ScaleCatalog.kind("kurd") else { throw MusicError.invalidProject }
        project.scale = kurd.pitchSet()
        project.sections[0].name = "Intro"
        try SectionEditing.append(name: "Verse", bars: 4, to: &project)
        try SectionEditing.append(name: "Chorus", bars: 4, to: &project)
        let progressions: [[BackingEditor.ChordSlot]] = [
            [.init(Chord(root: 2, quality: .minor), beats: 8), .init(Chord(root: 10), beats: 8)],
            [.init(Chord(root: 2, quality: .minor), beats: 4), .init(Chord(root: 0), beats: 4), .init(Chord(root: 10), beats: 4), .init(Chord(root: 9, quality: .minor), beats: 4)],
            [.init(Chord(root: 7, quality: .minor), beats: 4), .init(Chord(root: 5), beats: 4), .init(Chord(root: 0), beats: 2), .init(Chord(root: 9, quality: .minor), beats: 2), .init(Chord(root: 2, quality: .minor), beats: 4)],
        ]
        for (index, slots) in progressions.enumerated() {
            try BackingEditor.writeChords(slots, sectionID: project.sections[index].id, fill: true, in: &project)
        }
        let ids = project.sections.map(\.id)
        try BackingEditor.update(ids, in: &project) { backing in backing.texture = .handpan; backing.bass = .ostinato }
        try BackingEditor.update([ids[0]], in: &project) { backing in backing.energy = .calm }
        try BackingEditor.update([ids[2]], in: &project) { backing in backing.energy = .dense }
        guard let beat = BeatPreset.preset("acoustic-handpan-pulse") else { throw MusicError.invalidProject }
        // Build 57's golden kit: the beat's recorded kit (61) would change the WAV.
        try BackingEditor.placeRhythm(beat, at: .init(sectionID: ids[1]), in: &project, recordedKit: false)
        try BackingEditor.placeRhythm(beat, at: .init(sectionID: ids[2]), in: &project, recordedKit: false)
        project.sections[0].transition = SectionTransition(fill: .snare, beats: 2, crash: true)
        project.sections[1].transition = SectionTransition(beats: 1, stop: .band)
        project.sections[2].transition = SectionTransition(sweep: .down)
        try project.addMelody(name: "Handpan line")
        let melody = project.tracks.count - 1
        let line = [62, 65, 69, 70, 69, 65, 64, 62]
        for clip in project.tracks[melody].clips {
            guard let index = project.patterns.firstIndex(where: { $0.id == clip.patternID }) else { continue }
            project.patterns[index].notes = line.enumerated().map { step, pitch in
                NoteEvent(tick: step * 2 * ppq % clip.length, duration: ppq, pitch: pitch, velocity: 70 + step * 4)
            }
        }
        project.tracks[0].dynamics = TrackDynamics(reverbSend: 0.3)
        project.masterFX = MasterFX(limiter: true, space: .hall)
        try project.validate()
        return project
    }

    /// The committed 64-bar load fixtures (docs/release/fixtures), when they decode here.
    static func loadFixtures(_ repository: URL) throws -> [(String, Project)] {
        try (1...3).map { level in
            let url = repository.appendingPathComponent("docs/release/fixtures/load-P\(level).grillapack")
            return ("load-P\(level)", try PortableProject.decode(Data(contentsOf: url), asCopy: false))
        }
    }

    struct Render { let name: String; let project: Project; let range: Range<Int> }

    /// A few short WAV renders: the demo, the minor starter, two matrix cells, the handpan song across its
    /// first transition, and the first bars of load-P1.
    static func audioRenders(_ repository: URL) throws -> [Render] {
        let matrix = try backingMatrix()
        func cell(_ name: String) throws -> Project {
            guard let project = matrix.first(where: { $0.0 == name })?.1 else { throw MusicError.invalidProject }
            return project
        }
        let starter = try ProjectTemplates.make(name: "Golden", bpm: 84, root: 9, minor: true, bars: 8, template: .starter)
        let load = try loadFixtures(repository)[0].1
        return [
            Render(name: "demo", project: Project.demo(), range: 0..<4 * barTicks),
            Render(name: "starter-A-minor", project: starter, range: 0..<4 * barTicks),
            Render(name: "strum·walking·normal", project: try cell("strum·walking·normal"), range: 0..<4 * barTicks),
            Render(name: "arpeggio·eighths·dense", project: try cell("arpeggio·eighths·dense"), range: 0..<4 * barTicks),
            Render(name: "handpan-57", project: try handpan(), range: 2 * barTicks..<8 * barTicks),
            Render(name: "load-P1", project: load, range: 0..<4 * barTicks),
        ]
    }
}

// MARK: - Notes text

enum GoldenNotes {
    static func row(_ note: CompiledNote) -> String {
        var row = "[\(note.tick),\(note.duration),\(note.pitch),\(note.velocity),\(note.track),\(note.pad),\(note.instrument)"
        if let lyric = note.lyric, let data = try? JSONEncoder().encode(lyric) { row += "," + String(decoding: data, as: UTF8.self) }
        return row + "]"
    }

    /// Sorted by every field, so the order Compiler happens to produce for equal ticks and
    /// pitches does not matter.
    static func canonical(_ notes: [CompiledNote]) -> [CompiledNote] {
        notes.sorted { a, b in
            let left = [a.tick, a.pitch, a.track, a.pad, a.instrument, a.duration, a.velocity]
            let right = [b.tick, b.pitch, b.track, b.pad, b.instrument, b.duration, b.velocity]
            if left != right { return left.lexicographicallyPrecedes(right) }
            return (a.lyric ?? "") < (b.lyric ?? "")
        }
    }

    static func text(_ projects: [(String, [CompiledNote])]) -> String {
        var lines = ["{"]
        for (index, entry) in projects.enumerated() {
            let rows = canonical(entry.1).map(row)
            let name = String(decoding: (try? JSONEncoder().encode(entry.0)) ?? Data(), as: UTF8.self)
            lines.append("\(name): {\"count\": \(rows.count), \"notes\": [")
            for (position, row) in rows.enumerated() { lines.append(row + (position + 1 < rows.count ? "," : "")) }
            lines.append("]}" + (index + 1 < projects.count ? "," : ""))
        }
        lines.append("}")
        return lines.joined(separator: "\n") + "\n"
    }

    static func difference(_ stored: String, _ actual: String, file: String) -> String {
        let a = stored.split(separator: "\n", omittingEmptySubsequences: false), b = actual.split(separator: "\n", omittingEmptySubsequences: false)
        let first = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(a.count, b.count)
        let context = first < a.count ? String(a[first]) : "(end)"
        let now = first < b.count ? String(b[first]) : "(end)"
        return "\(file).json: compiled notes differ from build 57 at line \(first + 1): golden \(context), now \(now) (\(a.count) vs \(b.count) lines)"
    }
}

// MARK: - Audio

enum GoldenAudio {
    static var platform: String {
        #if os(Linux)
        let os = "linux"
        #elseif os(macOS)
        let os = "macos"
        #else
        let os = "other"
        #endif
        #if arch(x86_64)
        return os + "-x86_64"
        #elseif arch(arm64)
        return os + "-arm64"
        #else
        return os + "-other"
        #endif
    }

    struct Entry: Codable, Equatable {
        var range: [Int]
        var frames: Int
        /// Exact WAV bytes per platform: floating point differs slightly between CPUs and math libraries.
        var sha256: [String: String]
        /// RMS of each 100 ms block of the 24-bit output (both channels), for every platform.
        var envelope: [Double]
    }

    struct Manifest: Codable, Equatable {
        var settings = "OfflineRenderer · 48 kHz · 24 bit · tail 1 s · no dither · built-in voices (empty SampleLibrary)"
        var renders: [String: Entry] = [:]
        static func read(_ url: URL) throws -> Manifest { try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url)) }
        func write(_ url: URL) throws {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (encoder.encode(self) + Data("\n".utf8)).write(to: url)
        }
    }

    struct Result { let frames: Int; let sha256: String; let envelope: [Double] }

    static func render(_ project: Project, range: Range<Int>, name: String) async throws -> Result {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grilla-golden-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings = WAVSettings(sampleRate: 48000, bitDepth: 24, tailSeconds: 1, dither: false)
        let receipt = try await OfflineRenderer.render(project, to: url, settings: settings, range: range)
        let data = try Data(contentsOf: url)
        return Result(frames: receipt.frames, sha256: try AssetIntegrity.sha256(data), envelope: envelope(data))
    }

    /// Block RMS of a 24-bit stereo WAV with the plain 44-byte header the renderer writes.
    static func envelope(_ data: Data, block: Int = 4800) -> [Double] {
        let bytes = [UInt8](data.dropFirst(44))
        let frames = bytes.count / 6
        var result: [Double] = []
        var start = 0
        while start < frames {
            let end = min(frames, start + block)
            var sum = 0.0
            for frame in start..<end {
                for channel in 0..<2 {
                    let offset = frame * 6 + channel * 3
                    let low = Int32(bytes[offset]), middle = Int32(bytes[offset + 1]) << 8, high = Int32(bytes[offset + 2]) << 16
                    let raw = low | middle | high
                    let value = Double((raw << 8) >> 8) / 8_388_607
                    sum += value * value
                }
            }
            let rms = (sum / Double(2 * (end - start))).squareRoot()
            result.append((rms * 100_000).rounded() / 100_000)
            start = end
        }
        return result
    }

    /// Generous enough for floating-point differences between platforms (≈1e-6), tight enough for
    /// any audible change (a 0.1 dB level change is 1.2 %).
    static func envelopesMatch(_ golden: [Double], _ actual: [Double]) -> Bool {
        golden.count == actual.count && zip(golden, actual).allSatisfy { expected, value in
            abs(expected - value) <= 2e-4 + 0.01 * max(expected, value)
        }
    }
}

// MARK: - 58 · The data contract

struct SoundRealismContractTests {
    static let keys58 = ["\"feel\"", "\"studioMix\"", "\"strumHand\"", "\"studioSound\""]

    /// A song using every field of the contract.
    static func song58() throws -> Project {
        var project = try GoldenSongs.handpan()
        project.license = "cc-by"
        project.feel = .loose
        project.studioMix = StudioMix(room: .spacious, glue: false)
        project.sections[1].backing?.feel = FeelLevel.none
        project.sections[2].backing?.strumHand = .lazy
        project.tracks[0].studioSound = "piano-v2"
        try project.validate()
        return project
    }

    @Test func classicSongsSaveWithoutBuild58Keys() throws {
        for project in [Project.demo(), try GoldenSongs.handpan(), try GoldenSongs.cycle()] {
            #expect(project.isClassicSound && !project.playsWithFeel)
            let json = String(decoding: try JSONEncoder().encode(project), as: UTF8.self)
            #expect(Self.keys58.allSatisfy { !json.contains($0) }, "A classic song's JSON has no 58 keys")
            let reopened = try PortableProject.decode(try PortableProject.data(project), asCopy: false)
            #expect(reopened == project && reopened.schemaVersion == 15)
        }
        var licensed = try GoldenSongs.handpan()
        licensed.license = "cc-by"
        let payload = try RemixLink.payload(licensed, author: nil)
        let packed = try #require(Base64URL.decode(payload)).dropFirst()
        let json = String(decoding: try #require(LZW.decode(Array(packed))), as: UTF8.self)
        let shortKeys = ["\"fe\"", "\"sm\"", "\"ss\""]
        #expect((shortKeys + Self.keys58).allSatisfy { !json.contains($0) }, "A classic song's remix link has no 58 keys")
    }

    @Test func build58FieldsRoundTripThroughFilesLinksAndMerges() throws {
        let project = try Self.song58()
        #expect(!project.isClassicSound && project.playsWithFeel)
        #expect(project.resolvedFeel(for: project.sections[0]) == .loose)
        #expect(project.resolvedFeel(for: project.sections[1]) == FeelLevel.none)
        #expect(project.sections[2].backing?.resolvedStrumHand == .lazy && SectionBacking().resolvedStrumHand == .normal)
        let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(decoded == project)
        #expect(try PortableProject.decode(try PortableProject.data(project), asCopy: false) == project)
        let remix = try RemixLink.project(from: try RemixLink.payload(project, author: "A"))
        #expect(remix.feel == .loose && remix.studioMix == project.studioMix && remix.tracks[0].studioSound == "piano-v2")
        #expect(remix.sections.map(\.backing) == project.sections.map(\.backing))
        var base = project
        base.feel = nil
        base.studioMix = nil
        base.tracks[0].studioSound = nil
        base.sections[1].backing?.feel = nil
        base.sections[2].backing?.strumHand = nil
        #expect(base.isClassicSound)
        let merged = try ProjectMerge.merge(base: base, mine: base, theirs: project).project
        #expect(merged.feel == .loose && merged.studioMix == project.studioMix && merged.tracks[0].studioSound == "piano-v2")
    }

    @Test func aPartsOwnFeelOrHandIsStoredAndStudioSoundIdsAreChecked() throws {
        #expect(SectionBacking(feel: .light).stored != nil && SectionBacking(strumHand: .tight).stored != nil && SectionBacking().stored == nil)
        var project = Project.demo()
        project.tracks[0].studioSound = "steel-guitar-v9"
        try project.validate()
        for bad in ["", "Piano V2", "piano/v2", String(repeating: "a", count: 65)] {
            project.tracks[0].studioSound = bad
            #expect(throws: MusicError.self) { try project.validate() }
        }
    }

    @Test func theCacheRecompilesForFeelTempoAndHandpanLayout() throws {
        var cache = MusicCompilationCache()
        var project = try GoldenSongs.handpan()
        _ = cache.notes(project)
        project.bpm = 100
        _ = cache.notes(project)
        #expect(cache.compileCount == 1, "Without a feel the tempo does not change the notes")
        project.feel = .natural
        _ = cache.notes(project)
        project.bpm = 110
        _ = cache.notes(project)
        #expect(cache.compileCount == 3, "The feel and then the tempo under a feel recompile")
        project.feel = nil
        project.sections[0].backing?.feel = .loose
        _ = cache.notes(project)
        project.bpm = 96
        _ = cache.notes(project)
        project.sections[2].backing?.strumHand = .tight
        _ = cache.notes(project)
        #expect(cache.compileCount == 6, "A part's feel, the tempo under it and the strum hand recompile")
        project.keyRoot = 4
        _ = cache.notes(project)
        project.scale = ScaleCatalog.kind("pygmy")?.pitchSet()
        _ = cache.notes(project)
        #expect(cache.compileCount == 8, "Key and handpan layout reach the ripple through instrumentPitches")
    }

    @Test func theBackingPlanCarriesFeelAndHandWithoutNumericSchemaBounds() throws {
        let old = #"{"name":"Verse","bars":4,"chords":[{"symbol":"C","beats":4}],"rhythm":"none","bass":"held","texture":"strum","energy":"normal"}"#
        let part = try JSONDecoder().decode(BackingPlan.Part.self, from: Data(old.utf8))
        #expect(part.feel == nil && part.strumHand == nil, "Plans written before 58 still read")
        let new = old.replacingOccurrences(of: #""energy":"normal""#, with: #""energy":"normal","feel":"loose","strumHand":"lazy""#)
        let part58 = try JSONDecoder().decode(BackingPlan.Part.self, from: Data(new.utf8))
        #expect(part58.feel == "loose" && part58.strumHand == "lazy")
        let schema = try #require(ClaudeBacking.planSchema.foundation as? [String: Any])
        let sections = (schema["properties"] as? [String: Any])?["sections"] as? [String: Any]
        let item = sections?["items"] as? [String: Any] ?? [:]
        let properties = item["properties"] as? [String: Any] ?? [:]
        #expect((properties["feel"] as? [String: Any])?["enum"] as? [String] == ["none", "light", "natural", "loose"])
        #expect((properties["strumHand"] as? [String: Any])?["enum"] as? [String] == ["tight", "normal", "lazy"])
        #expect(Set(item["required"] as? [String] ?? []).isSuperset(of: ["feel", "strumHand"]))
        let text = String(decoding: try JSONSerialization.data(withJSONObject: schema), as: UTF8.self)
        for bound in ["minimum", "maximum", "exclusiveMinimum", "exclusiveMaximum", "multipleOf", "minLength", "maxLength", "minItems", "maxItems"] {
            #expect(!text.contains("\"\(bound)\""), "No numeric bounds in the schema: \(bound)")
        }
    }

    @Test func theStudioMixIsAMixEditAndNewSongDefaultsFillIt() throws {
        var history = History()
        var project = Project.demo()
        try history.applyMix(&project) { song in
            song.studioMix = StudioMix(room: .dry, glue: true)
            var fx = song.masterFX ?? MasterFX()
            fx.limiter = true
            song.masterFX = fx
        }
        #expect(project.studioMix?.room == .dry && project.masterFX?.limiter == true)
        history.undo(&project)
        #expect(project.studioMix == nil, "One Undo brings the previous sound back")
        var fresh = Project.demo()
        SoundDefaults(studioMix: true, feel: .natural).apply(to: &fresh, genre: nil)
        #expect(fresh.feel == .natural && fresh.studioMix != nil && fresh.masterFX?.limiter == true)
        var plain = Project.demo()
        SoundDefaults(studioMix: false, feel: FeelLevel.none, instruments: false).apply(to: &plain, genre: nil)
        #expect(plain.isClassicSound && plain.masterFX == nil, "On the grid, no studio and no recorded instruments leave a new song classic")
        let suite = "grilla.sound-defaults.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(SoundDefaults.load(from: defaults) == SoundDefaults())
        let custom = SoundDefaults(studioMix: false, feel: .loose, touchStrength: false)
        custom.save(to: defaults)
        #expect(SoundDefaults.load(from: defaults) == custom)
    }

    @Test func theKernelWrappersAcceptTheContract() throws {
        let kernel = try #require(lg_create(48000))
        defer { lg_destroy(kernel) }
        #expect(SoundKernel.trackFeel(kernel, Array(repeating: LGTrackFeel(), count: 8)))
        #expect(SoundKernel.trackFeel(kernel, []))
        #expect(!SoundKernel.trackFeel(kernel, Array(repeating: LGTrackFeel(), count: 9)))
        #expect(SoundKernel.glue(kernel, enabled: true) && SoundKernel.glue(kernel, enabled: false))
        #expect(Project.demo().applyFeel(to: kernel, seedOrigin: 0))
        let zones = [LGSampleZone2(pitch: 60, velocityTop: 127, variant: 0, offset: 0, frames: 1024, loopStart: 0)]
        lg_sample_release(SoundKernel.sampleBankV2(rate: 32000, zones: zones, pcm: Array(repeating: 0, count: 1024), ringsOut: true))
        #expect(SoundKernel.sampleBankV2(rate: 32000, zones: [], pcm: [0], ringsOut: false) == nil)
    }

    @Test func feelHandAndRoomTitlesHaveTheirOwnKeys() {
        #expect(FeelLevel.allCases.map(\.title) == ["On the grid", "Light", "Natural", "Loose"])
        #expect(FeelLevel.allCases.map(\.titleKey) == ["On the grid", "feel.light", "feel.natural", "Loose"])
        #expect(StrumHand.allCases.map(\.titleKey) == ["Tight", "strum-hand.normal", "Lazy"])
        #expect(StudioRoom.allCases.map(\.title) == ["Dry", "A little", "Spacious"])
    }
}
