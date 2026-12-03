import Testing
import Foundation
@testable import MusicDomain

/// 61 · J: the room's operations (architect §A2.4, §B3 `RoomOpsTests`): diff → apply is the identity on songs that
/// set every model field, bulk edits travel as `replaceChildren`, and the completeness test makes any gap visible
/// (D60-6): every key of `Project` is a room field, a list or excluded with a reason, and every field builds 60 and 61
/// added is carried.
struct RoomOpsTests {
    /// Applies the diff from `before` to `after` on `before` and checks the room's part of the song is `after`'s.
    func roundTrip(_ before: Project, _ after: Project, _ comment: Comment? = nil) throws {
        let ops = RoomDiff.ops(from: before, to: after)
        #expect(ops.count <= RoomProtocol.maximumOpsPerBatch, comment)
        let outcome = try RoomApply.apply(ops, to: before)
        #expect(outcome.dropped.isEmpty, comment)
        #expect(try RoomFixtures.shared(outcome.project) == RoomFixtures.shared(after), comment)
        // Through the wire, too (JSON numbers come back as `.int` when integral).
        let wire = try JSONDecoder().decode([RoomOp].self, from: JSONEncoder().encode(ops))
        #expect(try RoomFixtures.shared(RoomApply.apply(wire, to: before).project) == RoomFixtures.shared(after), comment)
    }

    @Test func diffThenApplyIsTheIdentityOnEveryKitchenSinkSong() throws {
        let songs = try RoomFixtures.kitchenSinks()
        #expect(songs.count >= 6)
        let empty = Project(name: "Empty")
        for song in songs {
            try roundTrip(empty, song, "from an empty song to \(song.name)")
            try roundTrip(song, empty, "back to empty from \(song.name)")
            #expect(RoomDiff.ops(from: song, to: song).isEmpty)
        }
        for (a, b) in zip(songs, songs.dropFirst()) { try roundTrip(a, b, "\(a.name) → \(b.name)") }
    }

    @Test func excludedKeysNeverTravel() throws {
        var a = Project.demo(), b = a
        b.revision += 7; b.modified = Date(timeIntervalSince1970: 0); b.editLog = ["x"]; b.id = UUID()
        #expect(RoomDiff.ops(from: a, to: b).isEmpty)
        a.bpm = 99
        let ops = RoomDiff.ops(from: b, to: a)
        #expect(ops == [.set(.bpm, .int(99))])
    }

    @Test func randomEditsRoundTrip() throws {
        var random = RoomRandom(seed: 7)
        var song = Project.demo()
        try song.addMelody(name: "Lead")
        var checked = 0
        for _ in 0..<300 {
            guard let next = RoomFixtures.randomEdit(song, &random, author: "A") else { continue }
            try roundTrip(song, next)
            song = next; checked += 1
        }
        #expect(checked > 150)
    }

