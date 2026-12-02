import Testing
import Foundation
@testable import MusicDomain

/// 61 · J: Undo in a room undoes only your own edits (design §2.8, architect §B3 `RoomUndoTests`).
struct RoomUndoTests {
    static func song() throws -> Project {
        var song = Project.demo()
        try song.addMelody(name: "Lead")
        return song
    }

    /// Boris's edit of the song he shows.
    static func edit(_ client: RoomClient, _ change: (inout Project) -> Void) {
        guard let before = client.displayed else { return }
        var after = before
        change(&after)
        client.commitLocal(before: before, after: after)
    }

    @Test func undoTakesBackOnlyMyEdits() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris"), vera = harness.join("Vera")
        let bpm = harness.host.project.bpm
        Self.edit(boris) { $0.bpm = 101 }
        Self.edit(vera) { $0.markers = [Marker(tick: 0, text: "Vera was here")] }
        harness.settle()
        #expect(harness.host.project.bpm == 101 && harness.host.project.markers?.count == 1)
        // Vera's edit came after Boris's, but his Undo only takes back his.
        let undone = try #require(boris.undoLocal(redo: false))
        #expect(undone.bpm == bpm && undone.markers?.count == 1)
        harness.settle()
        #expect(harness.host.project.bpm == bpm && harness.host.project.markers?.first?.text == "Vera was here")
        #expect(try harness.converged())
        // Redo brings it back.
        _ = try #require(boris.undoLocal(redo: true))
        harness.settle()
        #expect(harness.host.project.bpm == 101)
        #expect(try harness.converged())
        // Vera's own Undo takes back her marker.
        _ = try #require(vera.undoLocal(redo: false))
        harness.settle()
        #expect(harness.host.project.markers == nil && harness.host.project.bpm == 101)
        #expect(try harness.converged())
    }

    @Test func undoRefusesASpotSomeoneElseChanged() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris"), vera = harness.join("Vera")
        let chord = harness.host.project.patterns[0].chords[1].id
        func setChord(_ client: RoomClient, _ root: Int) {
            Self.edit(client) { project in
                if let index = project.patterns[0].chords.firstIndex(where: { $0.id == chord }) { project.patterns[0].chords[index].chord = Chord(root: root) }
            }
        }
        setChord(boris, 2)
        harness.settle()
        setChord(vera, 4)
        harness.settle()
        #expect(boris.undoLocal(redo: false) == nil, "nothing of Boris's can be undone without undoing Vera's")
        let refusal = harness.clientEvents[0].compactMap { event -> RoomParticipant?? in if case .undoRefused(let by) = event { return by }; return nil }
        #expect(refusal.last??.name == "Vera", "Couldn't undo: Vera has already changed that spot.")
        harness.settle()
        #expect(harness.host.project.patterns[0].chords[1].chord.root == 4)
        #expect(try harness.converged())
    }

    @Test func undoOfADeleteBringsTheTrackBackWhole() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris")
        let original = harness.host.project
        let melody = original.tracks[3]
        Self.edit(boris) { project in try? project.deleteTrack(melody.id) }
        harness.settle()
        #expect(harness.host.project.tracks.count == 3)
        _ = try #require(boris.undoLocal(redo: false))
        harness.settle()
        #expect(try RoomFixtures.shared(harness.host.project) == RoomFixtures.shared(original), "the track, its clips and its pattern, in place")
        #expect(try harness.converged())
    }

    @Test func theHostUndoesOnlyItsOwnToo() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris")
        var before = harness.host.project, after = before
        after.keyRoot = 5
        harness.host.commitLocal(before: before, after: after)
        Self.edit(boris) { $0.bpm = 88 }
        harness.settle()
        before = harness.host.project
        let undone = try #require(harness.host.undoLocal(redo: false))
        #expect(undone.keyRoot == 0 && undone.bpm == 88)
        harness.settle()
        #expect(try harness.converged())
    }

    @Test func quickEditsOfOneSpotAreOneUndoStep() throws {
        var undo = RoomUndo()
        var song = try Self.song()
        for (index, gain) in [-10.0, -9, -8, -7].enumerated() {
            var next = song; next.tracks[0].gain = gain
            undo.record(RoomDiff.ops(from: song, to: next), before: try RoomTree(song), after: try RoomTree(next), at: Double(index) * 0.1)
            song = next
        }
        #expect(undo.undoStack.count == 1)
        let step = undo.undo(current: song)
        let result = try #require(step)
        #expect(result.target?.tracks[0].gain == -6 && result.refused.isEmpty && undo.canRedo && !undo.canUndo)
    }
}
