import Foundation
import Testing
@testable import MusicDomain

/// 67 · A handpan player on the generated songs: "a programmed grid with no live dynamics". Claude's
/// lines now fit the chords under each repetition (`HookPlan.fit`) and are played like a musician of
/// the style would play them (`LiveLines`).
@Suite struct Build67LinesTests {
    static let cMajor: Set<Int> = [0, 2, 4, 5, 7, 9, 11]
    static let cChord = [ChordEvent(tick: 0, duration: barTicks, chord: Chord(root: 0))]

    @Test func aClashingNoteOnBeatOneMovesToAChordTone() {
        let lead = HookPlan.fit([NoteEvent(tick: 0, duration: ppq, pitch: 61), NoteEvent(tick: 2 * ppq, duration: ppq, pitch: 64)],
                                chords: Self.cChord, scale: Self.cMajor, bass: false)
        #expect(lead.map(\.pitch) == [60, 64], "C# on beat 1 over C becomes C")
        let bass = HookPlan.fit([NoteEvent(tick: 0, duration: ppq, pitch: 42), NoteEvent(tick: ppq, duration: ppq, pitch: 43)],
                                chords: Self.cChord, scale: Self.cMajor, bass: true)
        #expect(bass.first?.pitch == 40, "The bass's F# over C goes down to E")
        let long = HookPlan.fit([NoteEvent(tick: ppq / 2, duration: 2 * ppq, pitch: 68)], chords: Self.cChord, scale: Self.cMajor, bass: false)
        #expect(long.first?.pitch == 67, "A long note off the beat counts as strong")
    }

    @Test func passingScaleTonesAndApproachNotesStay() {
        let notes = [NoteEvent(tick: 0, duration: ppq / 2, pitch: 64), NoteEvent(tick: ppq / 2, duration: ppq / 2, pitch: 65),
                     NoteEvent(tick: ppq + ppq / 2, duration: ppq / 2, pitch: 63), NoteEvent(tick: 2 * ppq, duration: ppq / 2, pitch: 64),
                     NoteEvent(tick: 2 * ppq + ppq / 2, duration: ppq / 2, pitch: 66), NoteEvent(tick: 3 * ppq, duration: ppq, pitch: 69)]
        let fitted = HookPlan.fit(notes, chords: Self.cChord, scale: Self.cMajor, bass: false)
        #expect(fitted[1].pitch == 65, "F passing between the beats stays")
        #expect(fitted[2].pitch == 63, "D# a semitone into E is a chromatic approach")
        #expect(fitted[4].pitch == 67, "F# leading nowhere moves to the nearest scale tone, toward the next note")
        #expect(fitted.map(\.tick) == notes.map(\.tick) && fitted.map(\.duration) == notes.map(\.duration))
    }

    @Test func aLineRepeatedOverChangingChordsFitsEachBar() throws {
        var project = Project.demo() // C Am F G, a bar each
        project.tracks.append(Track(role: .melody))
        var repairs: [String] = []
        let bassIDs = HookPlan.place(HookPlan(track: "bass", bars: 1, notes: "E2:0:2 G2:2:2", parts: ["Verse"]), in: &project, repairs: &repairs)
        let leadIDs = HookPlan.place(HookPlan(track: "lead", bars: 1, notes: "Bb4:0:2 A4:2:2", parts: ["Verse"]), in: &project, repairs: &repairs)
        let bass = try #require(project.patterns.first { $0.id == bassIDs.first }?.notes)
        let lead = try #require(project.patterns.first { $0.id == leadIDs.first }?.notes)
        func downbeats(_ notes: [NoteEvent]) -> [Int] { (0..<4).compactMap { bar in notes.first { $0.tick == bar * barTicks }?.pitch } }
        #expect(downbeats(bass) == [40, 40, 41, 38], "E fits C and Am, F starts on its root, G on its fifth: \(downbeats(bass))")
        #expect(downbeats(lead) == [72, 69, 69, 71], "Bb fits each chord: \(downbeats(lead))")
        #expect(bass.filter { $0.tick % barTicks == 2 * ppq }.allSatisfy { $0.pitch == 43 }, "G on beat 3 is a scale tone and stays")
        // A locked track keeps what it plays.
        project.tracks[2].locked = true
        #expect(HookPlan.place(HookPlan(track: "bass", bars: 1, notes: "E2:0:2 G2:2:2", parts: ["Verse"]), in: &project, repairs: &repairs).isEmpty)
    }

