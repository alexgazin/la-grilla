import Testing
import Foundation
import AudioDSP
@testable import MusicDomain

/// 59 · Old songs stay byte-identical: classic and build-58 songs send no expression, export no
/// program changes they did not ask for, pack the same remix links and route the same banks; the
/// new fields (recorded instruments and kits, own pads, note expression) travel through remix links
/// and merges, and links without them stay version 1.
struct Build59CompatibilityTests {
    static func classicSongs() throws -> [Project] { [Project.demo(), try GoldenSongs.handpan(), try Golden58.melodyDemo()] }

    @Test func oldSongsSendNoExpressionAndKeepTheirFeel() throws {
        for project in try Self.classicSongs() {
            #expect(project.kernelExpression().isEmpty, "count 0 is bit-identical")
            #expect(InstrumentResolver.tiers(project, availability: .coreOnly).allSatisfy { $0.value == .core })
            #expect(ExportTier.plan(project, availability: .coreOnly) == TierNotice() || !ExportTier.plan(project, availability: .coreOnly).isNeeded)
        }
        // The 58 studio sounds keep the 58 release, curve and spread, so their goldens hold.
        var song = Project.demo()
        song.tracks[0].studioSound = "piano-v2"
        let feel = song.kernelFeel()
        #expect(feel.count == 3 && feel[0].releaseSeconds == TrackFeel.pianoRelease && feel[0].velocityCurve == TrackFeel.studioCurve)
        #expect(song.kernelExpression().isEmpty)
    }

    @Test func oldSongsExportTheSameMIDI() throws {
        for project in try Self.classicSongs() {
            let notes = Compiler.notes(project)
            #expect(MIDIExtras.events(project, notes: notes, range: 0..<project.length).isEmpty)
        }
    }

    @Test func classicRemixLinksStayVersionOneAndByteIdentical() throws {
        for var project in try Self.classicSongs() {
            project.license = SongLicense.attribution.rawValue
            let payload = try RemixLink.payload(project, author: "Ann")
            let bytes = try #require(Base64URL.decode(payload))
            #expect(bytes.first == 1, "No expression: version 1")
            let json = String(decoding: try #require(LZW.decode(Array(bytes.dropFirst()))), as: UTF8.self)
            #expect(!json.contains("\"ko\""), "No own pads: no new key")
            #expect(payload == (try RemixLink.payload(project, author: "Ann", expression: false)))
            if let shared = try? RemixLink.share(project, author: "Ann") {
                let link = try RemixLink.link(project, author: "Ann")
                #expect(!shared.droppedExpression && shared.url == link)
            }
        }
    }

    @Test func remixLinksCarryInstrumentsOwnPadsAndExpression() throws {
        try InstrumentFixtures.with {
            var project = try Golden58.melodyDemo()
            project.license = SongLicense.attribution.rawValue
            let own = try InstrumentFixtures.padSample("My kick", seed: 7)
            project.tracks[1].padSamples = [0: own.asset]
            try project.setKit("kit-brushes")
            try project.setInstrument("strings-ensemble", track: 0)
            let melody = project.tracks.count - 1
            let pattern = try #require(project.patterns.firstIndex { $0.id == project.tracks[melody].clips[0].patternID })
            let expression = NoteExpression(bend: [BendPoint(tick: 0, cents: -80.5), BendPoint(tick: 120, cents: 0)], vibrato: Vibrato(rateHz: 5.5, depthCents: 40, delayTicks: 240))
            project.patterns[pattern].notes?[0].expression = expression
            try project.validate()
            let payload = try RemixLink.payload(project, author: nil)
            #expect(Base64URL.decode(payload)?.first == 2, "Expression: version 2")
            let opened = try RemixLink.project(from: payload)
            #expect(opened.tracks[1].studioSound == "kit-brushes" && opened.tracks[1].studioKitOwnPads == [0])
            #expect(opened.tracks[0].studioSound == "strings-ensemble")
            let notes = opened.patterns.flatMap { $0.notes ?? [] }
            #expect(notes.contains { $0.expression == expression }, "Bends and vibrato arrive")
            #expect(notes.filter { $0.expression != nil }.count == 1)
            // Without expression the same song is a version-1 link; the receiver plays it plain.
            let plain = try RemixLink.payload(project, author: nil, expression: false)
            #expect(Base64URL.decode(plain)?.first == 1)
            #expect(try RemixLink.project(from: plain).patterns.allSatisfy { ($0.notes ?? []).allSatisfy { $0.expression == nil } })
        }
    }

    @Test func aLinkTooLongWithExpressionDropsItAndSaysSo() throws {
        var project = Project.demo()
        project.license = SongLicense.attribution.rawValue
        try project.addMelody(name: "Voice")
        let pattern = try #require(project.patterns.firstIndex { $0.id == project.tracks[3].clips[0].patternID })
        // 64 sung sixteenths: a short plain link.
        project.patterns[pattern].notes = (0..<64).map { NoteEvent(tick: $0 * 60, duration: 60, pitch: 60 + $0 % 12) }
        try project.validate()
        let prefix = RemixLink.scheme + "://remix#"
        let plain = try RemixLink.payload(project, author: nil)
        // Sixteen different bend points and a vibrato on every note: too long for a link.
        for index in 0..<64 {
            let bends = (0..<16).map { BendPoint(tick: $0 * 3, cents: Double((index * 31 + $0 * 17) % 4000) - 2000) }
            project.patterns[pattern].notes?[index].expression = NoteExpression(bend: bends, vibrato: Vibrato(rateHz: 3 + Double(index % 6), depthCents: Double(index % 200)))
        }
        try project.validate()
        let full = try RemixLink.payload(project, author: nil)
        let stripped = try RemixLink.payload(project, author: nil, expression: false)
        #expect(full.count > plain.count && stripped == plain)
        #expect(prefix.count + full.count > RemixLink.maximumLength && prefix.count + plain.count <= RemixLink.maximumLength,
                "The case under test: \(plain.count) → \(full.count)")
        switch (prefix.count + full.count <= RemixLink.maximumLength, prefix.count + plain.count <= RemixLink.maximumLength) {
        case (true, _): #expect(!(try RemixLink.share(project, author: nil)).droppedExpression)
        case (false, true):
            let shared = try RemixLink.share(project, author: nil)
            #expect(shared.droppedExpression && shared.url.absoluteString == prefix + plain)
        case (false, false): #expect(throws: RemixLink.Failure.tooLong) { try RemixLink.share(project, author: nil) }
        }
        // A version-1 link with long rows is damaged; a version from the future asks for an update.
        let tampered = Base64URL.encode([1] + Array(Base64URL.decode(full)!.dropFirst()))
        #expect(throws: RemixLink.Failure.damaged) { try RemixLink.project(from: tampered) }
        let future = Base64URL.encode([3] + Array(Base64URL.decode(full)!.dropFirst()))
        #expect(throws: RemixLink.Failure.newerVersion) { try RemixLink.project(from: future) }
        #expect(NoteRow.expression([500, 400, 0]) == NoteExpression(vibrato: Vibrato(rateHz: 5, depthCents: 40)))
        #expect(NoteRow.expression([0, 0, 0]) == nil && NoteRow.expression([0, 0, 0, 10]) == nil && NoteRow.expression([1300, 0, 0]) == nil)
        #expect(NoteRow.numbers(nil).isEmpty && NoteRow.numbers(NoteExpression()).isEmpty)
    }

