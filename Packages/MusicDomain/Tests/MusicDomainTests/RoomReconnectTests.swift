import Testing
import Foundation
@testable import MusicDomain

/// 61 · J: dropped connections, rejoins and the room's soft rules (architect §A2.4, §A2.7, §B3 `RoomReconnectTests`).
struct RoomReconnectTests {
    static func song() throws -> Project {
        var song = Project.demo()
        try song.addMelody(name: "Lead")
        return song
    }

    static func edit(_ client: RoomClient, _ change: (inout Project) -> Void) {
        guard let before = client.displayed else { return }
        var after = before
        change(&after)
        client.commitLocal(before: before, after: after)
    }

    static func editHost(_ host: RoomHost, _ change: (inout Project) -> Void) {
        let before = host.project
        var after = before
        change(&after)
        host.commitLocal(before: before, after: after)
    }

    static func merges(_ events: [RoomClient.Event]) -> [(RoomMergeReport, Project)] {
        events.compactMap { event in if case .merged(let report, let mine) = event { return (report, mine) }; return nil }
    }

    @Test func rejoinInsideTheLogReplaysAndTheRoomWinsConflicts() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris"), vera = harness.join("Vera")
        harness.drop(0)
        harness.settle(0.2)
        #expect(boris.phase == .offline && harness.host.participants[1].online == false)
        // Offline: Boris changes the tempo and a section name; the room changes the tempo and adds a marker.
        Self.edit(boris) { $0.bpm = 92 }
        Self.edit(boris) { $0.sections[0].name = "Intro" }
        Self.editHost(harness.host) { $0.bpm = 96 }
        Self.edit(vera) { $0.markers = [Marker(tick: 0, text: "Vera")] }
        harness.settle(0.5)
        #expect(boris.displayed?.bpm == 92, "his own copy keeps his edits while offline")
        harness.reconnect(0)
        harness.settle(1)
        #expect(boris.phase == .joined && harness.host.participants[1].online)
        #expect(try harness.converged())
        let room = harness.host.project
        #expect(room.bpm == 96 && room.sections[0].name == "Intro" && room.markers?.first?.text == "Vera")
        let (report, mine) = try #require(Self.merges(harness.clientEvents[0]).last)
        #expect(!report.merged && report.conflicts == 1 && report.added == 1 && report.roomBPM == 96 && report.myBPM == 92)
        #expect(mine.bpm == 92 && mine.sections[0].name == "Intro", "the copy before the merge goes to Versions as “Mine before merge”")
    }

    @Test func rejoinOutsideTheLogMergesWithProjectMerge() throws {
        let harness = RoomHarness(project: try Self.song())
        harness.host.logLimit = 3
        let boris = harness.join("Boris")
        harness.drop(0)
        harness.settle(0.2)
        Self.edit(boris) { $0.bpm = 92 }
        Self.edit(boris) { $0.markers = [Marker(tick: barTicks, text: "offline idea")] }
        Self.editHost(harness.host) { $0.bpm = 96 }
        for index in 0..<5 { Self.editHost(harness.host) { $0.tracks[0].gain = -10 - Double(index) } }
        #expect(harness.host.firstLoggedRevision ?? 0 > 2)
        harness.reconnect(0)
        harness.settle(1)
        #expect(boris.phase == .joined)
        #expect(try harness.converged())
        let room = harness.host.project
        #expect(room.bpm == 96 && room.markers?.first?.text == "offline idea" && room.tracks[0].gain == -14)
        let (report, mine) = try #require(Self.merges(harness.clientEvents[0]).last)
        #expect(report.merged && report.conflicts >= 1 && report.added >= 1 && report.roomBPM == 96 && report.myBPM == 92 && mine.bpm == 92)
    }

    @Test func aGuestBackWithoutEditsJustCatchesUp() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris")
        harness.drop(0)
        Self.editHost(harness.host) { $0.keyRoot = 3 }
        harness.reconnect(0)
        harness.settle()
        #expect(boris.displayed?.keyRoot == 3)
        #expect(try harness.converged())
        #expect(Self.merges(harness.clientEvents[0]).isEmpty, "nothing to report")
    }

    @Test func anEditToAnElementSomeoneDeletedIsDroppedAndSavedForTheAuthor() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris"), vera = harness.join("Vera")
        let marker = Marker(tick: 0, text: "start")
        Self.editHost(harness.host) { $0.markers = [marker] }
        harness.settle()
        // Vera deletes the marker while Boris (not yet knowing) edits it.
        Self.edit(vera) { $0.markers = [] }
        Self.edit(boris) { p in p.markers?[0].text = "start here" }
        harness.settle()
        #expect(harness.host.project.markers?.isEmpty == true, "the delete stands (tombstone)")
        #expect(try harness.converged())
        let lost = harness.clientEvents[0].contains { if case .lostEdits = $0 { return true }; return false }
        #expect(lost, "Boris's copy with his edit goes to Versions")
        // The deleter may bring it back (her own Undo).
        _ = try #require(vera.undoLocal(redo: false))
        harness.settle()
        #expect(harness.host.project.markers?.first?.text == "start")
        #expect(try harness.converged())
    }

    @Test func anInvalidBatchIsRejectedWithAReason() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris"), vera = harness.join("Vera")
        // Both add a fifth and sixth track at once: the host allows 8 tracks, so make it overflow.
        for _ in 0..<3 { Self.editHost(harness.host) { p in try? p.addMelody() } }
        harness.settle()
        Self.edit(boris) { p in try? p.addMelody(name: "Boris") }
        Self.edit(vera) { p in try? p.addMelody(name: "Vera") }
        harness.settle()
        #expect(harness.host.project.tracks.count == 8)
        #expect(try harness.converged())
        let reasons = harness.clientEvents.flatMap { $0 }.compactMap { event -> RoomRefusal? in if case .rejected(let reason) = event { return reason }; return nil }
        #expect(reasons == [.validation])
    }

    @Test func aSoftConflictOffersBringMineBack() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris"), vera = harness.join("Vera")
        let chord = harness.host.project.patterns[0].chords[1].id
        func setChord(_ client: RoomClient, _ chordValue: Chord) {
            Self.edit(client) { p in if let i = p.patterns[0].chords.firstIndex(where: { $0.id == chord }) { p.patterns[0].chords[i].chord = chordValue } }
        }
        // Boris's edit reaches the host first; Vera's, made without seeing it, overwrites it.
        setChord(boris, Chord(root: 9, quality: .m9))
        harness.network.run(until: harness.network.now + 0.003_5)
        setChord(vera, Chord(root: 9, quality: .m7))
        harness.settle()
        #expect(harness.host.project.patterns[0].chords[1].chord.quality == .m7)
        let conflict = try #require(harness.clientEvents[0].compactMap { event -> RoomConflict? in if case .conflict(let c) = event { return c }; return nil }.last)
        #expect(conflict.by.name == "Vera" && conflict.path == .chord(pattern: harness.host.project.patterns[0].id, chord))
        // "Bring mine back · Am9" is a new edit on top.
        _ = try #require(boris.bringBack(conflict))
        harness.settle()
        #expect(harness.host.project.patterns[0].chords[1].chord.quality == .m9)
        #expect(try harness.converged())
    }

    /// 84 · The chord editor used to write a new chord in place of the old one. Of two people in it at one moment the second one's edit
    /// was refused as invalid (two chords on one beat), and a little later "Bring mine back" had nothing to bring back.
    @Test(arguments: [0.001, 0.02, 1]) func twoChordEditorsOnOneChordMeetInIt(_ apart: Double) throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris"), vera = harness.join("Vera")
        let old = harness.host.project.patterns[0].chords[1]
        func apply(_ client: RoomClient, _ chord: Chord) {
            Self.edit(client) { $0.patterns[0].writeChord(chord, tick: old.tick, duration: old.duration, replacing: old.id) }
        }
        apply(boris, Chord(root: 9, quality: .m9))
        harness.network.run(until: harness.network.now + apart)
        apply(vera, Chord(root: 9, quality: .m7))
        harness.settle()
        func written() -> [ChordEvent] { harness.host.project.patterns[0].chords.filter { $0.tick == old.tick } }
        #expect(written().map(\.id) == [old.id] && written().first?.chord.quality == .m7)
        #expect(!harness.clientEvents.flatMap { $0 }.contains { if case .rejected = $0 { return true }; return false }, "nobody's edit is refused")
        let conflict = try #require(harness.clientEvents[0].compactMap { event -> RoomConflict? in if case .conflict(let c) = event { return c }; return nil }.last)
        #expect(conflict.by.name == "Vera", "Boris is told who changed the chord")
        #expect(boris.bringBack(conflict) != nil, "and may bring his back")
        harness.settle()
        #expect(written().map(\.id) == [old.id] && written().first?.chord.quality == .m9)
        #expect(try harness.converged())
    }

    /// 84 · The same from the backing sheet, which writes the part's chords by beats.
    @Test(arguments: [0.001, 0.02, 1]) func twoPeopleInTheBackingSheetMeetInOneChord(_ apart: Double) throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris"), vera = harness.join("Vera"), section = harness.host.project.sections[0]
        func apply(_ client: RoomClient, _ chord: Chord, _ beat: Int) {
            Self.edit(client) { project in do { try BackingEditor.setChord(chord, atBeat: beat, beats: 4, sectionID: section.id, in: &project) } catch { Issue.record(error) } }
        }
        func written() -> [String] { BackingEditor.chordSlots(harness.host.project, sectionID: section.id).map(\.chord.symbol) }
        let before = written()
        apply(boris, Chord(root: 9, quality: .m9), 4)
        harness.network.run(until: harness.network.now + apart)
        apply(vera, Chord(root: 9, quality: .m7), 4)
        harness.settle()
        #expect(written() == [before[0], "Am7"] + before[2...])
        #expect(!harness.clientEvents.flatMap { $0 }.contains { if case .rejected = $0 { return true }; return false }, "nobody's edit is refused")
        let conflict = try #require(harness.clientEvents[0].compactMap { event -> RoomConflict? in if case .conflict(let c) = event { return c }; return nil }.last)
        #expect(conflict.by.name == "Vera" && boris.bringBack(conflict) != nil)
        harness.settle()
        #expect(written() == [before[0], "Am9"] + before[2...])
        // Two chords of one part are no conflict.
        apply(boris, Chord(root: 2, quality: .m7), 0)
        harness.network.run(until: harness.network.now + apart)
        apply(vera, Chord(root: 7, quality: .seventh), 12)
        harness.settle()
        #expect(written() == ["Dm7", "Am9", before[2], "G7"])
        #expect(try harness.converged())
    }

    /// 84 · A part's own pattern and clip stay when its chords are written again, with the clip's other versions; a shared one is left to
    /// the other parts that play it.
    @Test func aPartKeepsItsOwnPatternUnderNewChords() throws {
        var project = try Self.song()
        let section = project.sections[0], track = try #require(project.tracks.firstIndex { $0.role == .harmony })
        var other = Pattern(length: section.length, chords: [ChordEvent(tick: 0, duration: section.length, chord: Chord(root: 5))])
        other.template = "kept"
        project.patterns.append(other)
        project.tracks[track].clips[0].variants = [other.id]
        project.tracks[track].clips[0].muted = true
        let clip = project.tracks[track].clips[0], ids = project.patterns.first { $0.id == clip.patternID }?.chords.map(\.id)
        try BackingEditor.setChord(Chord(root: 9, quality: .m9), atBeat: 4, beats: 4, sectionID: section.id, in: &project)
        let now = try #require(project.tracks[track].clips.first)
        #expect(now.id == clip.id && now.patternID == clip.patternID && now.variants == [other.id] && now.muted == nil, "written chords are heard")
        #expect(project.patterns.contains(other) && project.patterns.first { $0.id == now.patternID }?.chords.map(\.id) == ids)
        // The same pattern played by a second clip.
        var shared = project
        shared.tracks[track].clips.append({ var copy = now; copy.id = UUID(); copy.variants = nil; copy.start = section.length; return copy }())
        shared.sections.append({ var next = section; next.id = UUID(); next.start = section.length; return next }())
        try BackingEditor.setChord(Chord(root: 0), atBeat: 4, beats: 4, sectionID: section.id, in: &shared)
        #expect(BackingEditor.chordSlots(shared, sectionID: section.id)[1].chord.symbol == "C" && BackingEditor.chordSlots(shared, sectionID: shared.sections[1].id)[1].chord.symbol == "Am9")
    }

    @Test func aChordWrittenOverOthersKeepsItsPlaceIdentityAndLoudness() {
        var pattern = Pattern(length: 4 * barTicks, chords: (0..<4).map { ChordEvent(tick: $0 * barTicks, chord: Chord(root: $0), velocity: 60 + $0) })
        let ids = pattern.chords.map(\.id)
        pattern.writeChord(Chord(root: 9, quality: .m9), tick: barTicks, duration: barTicks, replacing: ids[1])
        #expect(pattern.chords.map(\.id) == ids && pattern.chords[1].chord.quality == .m9 && pattern.chords[1].velocity == 61)
        // Two bars long: the third chord gives way.
        pattern.writeChord(Chord(root: 4), tick: barTicks, duration: 2 * barTicks, replacing: ids[1])
        #expect(pattern.chords.map(\.id) == [ids[0], ids[1], ids[3]] && pattern.chords[1].duration == 2 * barTicks)
        // An empty place: the selection's own id is in no pattern.
        pattern.chords.removeAll { $0.id == ids[3] }
        pattern.writeChord(Chord(root: 7), tick: 3 * barTicks, duration: barTicks, replacing: UUID())
        #expect(pattern.chords.count == 3 && pattern.chords.last?.tick == 3 * barTicks && pattern.chords.last?.velocity == nil)
    }

    @Test func closingTheRoomLeavesEveryoneTheirCopy() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris")
        Self.editHost(harness.host) { $0.bpm = 133 }
        harness.settle()
        harness.host.close()
        harness.settle()
        #expect(boris.phase == .closed(.closedByHost) && boris.displayed?.bpm == 133)
        // A guest leaving keeps its copy too; the host frees the seat.
        let other = RoomHarness(project: try Self.song())
        let vera = other.join("Vera")
        vera.leave()
        other.settle()
        #expect(vera.phase == .closed(.left) && vera.displayed != nil && other.host.participants.count == 1)
    }

    @Test func theHostAwayAndSettingsReachEveryone() throws {
        let harness = RoomHarness(project: try Self.song())
        let boris = harness.join("Boris")
        harness.host.setAway(true)
        harness.host.update { $0.soundHostOnly = true }
        harness.settle(0.2)
        #expect(boris.settings.hostAway && boris.settings.soundHostOnly)
        // A guest's Play is a request; with "Only I control the transport" it is refused.
        harness.host.update { $0.hostOnlyTransport = true }
        harness.settle(0.2)
        boris.requestTransport(RoomTransportRequest(play: true, tick: 0))
        harness.settle(0.2)
        #expect(!harness.host.transport.playing && !boris.transport.playing)
        harness.host.update { $0.hostOnlyTransport = false }
        harness.settle(0.2)
        boris.requestTransport(RoomTransportRequest(play: true, tick: 0))
        harness.settle(0.2)
        #expect(harness.host.transport.playing && boris.transport.playing && boris.transport.by == boris.me?.id)
        // A tempo change while playing re-anchors at the next bar.
        let before = harness.host.transport
        Self.edit(boris) { $0.bpm = 90 }
        harness.settle(0.2)
        let after = harness.host.transport
        #expect(after.bpm == 90 && after.sequence > before.sequence && after.anchorTick.truncatingRemainder(dividingBy: Double(barTicks)) == 0)
    }

    @Test func soundsTheGuestLacksArriveBySHA256AndStemsOnlyWhenOffered() throws {
        // Records whose files the host has (synthetic bytes over one 64 KB chunk; the records carry their real hash).
        var song = try Golden59.audio()
        let hostFiles = RoomMemoryAssets()
        for index in (song.audioAssets ?? []).indices {
            let data = Data((0..<70_000).map { UInt8(($0 * (index + 3)) % 251) })
            song.audioAssets![index].sha256 = hostFiles.add(data)
            song.audioAssets![index].byteCount = data.count
        }
        // One of them is a stem: never sent until the host offers the stems.
        var stem = song.audioAssets![0]; stem.id = UUID(); stem.origin = .stem; stem.stem = Build61ContractTests.stemRef(); stem.channels = 2; stem.encoding = .pcm16
        let stemData = Data((0..<1_000).map { UInt8($0 % 7) })
        stem.sha256 = hostFiles.add(stemData); stem.byteCount = stemData.count
        song.audioAssets!.append(stem)
        song.audioTracks![0].stem = Build61ContractTests.stemRef()
        song.normalizeSchema()
        try song.validate()
        let harness = RoomHarness(project: song)
        harness.host.assets = hostFiles
        let network = harness.network
        let guestFiles = RoomMemoryAssets()
        let boris = RoomClient(name: "Boris", crypto: RoomTestCrypto(), appBuild: RoomFixtures.build, clock: { network.now })
        boris.assets = guestFiles
        var phases: [RoomClient.Phase] = []
        boris.onEvent = { event in if case .phase(let phase) = event { phases.append(phase) } }
        let (a, b) = network.connect()
        boris.connect(b); harness.host.accept(a)
        harness.clients.append(boris)
        harness.settle(2)
        #expect(boris.phase == .joined)
        #expect(phases.contains { if case .receiving = $0 { return true }; return false }, "\"Getting the song · 3 of 12 MB\"")
        for record in song.audioAssets ?? [] where record.origin != .stem { #expect(guestFiles.has(record.sha256), "the guest received \(record.id)") }
        #expect(!guestFiles.has(stem.sha256) && boris.missingSounds, "stems stay on the host: \"audio on host's device\"")
        harness.host.offerStems()
        harness.settle(1)
        #expect(guestFiles.has(stem.sha256) && !boris.missingSounds)
    }
}
