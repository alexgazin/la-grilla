import Testing
import Foundation
@testable import MusicDomain

/// 60 · Loops from notes (group R, architect A8 and B2): the shipped CC0 library loads and searches
/// in well under 100 ms, every loop is in scale and in meter, loops insert into all 12 keys and the 9
/// handpans as editable notes with a credit, chord loops write chords only into empty bars, and the
/// generator writes the same bytes again.
@Suite struct LoopLibraryTests {
    static var folder: URL { SoundRealismCompatibilityTests.repository.appendingPathComponent("Resources/Loops") }
    static func shipped() throws -> LoopLibrary { try LoopLibrary.decode(Data(contentsOf: folder.appendingPathComponent(LoopLibrary.fileName))) }

    static func song(root: Int = 2, minor: Bool = true, bars: Int = 8, scale: ScaleKind? = nil) -> Project {
        var project = Project(name: "Loops", bars: bars)
        project.bpm = 92; project.keyRoot = root; project.minor = minor; project.scale = scale?.pitchSet()
        project.tracks.append(Track(role: .bass))
        return project
    }

    @Test func theShippedLibraryIsCC0AndComplete() throws {
        let library = try Self.shipped()
        #expect(library.license == "CC0-1.0" && library.version == 1)
        let counts = Dictionary(grouping: library.loops, by: \.family).mapValues(\.count)
        #expect(counts[.drums] == 800 && counts[.bass] == 400 && counts[.chords] == 500 && counts[.melody] == 300)
        let size = try Data(contentsOf: Self.folder.appendingPathComponent(LoopLibrary.fileName)).count
        #expect(size < 2_500_000, "Compact JSON: \(size) bytes")
        let licence = try String(contentsOf: Self.folder.appendingPathComponent("LICENSE.txt"), encoding: .utf8)
        #expect(licence.contains("CC0 1.0 Universal"))
        // Every loop in scale (all 12 keys, major and minor, and the 9 handpans) and in meter.
        let problems = LoopLibrary.problems(library)
        #expect(problems.isEmpty, "\(problems.prefix(5))")
        #expect(LoopLibrary.problems(.fixture).isEmpty && LoopLibrary.fixture.loops.count == 12)
        #expect(Set(library.loops.compactMap(\.genre)).count >= 20, "Genres to browse")
        #expect(Set(library.loops.map(\.mode)).isSuperset(of: Set(ScaleCatalog.handpans.map(\.id))), "Loops in every handpan")
    }

    @Test func searchIsFastAndFiltersByRoleGenreTempoAndScale() throws {
        let library = try Self.shipped()
        let song = Self.song()
        var times: [TimeInterval] = []
        func timed(_ query: LoopQuery) -> [LoopEntry] {
            let started = Date()
            let found = library.search(query, project: song)
            times.append(Date().timeIntervalSince(started))
            return found
        }
        let all = timed(LoopQuery(tempo: .any, fitsSong: false))
        let chords = timed(LoopQuery(family: .chords))
        let lofi = timed(LoopQuery(text: "lofi piano", genre: nil, tempo: .any, fitsSong: false))
        let slow = timed(LoopQuery(tempo: .slow, fitsSong: false))
        _ = timed(LoopQuery(text: "funk bass", tempo: .any))
        #expect(times.sorted()[times.count / 2] < 0.1, "A search over 2,000 loops: \(times) s (debug build)")
        #expect(all.count == library.loops.count)
        #expect(!chords.isEmpty && chords.allSatisfy { $0.family == .chords && LoopLibrary.tempoMatches($0, .close, bpm: 92) })
        #expect(chords.prefix(20).allSatisfy { $0.isMinor }, "The song's mode first")
        #expect(!lofi.isEmpty && lofi.allSatisfy { $0.tags.contains("lofi") || $0.genre == .lofi })
        #expect(slow.allSatisfy { $0.middleBPM < 90 })
        #expect(library.search(LoopQuery(text: "zzzz", tempo: .any, fitsSong: false), project: song).isEmpty)
        // A pentatonic song only shows loops whose tones it has.
        let pentatonic = Self.song(root: 9, minor: true, scale: ScaleCatalog.kind("minor-pentatonic"))
        let fitting = library.search(LoopQuery(family: .melody, tempo: .any), project: pentatonic)
        #expect(!fitting.isEmpty && fitting.allSatisfy { LoopLibrary.fitsScale($0, project: pentatonic) })
        #expect(fitting.count < library.loops.filter { $0.family == .melody }.count)
        // The instrument browser's link.
        #expect(library.search(LoopQuery(tempo: .any, fitsSong: false, instrument: "rhodes"), project: song).allSatisfy { $0.instrument == "rhodes" })
    }