    @Test func mergesCarryInstrumentsOwnPadsAndExpression() throws {
        try InstrumentFixtures.with {
            let base = try Golden58.melodyDemo()
            var theirs = base
            try theirs.setInstrument("rhodes", track: 0)
            try theirs.setKit("kit-studio")
            theirs.tracks[1].studioKitOwnPads = [3]
            let melody = base.tracks.count - 1
            let pattern = try #require(base.patterns.firstIndex { $0.id == base.tracks[melody].clips[0].patternID })
            theirs.patterns[pattern].notes?[0].expression = NoteExpression(vibrato: Vibrato(rateHz: 6, depthCents: 30))
            let merged = try ProjectMerge.merge(base: base, mine: base, theirs: theirs)
            #expect(merged.project.tracks[0].studioSound == "rhodes" && merged.project.tracks[1].studioSound == "kit-studio")
            #expect(merged.project.tracks[1].studioKitOwnPads == [3], "Their pad samples did not change, so their own pads merge")
            #expect(merged.project.patterns[pattern].notes?[0].expression == NoteExpression(vibrato: Vibrato(rateHz: 6, depthCents: 30)))
            // Their samples changed: mine stay, and so do my own pads.
            var changed = theirs
            let sample = try InstrumentFixtures.padSample("Their kick", seed: 9)
            changed.tracks[1].padSamples = [3: sample.asset]
            var mine = base
            mine.tracks[1].studioKitOwnPads = nil
            let kept = try ProjectMerge.merge(base: base, mine: mine, theirs: changed)
            #expect(kept.project.tracks[1].studioKitOwnPads == nil && kept.report.keptSounds >= 1)
            // A track they added keeps its instrument id but not own pads without samples.
            var added = base
            try added.addMelody(name: "Horns")
            try added.setInstrument("brass-section", track: added.tracks.count - 1)
            let grown = try ProjectMerge.merge(base: base, mine: base, theirs: added)
            #expect(grown.project.tracks.last?.studioSound == "brass-section")
        }
    }

    @Test func newSongDefaultsChangeNothingWithoutAGenreOrUnderUITests() throws {
        let base = Project.demo()
        var a = base, b = base
        SoundDefaults(instruments: true).apply(to: &a, genre: .jazz)
        SoundDefaults(instruments: false).apply(to: &b, genre: .jazz)
        #expect(a != b, "The shipped catalog has a jazz kit, bass and lead: they apply only with the flag")
        #expect(b.tracks.allSatisfy { $0.studioSound == nil || StudioSound(rawValue: $0.studioSound ?? "") != nil }, "Without it: the 58 new song")
        #expect(!Build59Launch(arguments: ["--uitesting"]).genreInstruments && Build59Launch(arguments: ["--uitesting", "--sound-defaults=59"]).genreInstruments)
    }

    @Test func theRoutesOfAnOldSongAreTheSame() throws {
        var project = Project.demo()
        project.tracks[0].studioSound = "piano-v2"
        var library = SampleLibrary()
        library.insertStudio(try #require(try PreparedStudioBank.make(id: "piano-v2", pcm: Golden58.piano())))
        try library.withRoutes(for: project) { tracks, pads in
            let routes = UnsafeBufferPointer(start: tracks, count: 8)
            #expect(routes[0] != nil && routes[1] == nil && routes[2] == nil)
            #expect(UnsafeBufferPointer(start: pads, count: 16).allSatisfy { $0 == nil })
        }
        #expect(library.tiers(for: project) == [project.tracks[0].id: .core])
    }
}
