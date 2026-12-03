import Foundation
import Testing
@testable import MusicDomain

/// 58 · Р4: under a feel the bass plays with fingers: a 0.85 gate, ±4 velocity per note and, in
/// Natural and Loose, a muted ghost note a sixteenth before the chord changes (never on an 808).
struct BassArticulationTests {
    static func song(_ style: BassStyle, feel: FeelLevel?) throws -> Project {
        var project = Project(name: "Bass", bars: 4)
        let chords = [Chord(root: 0), Chord(root: 7), Chord(root: 9, quality: .minor), Chord(root: 5)]
        try BackingEditor.writeChords(chords.map { .init($0, beats: 4) }, sectionID: project.sections[0].id, fill: false, in: &project)
        try BackingEditor.update([project.sections[0].id], in: &project) { $0.bass = style }
        project.feel = feel
        return project
    }

    static func bass(_ project: Project) -> [CompiledNote] {
        let index = project.tracks.firstIndex { $0.role == .bass }
        return Compiler.notes(project).filter { $0.track == index }
    }

    static func ghosts(_ notes: [CompiledNote]) -> [CompiledNote] { notes.filter { $0.velocity == BackingRender.ghostVelocity && $0.duration == 120 } }

    @Test func playedLinesTakeAShorterGateAndHeldRootsKeepTheirs() throws {
        let classic = Self.bass(try Self.song(.eighths, feel: nil))
        let lively = Self.bass(try Self.song(.eighths, feel: .light))
        #expect(classic.count == lively.count, "Light adds no ghost notes")
        for (before, after) in zip(classic, lively) {
            #expect(after.tick == before.tick && after.pitch == before.pitch)
            #expect(after.duration == max(30, Int(Double(480) * 0.85)), "A 0.85 gate on eighths: \(after.duration)")
            #expect(before.duration == Int(Double(480) * 0.9), "The song's 0.9 gate without a feel")
        }
        let held = Self.bass(try Self.song(.held, feel: .loose))
        #expect(held.allSatisfy { $0.duration == Int(Double(barTicks) * 0.9) }, "Held roots keep the song's gate")
    }

    @Test func velocityWanders4EitherWayTheSameEveryTime() throws {
        let project = try Self.song(.eighths, feel: .light)
        let once = Self.bass(project), twice = Self.bass(project)
        #expect(once == twice, "Seeded by the track, tick and pitch")
        let classic = Self.bass(try Self.song(.eighths, feel: nil))
        let moves = zip(classic, once).map { $1.velocity - $0.velocity }
        #expect(moves.allSatisfy { abs($0) <= 4 })
        #expect(Set(moves).count > 2, "The velocity really moves: \(moves)")
        var other = project
        other.tracks[2].id = UUID()
        #expect(Self.bass(other).map(\.velocity) != once.map(\.velocity), "Another bass track has its own fingers")
    }

    @Test func aGhostNoteComesBeforeEachChordChangeInNaturalAndLoose() throws {
        for level in [FeelLevel.natural, .loose] {
            for style in [BassStyle.eighths, .syncopated, .rootFifth, .octaves] {
                let notes = Self.bass(try Self.song(style, feel: level))
                let ghosts = Self.ghosts(notes)
                #expect(ghosts.map(\.tick) == [1, 2, 3, 4].map { $0 * barTicks - 240 },"\(level) \(style): a ghost before each change (the loop's last chord changes back into the first): \(ghosts.map(\.tick))")
                // The note before a ghost makes room for it.
                for ghost in ghosts {
                    #expect(!notes.contains { $0.tick < ghost.tick && $0.tick + $0.duration > ghost.tick }, "\(style): nothing rings over the ghost")
                }
            }
        }
        for level in [FeelLevel.none, .light] {
            #expect(Self.ghosts(Self.bass(try Self.song(.eighths, feel: level == FeelLevel.none ? nil : level))).isEmpty, "No ghost in \(level)")
        }
        for style in [BassStyle.held, .walking, .ostinato] {
            #expect(Self.ghosts(Self.bass(try Self.song(style, feel: .loose))).isEmpty, "No ghost on \(style)")
        }
    }

    @Test func anEightOhEightGetsNoGhostNote() throws {
        var project = try Self.song(.eighths, feel: .loose)
        let bass = try #require(project.tracks.firstIndex { $0.role == .bass })
        project.tracks[bass].instrumentSample = try SampleAsset(kind: .instrument, name: "808 Sub", bytes: Data(repeating: 7, count: 64))
        #expect(BackingFeel.is808(project.tracks[bass]))
        #expect(Self.ghosts(Self.bass(project)).isEmpty, "A ghost on a sub only muddies it")
        #expect(!Self.bass(project).isEmpty)
    }
}