    @Test func loopsInsertIntoEveryKeyAndHandpan() throws {
        let library = try Self.shipped()
        let picks = LoopFamily.allCases.compactMap { family in library.loops.first { $0.family == family && $0.bars >= 2 } }
        var songs = (0..<12).flatMap { root in [Self.song(root: root, minor: false), Self.song(root: root, minor: true)] }
        songs += ScaleCatalog.handpans.map { Self.song(root: $0.usualRoot, minor: true, scale: $0) }
        for song in songs {
            for entry in picks {
                var project = song
                let result = try LoopLibrary.insert(entry, LoopInsertion(bar: 2, trackName: "Loop"), in: &project)
                try project.validate()
                let track = try #require(project.tracks.first { $0.id == result.trackID })
                #expect(track.clips.contains { $0.loopID == entry.id && $0.start == 2 * barTicks }, "The clip carries the loop's credit")
                #expect(result.bars == 2..<(2 + entry.bars))
                let index = try #require(project.tracks.firstIndex { $0.id == result.trackID })
                let notes = Compiler.notes(project).filter { $0.track == index && (2 * barTicks..<(2 + entry.bars) * barTicks).contains($0.tick) }
                #expect(!notes.isEmpty)
                if entry.family != .drums {
                    #expect(notes.allSatisfy { project.pitchClasses.contains($0.pitch % 12) }, "\(entry.id) in \(project.scaleName)")
                    #expect(result.newTrack && track.role == .melody)
                }
            }
        }
    }

    @Test func chordLoopsWriteChordsOnlyIntoEmptyBars() throws {
        let library = LoopLibrary.fixture
        let loop = try #require(library.loop("fx.chords.1"))
        var song = Self.song(root: 2, minor: true)
        // The song has chords in bars 1–2 only.
        song.patterns[0].chords = [ChordEvent(tick: 0, chord: Chord(root: 2, quality: .minor)), ChordEvent(tick: barTicks, chord: Chord(root: 7, quality: .minor))]
        #expect(LoopLibrary.emptyChordBars(0..<4, project: song) == [2, 3])
        #expect(LoopLibrary.chordClash(loop, at: 0, project: song) == 2...2, "B♭ against Gm in bar 2")
        var project = song
        let result = try LoopLibrary.insert(loop, LoopInsertion(bar: 0, takeChords: true), in: &project)
        #expect(result.wroteChords)
        let timeline = ChordTones.timeline(project)
        #expect(ChordTones.span(at: 0, in: timeline)?.chord.root == 2 && ChordTones.span(at: barTicks, in: timeline)?.chord.root == 7, "Your chords stay")
        #expect(ChordTones.span(at: 2 * barTicks, in: timeline)?.chord.root == 5 && ChordTones.span(at: 3 * barTicks, in: timeline)?.chord.root == 0, "F and C fill the empty bars")
        // Fit to your chords: every note of the loop on a tone of the song's chord.
        var fitted = song
        let placed = try LoopLibrary.insert(loop, LoopInsertion(bar: 0, fitChords: true), in: &fitted)
        let index = try #require(fitted.tracks.firstIndex { $0.id == placed.trackID })
        let notes = Compiler.notes(fitted).filter { $0.track == index && $0.tick < 2 * barTicks }
        #expect(notes.allSatisfy { note in ChordTones.pitchClasses(ChordTones.chord(at: note.tick, in: fitted)!).tones.contains(note.pitch % 12) })
        // No chords in the loop's bars of a full song: nothing written.
        var full = song
        full.patterns[0].chords = (0..<8).map { ChordEvent(tick: $0 * barTicks, chord: Chord(root: 2, quality: .minor)) }
        #expect(try LoopLibrary.insert(loop, LoopInsertion(bar: 4, takeChords: true), in: &full).wroteChords == false)
    }

