import Foundation
import Testing
@testable import MusicDomain

/// 74 · A chord instrument per part: a handpan intro, then the band.
@Suite struct Build74PartInstrumentTests {
    static func part(_ name: String, _ chord: String, instrument: String?) -> String {
        let field = instrument.map { #", "instrument": "\#($0)""# } ?? ""
        return #"{"name": "\#(name)", "bars": 4, "chords": [{"symbol": "\#(chord)", "beats": 16}], "rhythm": "live-rock-2", "bass": "rootFifth", "texture": "sustain", "energy": "normal"\#(field)}"#
    }

    static func plan(_ instruments: [String?]) throws -> BackingPlan {
        let chords = ["Dm", "F", "Bb"]
        let parts = instruments.enumerated().map { part("Part \($0.offset + 1)", chords[$0.offset % 3], instrument: $0.element) }
        let json = #"{"title": "T", "tempo": 95, "key": {"root": "D", "mode": "minor"}, "explanation": "", "instruments": {"chords": "piano-v2"}, "sections": [\#(parts.joined(separator: ","))]}"#
        return try JSONDecoder().decode(BackingPlan.self, from: Data(json.utf8))
    }

    static let brief = BackingBrief(style: "rock", keepKeyAndTempo: false, form: .free)

    static func build(_ instruments: [String?], words: String = "rock") throws -> ClaudeBacking.Result {
        var brief = brief
        brief.style = words
        return try ClaudeBacking.candidate(try plan(instruments), brief: brief, project: .demo())
    }

    static func notes(_ project: Project, track: Int, section: Int) -> [CompiledNote] {
        let part = project.sections[section]
        return Compiler.notes(project).filter { $0.track == track && $0.tick >= part.start && $0.tick < part.start + part.length }
    }

    @Test func aHandpanIntroThenTheBand() throws {
        // 84: the words name the piano; an answer's own everyday piano gives way to the guitar of a rock song.
        let result = try Self.build(["hang", "", ""], words: "rock with a piano")
        let project = result.project
        let chords = try #require(project.tracks.firstIndex { $0.role == .harmony })
        #expect(project.tracks[chords].studioSound == "piano-v2")
        let extra = try #require(project.tracks.firstIndex { $0.studioSound == "hang" })
        #expect(project.tracks[extra].role == .melody && (project.tracks[extra].name ?? "").hasPrefix("Chords"))
        #expect(!Self.notes(project, track: extra, section: 0).isEmpty)
        #expect(Self.notes(project, track: extra, section: 1).isEmpty && Self.notes(project, track: extra, section: 2).isEmpty)
        #expect(Self.notes(project, track: chords, section: 0).isEmpty)
        #expect(!Self.notes(project, track: chords, section: 1).isEmpty && !Self.notes(project, track: chords, section: 2).isEmpty)
    }

    @Test func twoOverridesMakeTwoTracks() throws {
        let result = try Self.build(["hang", "", "nylon-guitar-v2"])
        let sounds = result.project.tracks.map(\.studioSound)
        #expect(sounds.contains("hang") && sounds.contains("nylon-guitar-v2"))
        #expect(result.project.tracks.filter { ($0.name ?? "").hasPrefix("Chords") }.count == 2)
    }

    @Test func theSameOverrideInTwoPartsIsOneTrack() throws {
        let result = try Self.build(["hang", "", "hang"])
        #expect(result.project.tracks.filter { $0.studioSound == "hang" }.count == 1)
    }

    @Test func anUnknownIdIsDropped() throws {
        let plain = try Self.build(["", "", ""])
        let result = try Self.build(["zzzz-no-such-sound-qq", "", ""])
        #expect(result.project.tracks.count == plain.project.tracks.count)
        #expect(result.repairs.contains { $0.contains("zzzz-no-such-sound-qq") })
    }

    @Test func noOverrideChangesNothing() throws {
        let without = try Self.build([nil, nil, nil])
        let empty = try Self.build(["", "", ""])
        #expect(without.repairs == empty.repairs)
        #expect(without.project.tracks.map(\.studioSound) == empty.project.tracks.map(\.studioSound))
        #expect(without.project.tracks.map(\.name) == empty.project.tracks.map(\.name))
        #expect(Compiler.notes(without.project) == Compiler.notes(empty.project))
        // The song's own chord instrument as an override adds no track either.
        let same = try Self.build(["piano-v2", "", ""])
        #expect(same.project.tracks.count == without.project.tracks.count)
    }

    @Test func aLockedChordTrackKeepsEverything() throws {
        var project = Project.demo()
        project.tracks[0].locked = true
        let result = try ClaudeBacking.candidate(try Self.plan(["hang", "", ""]), brief: Self.brief, project: project)
        #expect(!result.project.tracks.contains { $0.studioSound == "hang" })
    }

    @Test func aKeptFormKeepsEverything() throws {
        let keep = BackingBrief(style: "rock", keepKeyAndTempo: false, form: .keep)
        let result = try ClaudeBacking.candidate(try Self.plan(["hang", "", ""]), brief: keep, project: .demo())
        #expect(!result.project.tracks.contains { $0.studioSound == "hang" })
    }

    @Test func theSchemasAskForTheInstrument() throws {
        for schema in [ClaudeBacking.planSchema, SongPlanTask.schema] {
            let text = String(decoding: try JSONEncoder().encode(schema), as: UTF8.self)
            #expect(text.contains("\"instrument\""))
        }
        #expect(ClaudeBacking.instructions.contains("a part's instrument"))
        #expect(SongPlanTask.instructions.contains("a part's instrument"))
    }

    @Test func oldPlansStillDecode() throws {
        let backing = try Self.plan([nil])
        #expect(backing.sections[0].instrument == nil)
        let json = #"{"name": "A", "role": "verse", "bars": 4, "chords": [], "rhythm": "none", "bass": "held", "texture": "sustain", "energy": "normal", "sings": true}"#
        let part = try JSONDecoder().decode(WholeSongPlan.Part.self, from: Data(json.utf8))
        #expect(part.instrument == nil)
        #expect(WholeSongBuilder.backingPart(part).instrument == nil)
        var withIt = part; withIt.instrument = "hang"
        #expect(WholeSongBuilder.backingPart(withIt).instrument == "hang")
    }
}
