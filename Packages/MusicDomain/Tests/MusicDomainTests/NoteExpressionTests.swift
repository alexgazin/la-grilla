import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · Note expression end to end: cropping where a note is cut, the kernel's per-note curves with
/// each instrument's bend policy, and pitch bends (channel bend or MPE) in MIDI export. A song
/// without expression sends nothing new.
struct NoteExpressionTests {
    static let sung = NoteExpression(bend: [BendPoint(tick: 0, cents: -100), BendPoint(tick: 240, cents: 0), BendPoint(tick: 720, cents: 30)],
                                     vibrato: Vibrato(rateHz: 5.5, depthCents: 40, delayTicks: 480))

    /// The demo with one melody note carrying `expression`.
    static func song(_ expression: NoteExpression?, studioSound: String? = nil, notes: [NoteEvent]? = nil) throws -> (Project, Int) {
        var project = Project.demo()
        try project.addMelody(name: "Voice")
        let melody = project.tracks.count - 1
        project.tracks[melody].studioSound = studioSound
        let index = try #require(project.patterns.firstIndex { $0.id == project.tracks[melody].clips[0].patternID })
        var note = NoteEvent(tick: 960, duration: 1_920, pitch: 69, velocity: 100)
        note.expression = expression
        project.patterns[index].notes = notes ?? [note]
        try project.validate()
        return (project, melody)
    }

    @Test func croppingContinuesTheBendFromTheCut() throws {
        let cut = try #require(Self.sung.cropped(by: 120))
        #expect(cut.bend?.first == BendPoint(tick: 0, cents: -50))
        #expect(cut.bend?.dropFirst().map(\.tick) == [120, 600])
        #expect(cut.vibrato?.delayTicks == 360)
        #expect(Self.sung.cropped(by: 1_000)?.bend == [BendPoint(tick: 0, cents: 30)])
        #expect(Self.sung.cropped(by: 1_000)?.vibrato?.delayTicks == 0)
        #expect(NoteExpression(bend: [BendPoint(tick: 0, cents: -50), BendPoint(tick: 100, cents: 0)]).cropped(by: 200) == nil, "Nothing left to play")
        #expect(Self.sung.cents(at: 120) == -50 && Self.sung.cents(at: 2_000) == 30)
        #expect(Self.sung.bendDirection == .minus && NoteExpression(bend: [BendPoint(tick: 0, cents: 5)]).bendDirection == nil)
    }

    @Test func compiledNotesCutAtAClipOrRangeStartKeepTheirPlaceInTheBend() throws {
        var (project, melody) = try Self.song(Self.sung)
        // A clip that starts 120 ticks into the note (its pattern offset).
        let clip = project.tracks[melody].clips[0]
        project.tracks[melody].clips[0].offset = 1_080
        project.tracks[melody].clips[0].length = clip.length
        try project.validate()
        let cut = Compiler.notes(project).filter { $0.track == melody }.min { $0.tick < $1.tick }
        #expect(cut?.expression?.bend?.first == BendPoint(tick: 0, cents: -50))
        // An export range starting inside the note does the same.
        let (whole, track) = try Self.song(Self.sung)
        let ranged = Compiler.notes(whole, range: 1_200..<whole.length).filter { $0.track == track }
        #expect(ranged.first?.tick == 0 && ranged.first?.expression?.vibrato?.delayTicks == 240)
        #expect(ranged.first?.expression?.bend?.first?.cents == 0)
        // Live feel cuts the same way.
        let performed = PlaybackFeel.performed(whole, range: 1_200..<whole.length).filter { $0.track == track }
        #expect(performed.first?.expression == ranged.first?.expression)
    }

    @Test func kernelCurvesFollowTheBendPolicy() throws {
        #expect(Project.demo().kernelNoteCurves(Compiler.notes(Project.demo())).curves.isEmpty, "A classic song sends count 0")
        let (project, melody) = try Self.song(Self.sung)
        let table = project.kernelNoteCurves(Compiler.notes(project))
        let curve = try #require(table.curves.first)
        #expect(table.curves.count == 1 && curve.track == Int32(melody) && curve.tick == 960 && curve.pitch == 69)
        #expect(curve.count == 3 && curve.first == 0 && table.points.count == 3)
        #expect(abs(table.points[1].seconds - 0.125) < 1e-6 && table.points[0].cents == -100)
        #expect(curve.vibratoRateHz == 5.5 && curve.vibratoCents == 40 && abs(curve.vibratoDelaySeconds - 0.25) < 1e-6)
        // A piano keeps the data and does not wobble.
        let (piano, _) = try Self.song(Self.sung, studioSound: "piano-v2")
        #expect(piano.bendPolicy(track: piano.tracks.count - 1) == .none)
        #expect(piano.kernelNoteCurves(Compiler.notes(piano)).curves.isEmpty)
        // Sorted by (track, tick, pitch), and accepted by the kernel.
        var many = NoteExpressionTests.sung
        many.vibrato = nil
        let notes = (0..<6).reversed().map { step -> NoteEvent in var note = NoteEvent(tick: step * 480, duration: 400, pitch: 60 + step); note.expression = many; return note }
        let (line, _) = try Self.song(nil, notes: notes)
        let compiled = Compiler.notes(line)
        let sorted = line.kernelNoteCurves(compiled).curves
        #expect(sorted.map(\.tick) == sorted.map(\.tick).sorted() && sorted.count == 6 * line.tracks[line.tracks.count - 1].clips.count)
        let kernel = try #require(lg_create(48_000))
        defer { lg_destroy(kernel) }
        #expect(line.applyNoteCurves(to: kernel, notes: compiled, revision: 2))
        // A vibrato that starts 10 s into a slow note starts at 4 s, the kernel's limit, instead of
        // the kernel refusing every curve of the song (and the export failing).
        var late = NoteExpressionTests.sung
        late.vibrato = Vibrato(rateHz: 5.5, depthCents: 40, delayTicks: 9_600)
        var (slow, _) = try Self.song(late)
        slow.bpm = 60
        let slowNotes = Compiler.notes(slow)
        #expect(slow.kernelNoteCurves(slowNotes).curves.first?.vibratoDelaySeconds == 4)
        #expect(slow.applyNoteCurves(to: kernel, notes: slowNotes, revision: 3))
    }