    @Test func beatsTracksAndPartEnds() throws {
        let library = LoopLibrary.fixture
        var song = Self.song()
        song.sections = [MusicDomain.Section(name: "Verse", start: 0, length: 4 * barTicks), MusicDomain.Section(name: "Chorus", start: 4 * barTicks, length: 4 * barTicks)]
        // A beat replaces the drum track's bars and brings its kit only to a track without one.
        let beat = try #require(library.loop("fx.beat.2"))
        var drums = song
        let result = try LoopLibrary.insert(beat, LoopInsertion(bar: 3), in: &drums)
        #expect(result.bars == 3..<4 && result.shortened, "Two bars, one left in the verse")
        #expect(drums.tracks[1].clips.contains { $0.loopID == beat.id && $0.start == 3 * barTicks && $0.length == barTicks })
        // A second bass loop reuses the first loop's track when its bars are free.
        let bass = try #require(library.loop("fx.bass.2"))
        var twice = song
        let first = try LoopLibrary.insert(bass, LoopInsertion(bar: 0), in: &twice)
        let second = try LoopLibrary.insert(bass, LoopInsertion(bar: 4), in: &twice)
        #expect(first.newTrack && !second.newTrack && first.trackID == second.trackID)
        let third = try LoopLibrary.insert(bass, LoopInsertion(bar: 0), in: &twice)
        #expect(third.newTrack, "Taken bars: a new track")
        #expect(twice.tracks.first { $0.id == first.trackID }?.studioSound == "bass-vintage", "The loop's instrument")
        // Eight tracks: no room for a new one.
        var crowded = song
        while crowded.tracks.count < 8 { try crowded.addMelody() }
        #expect(throws: LoopError.trackLimit) { try LoopLibrary.insert(bass, LoopInsertion(bar: 0, target: .newTrack), in: &crowded) }
        // A preview plays the loop alone, in the song's key and tempo.
        let handpan = try #require(library.loop("fx.melody.2"))
        let preview = try #require(LoopLibrary.audition(handpan, project: song, fit: true))
        #expect(preview.bpm == song.bpm && preview.keyRoot == song.keyRoot && preview.length == barTicks)
        #expect(LoopLibrary.audition(beat, project: song, fit: false)?.bpm == 90)
    }

    /// The built `LoopForge` regenerates the shipped bytes (skipped when the binary is not built).
    @Test func theGeneratorWritesTheSameBytes() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [".build/debug/LoopForge", ".build/x86_64-unknown-linux-gnu/debug/LoopForge", ".build/aarch64-unknown-linux-gnu/debug/LoopForge", ".build/arm64-apple-macosx/debug/LoopForge"]
        // Beside the test bundle too, for a build with its own --scratch-path.
        let beside = CommandLine.arguments.prefix(1).map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("LoopForge") }
        guard let binary = (candidates.map { package.appendingPathComponent($0) } + beside).first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else { return }
        let process = Process()
        process.executableURL = binary
        process.arguments = ["verify", Self.folder.appendingPathComponent(LoopLibrary.fileName).path]
        let output = Pipe()
        process.standardOutput = output; process.standardError = output
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(process.terminationStatus == 0, "\(text)")
        let hash = LoopLibrary.contentHash(try Data(contentsOf: Self.folder.appendingPathComponent(LoopLibrary.fileName)))
        #expect(text.contains(hash))
    }
}