    static func lined() throws -> (Project, Set<UUID>) {
        var project = Project.demo()
        project.bpm = 84
        project.tracks.append(Track(role: .melody))
        var repairs: [String] = []
        let ids = HookPlan.place(HookPlan(track: "lead", bars: 2, notes: "E4:0:0.5 G4:0.5:0.5 A4:1:0.5 C5:1.5:1 B4:3:0.5 A4:3.5:0.5 G4:4:1 E4:5.5:0.5 D4:6:2", parts: ["Verse"]), in: &project, repairs: &repairs)
            + HookPlan.place(HookPlan(track: "bass", bars: 1, notes: "C2:0:0.5 C2:0.75:0.25 G2:1.5:0.5 C3:2:0.5 Bb2:3:0.5", parts: ["Verse"]), in: &project, repairs: &repairs)
        #expect(ids.count == 2)
        return (project, Set(ids))
    }

    @Test func humanizedLinesStayInBoundsAndLeaveTheGridInLofiOnly() throws {
        let (raw, ids) = try Self.lined()
        func notes(_ project: Project) -> [[NoteEvent]] { project.patterns.filter { ids.contains($0.id) }.map { $0.notes ?? [] } }
        var lofi = raw, techno = raw, again = raw
        let lofiStyle = LiveGroove.style(words: "lofi", genre: .lofi), technoStyle = LiveGroove.style(words: "techno", genre: .techno)
        #expect(lofiStyle != nil && technoStyle == nil)
        LiveLines.perform(&lofi, style: lofiStyle, seed: 7, only: ids)
        LiveLines.perform(&techno, style: technoStyle, seed: 7, only: ids)
        LiveLines.perform(&again, style: lofiStyle, seed: 7, only: ids)
        for (project, length) in [(lofi, raw.sections[0].length), (techno, raw.sections[0].length)] {
            for line in notes(project) {
                #expect(!line.isEmpty)
                for note in line {
                    #expect(note.tick >= 0 && note.tick < length && note.duration >= 1 && note.tick + note.duration <= length)
                    #expect((1...127).contains(note.velocity) && (0...127).contains(note.pitch))
                }
            }
        }
        let grid = notes(raw).flatMap { $0.map(\.tick) }
        #expect(notes(lofi).flatMap { $0.map(\.tick) } != grid, "Lofi lays back")
        #expect(notes(lofi).flatMap { $0 }.contains { $0.tick % (ppq / 4) != 0 })
        #expect(notes(lofi).flatMap { $0 }.allSatisfy { note in grid.contains { abs($0 - note.tick) <= Int(25 * PlaybackFeel.ticks(perMillisecond: 84)) + 1 } },
                "At most about 25 ms off")
        #expect(notes(techno).flatMap { $0.map(\.tick) } == grid, "A machine style stays on the grid")
        #expect(Set(notes(lofi).flatMap { $0.map(\.velocity) }).count >= 6, "A contour, not two levels")
        #expect(notes(again) == notes(lofi), "The same seed plays the same take")
        var other = raw
        LiveLines.perform(&other, style: lofiStyle, seed: 8, only: ids)
        #expect(notes(other) != notes(lofi))
        // The musician's own material is not touched.
        #expect(lofi.patterns.filter { !ids.contains($0.id) } == raw.patterns.filter { !ids.contains($0.id) })
    }

    @Test func calmLeadsJoinTheirNotesAndFunkBassIsClipped() throws {
        let (raw, ids) = try Self.lined()
        var lofi = raw, funk = raw
        LiveLines.perform(&lofi, style: "hiphop", seed: 3, only: ids)
        LiveLines.perform(&funk, style: "funk", seed: 3, only: ids)
        let leadID = try #require(raw.tracks.first { $0.role == .melody }?.clips.first?.patternID)
        let lead = try #require(lofi.patterns.first { $0.id == leadID }?.notes)
        let joined = zip(lead, lead.dropFirst()).filter { $1.tick - ($0.tick + $0.duration) < 0 || $1.tick == $0.tick + $0.duration }
        #expect(joined.count >= lead.count / 2, "Legato: notes run into the next one")
        let bassID = try #require(raw.tracks.first { $0.name == HookPlan.lineTrackName }?.clips.first?.patternID)
        let rawBass = try #require(raw.patterns.first { $0.id == bassID }?.notes)
        let funkBass = try #require(funk.patterns.first { $0.id == bassID }?.notes)
        #expect(funkBass.dropLast().map(\.duration).reduce(0, +) < rawBass.dropLast().map(\.duration).reduce(0, +), "Staccato funk bass")
        #expect(funkBass.filter { $0.tick % barTicks == 0 }.count == rawBass.filter { $0.tick % barTicks == 0 }.count, "The one stays with the kick")
    }
}