    @Test func orderAndPresenceAreExact() throws {
        var a = Project.demo()
        a.markers = nil
        var b = a
        b.markers = []          // present but empty is not the same song as nil
        try roundTrip(a, b)
        try roundTrip(b, a)
        // Reversing a pattern's drums sets the children's order.
        var c = a
        c.patterns[1].drums.reverse()
        let ops = RoomDiff.ops(from: a, to: c)
        #expect(ops.count == 1)
        if case .orderChildren(.pattern(let id), .drums, _)? = ops.first { #expect(id == a.patterns[1].id) } else { Issue.record("expected orderChildren") }
        try roundTrip(a, c)
        // A pattern's notes going from nil to some and back.
        var d = a
        d.patterns[0].notes = nil
        var e = d
        e.patterns[0].notes = [NoteEvent(tick: 0, pitch: 64)]
        try roundTrip(d, e)
        try roundTrip(e, d)
    }

    @Test func bulkEditsTravelAsOneReplacement() throws {
        var a = Project(name: "Bulk", bars: 8)
        var b = a
        b.patterns[1].drums = (0..<600).map { DrumEvent(tick: $0 * 48, pad: $0 % 4, velocity: 90) }
        let ops = RoomDiff.ops(from: a, to: b)
        #expect(ops.count == 1)
        guard case .replaceChildren(.pattern(let id), .drums, let values)? = ops.first else { Issue.record("expected replaceChildren"); return }
        #expect(id == a.patterns[1].id && values.count == 600)
        try roundTrip(a, b)
        // A regeneration of many patterns stays within one batch.
        for index in 0..<4 { try a.addMelody(name: "M\(index)") }
        var c = a
        for index in c.patterns.indices { c.patterns[index].notes = (0..<200).map { NoteEvent(tick: $0 * 64, duration: 60, pitch: 60 + $0 % 12, velocity: 90) } }
        #expect(RoomDiff.ops(from: a, to: c).count <= RoomProtocol.maximumOpsPerBatch)
        try roundTrip(a, c)
    }

    @Test func opsWhoseTargetIsGoneAreDroppedNotFatal() throws {
        var song = Project.demo()
        try song.addMelody(name: "Lead")
        let melody = song.tracks[3]
        var noted = song
        let index = try #require(noted.patterns.firstIndex { $0.id == melody.clips[0].patternID })
        noted.patterns[index].notes = [NoteEvent(tick: 0, pitch: 67)]
        let ops = RoomDiff.ops(from: song, to: noted)
        // Someone deleted the melody track (and its pattern) meanwhile: the note has nowhere to go.
        var deleted = song
        try deleted.deleteTrack(melody.id)
        let outcome = try RoomApply.apply(ops, to: deleted)
        #expect(!outcome.dropped.isEmpty && outcome.applied.allSatisfy { if case .upsert(.note, _) = $0 { return false }; return true })
        #expect(try RoomFixtures.shared(outcome.project) == RoomFixtures.shared(deleted))
        // An upsert to an element that is gone brings it back (the host's tombstones refuse that from anyone but the
        // deleter; RoomReconnectTests).
        // An invalid result throws (the host rejects the whole batch).
        #expect(throws: (any Error).self) { try RoomApply.apply([.set(.bpm, .int(999))], to: song) }
    }

    // MARK: Completeness (D60-6)

    @Test func everyKeyOfTheSongIsRegisteredOrExcluded() throws {
        #expect(RoomSchema.unregisteredKeys.isEmpty, "Project keys the room neither carries nor excludes: \(RoomSchema.unregisteredKeys)")
        let keys = Set(RoomSchema.projectKeys)
        // No stale registrations either.
        for field in RoomField.allCases { #expect(keys.contains(field.rawValue), "RoomField.\(field) is not a key of Project") }
        for list in RoomSchema.topLevel { #expect(keys.contains(RoomSchema.specs[list]!.key), "\(list) is not a key of Project") }
        for key in RoomSchema.excluded.keys { #expect(keys.contains(key), "excluded \(key) is not a key of Project") }
        // Excluded keys are only local ones.
        #expect(Set(RoomSchema.excluded.keys) == ["id", "schemaVersion", "revision", "modified", "performanceTakes", "editLog", "recentlyDeleted"])
    }

    /// The labels of a value's stored properties (its synthesized coding keys).
    static func labels(_ value: Any) -> Set<String> { Set(Mirror(reflecting: value).children.compactMap(\.label)) }

    @Test func everyFieldBuilds60And61AddedIsCarried() throws {
        let instances: [String: Any] = [
            "AudioTrack": AudioTrack(name: "x"), "AudioClip": AudioClip(assetID: UUID(), start: 0, offset: 0, duration: 1),
            "AudioAssetRecord": AudioAssetRecord(sha256: String(repeating: "a", count: 64), byteCount: 64, sampleRate: 48000, duration: 1),
            "Project": Project(name: "x"), "SectionBacking": SectionBacking(), "Clip": Clip(patternID: UUID(), start: 0, length: barTicks),
            "Track": Track(role: .melody),
        ]
        let songs = try RoomFixtures.kitchenSinks()
        let texts = try songs.map { String(decoding: try Build60ContractTests.sortedJSON($0), as: UTF8.self) }
        for entry in RoomDiff.fieldsSince59 {
            let parts = entry.split(separator: ".").map(String.init)
            let instance = try #require(instances[parts[0]], "a sample \(parts[0])")
            #expect(Self.labels(instance).contains(parts[1]), "\(entry) is still a field (rename it in RoomDiff.fieldsSince59)")
            #expect(texts.contains { $0.contains("\"\(parts[1])\":") }, "\(entry) is set in a kitchen-sink song, so the identity test carries it")
        }
        // Each element travels whole (its own JSON), so a new field of an element needs no code; a new key of the song
        // does (everyKeyOfTheSongIsRegisteredOrExcluded).
        let empty = Project(name: "Empty")
        for song in songs { try roundTrip(empty, song) }
    }

    @Test func mergeCarriesTheNewFieldsAndRoomRecordings() throws {
        let base = try Golden60.compHarmony()
        var theirs = base
        theirs.mastering = Mastering()
        theirs.markers = [Marker(tick: 0, text: "start")]
        theirs.tracks[2].guideVoice = nil
        theirs.tracks[1].color = 3
        var take = base.audioAssets![0]; take.id = UUID()
        theirs.audioAssets!.append(take)
        var clip = AudioClip(assetID: take.id, start: 3 * barTicks, offset: 0, duration: 0.5); clip.id = UUID()
        theirs.audioTracks![0].clips.append(clip)
        theirs.normalizeSchema()
        try theirs.validate()
        // A co-author copy: the scalars and markers merge, their recordings stay theirs.
        let coAuthor = try ProjectMerge.merge(base: base, mine: base, theirs: theirs)
        #expect(coAuthor.project.mastering == Mastering() && coAuthor.project.markers?.count == 1 && coAuthor.project.tracks[1].color == 3)
        #expect(coAuthor.project.audioTracks == base.audioTracks && coAuthor.project.schemaVersion == 18)
        // A room: recordings are shared, so their clip and take arrive.
        let room = try ProjectMerge.merge(base: base, mine: base, theirs: theirs, options: .room)
        #expect(room.project.audioTracks![0].clips.contains { $0.id == clip.id } && room.project.audioAssets!.contains { $0.id == take.id })
    }
}