    @Test func classicMIDIFilesHaveNoBends() throws {
        let classic = try Golden58.melodyDemo()
        #expect(MIDIExtras.events(classic, notes: Compiler.notes(classic), range: 0..<classic.length).filter { $0.status == 0xE0 }.isEmpty)
        #expect(MIDIExtras.noteChannels(classic, notes: Compiler.notes(classic)).isEmpty)
        _ = try MIDIExporter.data(classic)
        #expect(MIDIBendExport.events(classic, notes: Compiler.notes(classic), range: 0..<classic.length).isEmpty)
    }

    @Test func monophonicTracksBendOnTheirChannel() throws {
        let (project, melody) = try Self.song(Self.sung)
        let notes = Compiler.notes(project)
        let extras = MIDIExtras.events(project, notes: notes, range: 0..<project.length)
        let bends = extras.filter { $0.status == 0xE0 && $0.track == melody }
        #expect(!bends.isEmpty && bends.allSatisfy { $0.channel == nil })
        // RPN 0: ±12 semitones before any bend.
        let rpn = extras.filter { $0.status == 0xB0 && $0.track == melody }.map(\.data)
        #expect(rpn.prefix(4) == [[101, 0], [100, 0], [6, 12], [38, 0]])
        // The first bend is the scoop (−100 cents of ±1200 → 8192 − 683), the last recentres.
        let first = try #require(bends.first)
        #expect(first.tick == 960 && Int(first.data[0]) | Int(first.data[1]) << 7 == 7_509)
        #expect(bends.last?.data == [0, 64])
        #expect(MIDIExtras.noteChannels(project, notes: notes).isEmpty)
        let data = try MIDIExporter.data(project)
        #expect(data.count > (try MIDIExporter.data(try Self.song(nil).0)).count)
    }

    @Test func polyphonicTracksUseMPEMemberChannels() throws {
        var a = NoteEvent(tick: 0, duration: 1_920, pitch: 60), b = NoteEvent(tick: 480, duration: 1_920, pitch: 64)
        a.expression = Self.sung; b.expression = NoteExpression(vibrato: Vibrato(rateHz: 6, depthCents: 30))
        let (project, melody) = try Self.song(nil, notes: [a, b])
        let notes = Compiler.notes(project)
        let channels = MIDIExtras.noteChannels(project, notes: notes)
        let used = Set(channels.values)
        #expect(!used.isEmpty && used.isDisjoint(with: [0, 1, 2, 9]), "Member channels are ones no track uses")
        let first = try #require(notes.indices.first { notes[$0].track == melody && notes[$0].tick == 0 })
        let second = try #require(notes.indices.first { notes[$0].track == melody && notes[$0].tick == 480 })
        #expect(channels[first] != nil && channels[second] != nil && channels[first] != channels[second])
        let extras = MIDIExtras.events(project, notes: notes, range: 0..<project.length)
        #expect(extras.contains { $0.status == 0xE0 && $0.channel == channels[second] })
        _ = try MIDIExporter.data(project)
    }

    @Test func placedExpressionFromSecondsAndTrims() throws {
        let sung = SungExpression(bend: [SungBendPoint(seconds: 0, cents: -60), SungBendPoint(seconds: 0.1, cents: 0), SungBendPoint(seconds: 2, cents: 50)],
                                  vibrato: SungVibrato(rateHz: 12, depthCents: 400, delaySeconds: 0.25))
        let placed = try #require(NoteExpression.placed(sung, ticksPerSecond: 1_920, duration: 960))
        #expect(placed.bend == [BendPoint(tick: 0, cents: -60), BendPoint(tick: 192, cents: 0)], "Points past the end go")
        #expect(placed.vibrato == Vibrato(rateHz: 9, depthCents: 200, delayTicks: 480), "Rate and depth kept inside the limits")
        try placed.validate()
        #expect(NoteExpression.placed(sung, ticksPerSecond: 1_920, duration: 960, keep: .flat) == nil)
        #expect(NoteExpression.placed(sung, ticksPerSecond: 1_920, duration: 960, keep: .vibratoOnly)?.bend == nil)
        #expect(Self.sung.keeping(.vibratoOnly) == NoteExpression(vibrato: Self.sung.vibrato))
    }
}
