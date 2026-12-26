import Testing
import Foundation
@testable import MusicDomain

/// 65 · R · Andrey on build 64: the track "feels boring and toy-like", the sounds "lack volume and a
/// denser, beautiful fill", the keys are "only distantly like keys". The generators set every part in
/// the middle, one classic room for every style (and no send at all without the studio), close chords
/// in one octave, no bed, nothing doubled, no swell into a chorus, a brass lead as one line and a
/// cello as short notes. `TextureSpec` and `Texture` give each style its voicings, places, room, bed,
/// chorus octaves, horn section, bowed legato and arc, as ordinary data the musician can change.
@Suite struct Build65TextureTests {
    static let jazzBrass = "jazz with brass"
    static let britishCello = "British jazz with cello"

    // MARK: Helpers

    /// `chords`: the instrument an answer picks for them, with no lead.
    static func backing(_ style: String, on project: Project = Project.demo(), form: BackingBrief.Form = .free, chords: String? = nil) throws -> Project {
        let brief = BackingBrief(style: style, form: form)
        var plan = RulesBackingComposer.plan(brief, project: project)
        if let chords { plan.instruments = .init(chords: chords, bass: plan.instruments?.bass, melody: "", drums: plan.instruments?.drums) }
        return try ClaudeBacking.candidate(plan, brief: brief, project: project).project
    }

    static func plain<T>(_ make: () throws -> T) rethrows -> T { try Texture.$bypassed.withValue(true) { try make() } }

    static func wholeSong(_ text: String) throws -> WholeSongDraft {
        try #require(try WholeSongPipeline.run(WholeSongBrief(text: text), mode: .rules, defaults: SoundDefaults()).draft)
    }

    /// The chord track's notes grouped by onset, inside a part.
    static func chords(_ project: Project, in section: Section) -> [[Int]] {
        let notes = Compiler.notes(project).filter { $0.track == 0 && $0.tick >= section.start && $0.tick < section.start + section.length }
        return Dictionary(grouping: notes, by: \.tick).sorted { $0.key < $1.key }.map { $0.value.map(\.pitch).sorted() }
    }

    static func mean(_ values: [Int]) -> Double { values.isEmpty ? 0 : Double(values.reduce(0, +)) / Double(values.count) }

    /// Velocities of a track's notes inside the parts of one role.
    static func velocities(_ project: Project, track: Int, role: ArrangementDynamics.Role) -> [Int] {
        let roles = Texture.partRoles(project)
        let ranges = project.sections.indices.filter { roles[$0] == role }.map { project.sections[$0].start..<(project.sections[$0].start + project.sections[$0].length) }
        return Compiler.notes(project).filter { note in note.track == track && ranges.contains { $0.contains(note.tick) } }.map(\.velocity)
    }

    // MARK: Measuring the mix offline

    struct Mix: CustomStringConvertible {
        var lufs: Double, width: Double, correlation: Double
        var description: String { String(format: "%.1f LUFS, side/mid %.1f dB, L/R correlation %.2f", lufs, width, correlation) }
    }

    /// Integrated loudness, side/mid energy (dB) and L/R correlation of the whole mix over `bars`.
    static func measure(_ project: Project, bars: Range<Int>) async throws -> Mix {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("texture-" + UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        var song = project
        // No sample banks on the test machine: the kit and a sampled guide play the built-in voices.
        for index in song.tracks.indices {
            if song.tracks[index].role == .drums { song.tracks[index].studioSound = nil }
            song.tracks[index].instrumentSample = nil
        }
        let settings = WAVSettings(sampleRate: 48_000, bitDepth: 16, tailSeconds: 0, dither: false)
        _ = try await OfflineRenderer.render(song, to: url, settings: settings, range: (bars.lowerBound * barTicks)..<min(song.length, bars.upperBound * barTicks))
        let wav = try LoudnessMeter.readWAV(url)
        let left = wav.channels[0], right = wav.channels[min(1, wav.channels.count - 1)]
        var mid = 0.0, side = 0.0, lr = 0.0, ll = 0.0, rr = 0.0
        for (l, r) in zip(left, right) {
            let a = Double(l), b = Double(r)
            mid += (a + b) * (a + b) / 4; side += (a - b) * (a - b) / 4; lr += a * b; ll += a * a; rr += b * b
        }
        return Mix(lufs: LoudnessMeter.measure(channels: wav.channels, rate: wav.rate).integratedLUFS,
                   width: 10 * log10(max(side, 1e-15) / max(mid, 1e-15)), correlation: lr / max(sqrt(ll * rr), 1e-15))
    }

    // MARK: The spec and its presets

    @Test func eachStyleFamilyHasItsTexture() {
        let british = TextureSpec.preset(words: Self.britishCello)
        // 84: no held layer under modern jazz unless the words ask for one (a string bed lay under GoGo Penguin).
        #expect(british.space == .hall && british.voicing == .quartal && british.bed == .none && british.width >= 0.7)
        #expect(TextureSpec.preset(words: "британский джаз с виолончелью") == british && TextureSpec.preset(words: "ECM chamber jazz") == british)
        let jazz = TextureSpec.preset(words: Self.jazzBrass)
        #expect(jazz.space == .room && jazz.voicing == .drop2 && jazz.bed == .none)
        #expect(TextureSpec.preset(words: "минимализм").voicing == .cluster && TextureSpec.preset(words: "minimalism").space == .hall)
        #expect(TextureSpec.preset(words: "big band").arc == .strong && TextureSpec.preset(words: "funk").horns == .stabs)
        let trap = TextureSpec.preset(words: "trap")
        #expect(trap.reverbSpace == .room && trap.room == .dry, "hip-hop: the small tight room, dry sends")
        #expect(TextureSpec.preset(words: "boom bap").reverbSpace == nil, "the classic room")
        #expect(TextureSpec.preset(words: "piano ballad").space == .hall && TextureSpec.preset(words: "piano ballad").bed == .strings)
        // Every genre and every style band has one; an unknown text gets the default.
        #expect(BeatPreset.Genre.allCases.allSatisfy { TextureSpec.preset(style: $0.rawValue) != nil })
        #expect(StyleBand.styles.allSatisfy { TextureSpec.preset(style: StyleBand.textureAlias[$0.band.id] ?? $0.band.id) != nil }, "\(StyleBand.styles.map(\.band.id))")
        #expect(TextureSpec.preset(for: nil) == TextureSpec() && TextureSpec.preset(words: "xyzzy") == TextureSpec())
        // Acoustic styles never ask for the synth pad.
        for genre: BeatPreset.Genre in [.jazz, .world, .acoustic, .boomBap, .lofi] { #expect(TextureSpec.preset(for: genre).bed != .pad, "\(genre)") }
        // A plain value: out-of-range numbers are clamped.
        let wild = TextureSpec(send: 4, width: -1, hornVoices: 9)
        #expect(wild.send == 1 && wild.width == 0 && wild.hornVoices == 3 && TextureSpec(send: .nan).send == 0)
        #expect(TextureSpec(send: 0.08).room == .dry && TextureSpec(send: 0.18).room == .little && TextureSpec(send: 0.3).room == .spacious)
    }

    // MARK: Voicings

    @Test func styleVoicingsStayInTheKeyAndTheirRegister() throws {
        let scale: Set<Int> = [0, 2, 4, 5, 7, 9, 11]
        let progression = [Chord(root: 2, quality: .m7), Chord(root: 7, quality: .seventh), Chord(root: 0, quality: .maj7),
                           Chord(root: 9, quality: .minor), Chord(root: 5, quality: .major), Chord(root: 11, quality: .m7b5), Chord(root: 7, quality: .sus4)]
        let register = 48...84
        for style in ChordVoicing.allCases {
            let voiced = VoiceLeading.voicings(progression, style: style, register: register, scale: scale)
            #expect(voiced.count == progression.count)
            for (chord, notes) in zip(progression, voiced) {
                let notes = try #require(notes, "\(style) \(chord.symbol)")
                let classes = Set(notes.map { $0 % 12 })
                let tones = Set(chord.effectiveIntervals.map { (chord.root + $0) % 12 })
                #expect(notes.allSatisfy(register.contains) && notes.count >= 3 && Set(notes).count == notes.count, "\(style) \(chord.symbol): \(notes)")
                #expect(classes.isSubset(of: tones.union(scale)), "\(style) \(chord.symbol) stays in the key: \(notes)")
                let third = chord.effectiveIntervals.first { [3, 4, 5, 2].contains($0 % 12) }.map { (chord.root + $0) % 12 }
                #expect(third.map(classes.contains) ?? true, "\(style) \(chord.symbol) keeps its third (or sus): \(notes)")
                let span = (notes.max() ?? 0) - (notes.min() ?? 0)
                switch style {
                case .close: break
                case .spread, .drop2: #expect(span > 12, "\(style) \(chord.symbol) opens past the octave: \(notes)")
                case .quartal:
                    let gaps = zip(notes, notes.dropFirst()).map { $1 - $0 }
                    if chord.quality == .m7 || chord.quality == .seventh || chord.quality == .maj7 { #expect(gaps.filter { $0 == 5 }.count >= 2, "\(chord.symbol) in fourths: \(notes)") }
                case .cluster:
                    if chord.quality != .m7b5 { #expect(zip(notes, notes.dropFirst()).contains { $1 - $0 <= 2 }, "\(chord.symbol) has its second: \(notes)") }
                }
            }
            // Voice-led: from chord to chord the voices move little (the nearest note of the one before).
            for (a, b) in zip(voiced, voiced.dropFirst()) {
                guard let a, let b else { continue }
                let moves = b.map { note in a.map { abs($0 - note) }.min() ?? 0 }
                #expect(Self.mean(moves) <= 4, "\(style): \(a) → \(b)")
            }
        }
        // A chord the musician shaped keeps its notes.
        #expect(VoiceLeading.voicings([Chord(root: 0, quality: .major, inversion: 1)], style: .drop2, register: register, scale: scale) == [nil])
        // Registers follow the instrument: a cello section voices below A4, over a bass from A2.
        #expect(VoiceLeading.register(for: InstrumentCatalog.entry("cellos"), hasBass: true) == 45...69)
        #expect(VoiceLeading.register(for: InstrumentCatalog.entry("brass-section"), hasBass: true) == 50...81)
        #expect(VoiceLeading.register(family: nil, hasBass: false) == 40...84)
        #expect(VoiceLeading.density([50, 55, 60, 65], energy: .calm) == [50, 60, 65] && VoiceLeading.density([50, 55, 60, 65], energy: .dense) == [50, 55, 60, 65, 77])
    }

    @Test func aPartPlaysItsVoicingAndNothingElseMoves() throws {
        var song = Project.demo()
        let plain = Compiler.notes(song)
        let verse = song.sections[0]
        song.sections[0].backing = SectionBacking(voicing: .drop2)
        let voiced = Compiler.notes(song)
        #expect(plain.filter { $0.track != 0 } == voiced.filter { $0.track != 0 }, "Drums, bass and melodies play as before")
        let range = verse.start..<(verse.start + verse.length)
        #expect(plain.filter { $0.track == 0 && !range.contains($0.tick) } == voiced.filter { $0.track == 0 && !range.contains($0.tick) },
                "The other parts keep their chords")
        let before = Dictionary(grouping: plain.filter { $0.track == 0 && range.contains($0.tick) }, by: \.tick).mapValues { $0.map(\.pitch).sorted() }
        let after = Dictionary(grouping: voiced.filter { $0.track == 0 && range.contains($0.tick) }, by: \.tick).mapValues { $0.map(\.pitch).sorted() }
        #expect(before.keys.sorted() == after.keys.sorted(), "Same rhythm")
        #expect(after.values.allSatisfy { $0.count == 4 && ($0.max()! - $0.min()!) > 12 }, "Four voices past the octave: \(after.values.sorted { $0[0] < $1[0] })")
        #expect(before.values.allSatisfy { ($0.max()! - $0.min()!) <= 12 }, "Before: close chords in one octave")
        // Without a bass track the left hand plays the root under the voicing.
        var bare = song
        bare.tracks.removeAll { $0.role == .bass }
        let low = Compiler.notes(bare).filter { $0.track == 0 && range.contains($0.tick) }
        let chord = try #require(BackingEditor.chordSlots(bare, sectionID: verse.id).first?.chord)
        #expect(low.filter { $0.tick == verse.start }.map(\.pitch).min().map { $0 % 12 } == chord.root % 12)
    }

    // MARK: Off under UI tests

    @Test func theTextureIsOffWhereTheGenreBandIs() throws {
        #expect(Texture.enabled == Build59Launch.current.genreInstruments)
        var song = Project.demo()
        Self.plain { Texture.apply(TextureSpec.preset(words: Self.britishCello), to: &song) }
        #expect(song == Project.demo() || song.tracks.map(\.pan) == Project.demo().tracks.map(\.pan) && song.sections.allSatisfy { $0.backing?.voicing == nil })
        // Deterministic: the same song and spec give the same texture.
        let made = try Self.plain { try Self.backing(Self.britishCello) }
        var a = made, b = made
        Texture.apply(TextureSpec.preset(words: Self.britishCello), to: &a)
        Texture.apply(TextureSpec.preset(words: Self.britishCello), to: &b)
        #expect(Compiler.notes(a) == Compiler.notes(b) && a.tracks.map(\.pan) == b.tracks.map(\.pan) && a.masterFX == b.masterFX && a.sections == b.sections)
    }

    // MARK: Jazz with brass

    @Test func jazzWithBrassGetsAHornSection() async throws {
        let demo = Project.demo()
        let before = try Self.plain { try Self.backing(Self.jazzBrass) }
        let after = try Self.backing(Self.jazzBrass)
        let chords = try #require(after.tracks.first { $0.role == .harmony })
        #expect(chords.studioSound == "brass-section", "The style band's horns play the chords")
        #expect(before.tracks.allSatisfy { $0.pan == 0 } && before.masterFX?.space == nil)
        // Places: the horns to the right, the sax to the left, drums and bass in the middle.
        let lead = try #require(InstrumentTargets.melodies(after).first)
        #expect(chords.pan > 0.15 && after.tracks[lead].pan < -0.1, "\(after.tracks.map(\.pan))")
        #expect(after.tracks.filter { $0.role == .drums || $0.role == .bass }.allSatisfy { $0.pan == 0 })
        #expect(after.masterFX?.space == nil && after.tracks.prefix(demo.tracks.count).map(\.gain) == demo.tracks.map(\.gain), "The classic room; the musician's levels stay")
        // The section holds drop-2 chords (no broken chords on brass), fuller than the close triads.
        #expect(after.sections.allSatisfy { $0.backing?.voicing == .drop2 && ![.broken, .arpeggio, .strum].contains($0.backing?.texture ?? .sustain) })
        // The first verse-like part (jazz forms name it Head or Theme, `StyleForms`).
        let verse = try #require(after.sections.first { StyleHarmony.kind(of: $0.name) == .verse })
        let held = Self.chords(after, in: verse), close = Self.chords(before, in: verse)
        #expect(held.allSatisfy { $0.count >= 4 && $0.max()! - $0.min()! > 12 }, "\(held.prefix(4))")
        #expect(close.contains { $0.count < 4 || $0.max()! - $0.min()! <= 12 }, "\(close.prefix(4))")
        // The arc: a fill and a crash into each chorus; the lead opens up in the chorus.
        let roles = Texture.partRoles(after)
        for index in after.sections.indices.dropLast() where roles[index + 1] == .chorus && roles[index] != .chorus {
            #expect(after.sections[index].transition?.crash == true, "\(after.sections[index].name)")
        }
        #expect(Self.mean(Self.velocities(after, track: lead, role: .chorus)) > Self.mean(Self.velocities(after, track: lead, role: .verse)) + 6)
        // Measured (no studio on the demo song, so before it rendered exactly mono).
        let mixBefore = try await Self.measure(before, bars: 4..<20), mixAfter = try await Self.measure(after, bars: 4..<20)
        print("Jazz with brass (backing): before \(mixBefore); after \(mixAfter)")
        // Since 65's instrument realism the plain backing is stereo too (its chosen voices spread
        // by pitch, about −19 dB): the section still widens it.
        #expect(mixAfter.width > -25 && mixAfter.width > mixBefore.width, "width \(mixBefore.width) → \(mixAfter.width) dB")
        #expect(abs(mixAfter.lufs - mixBefore.lufs) < 3, "loudness \(mixBefore.lufs) → \(mixAfter.lufs)")
    }

    // MARK: British jazz with cello

    @Test func britishJazzWithCelloHoldsQuartalChordsInAHall() async throws {
        // 84: a cello named alone leads over the piano (`aLineInstrumentNamedAloneLeads`); an answer may still give a section of cellos the chords.
        let before = try Self.plain { try Self.backing("British jazz", chords: "cellos") }
        let after = try Self.backing("British jazz", chords: "cellos")
        let chords = try #require(after.tracks.first { $0.role == .harmony })
        #expect(chords.studioSound == "cellos")
        #expect(chords.pan < -0.15 && after.masterFX?.space == .hall, "\(after.tracks.map(\.pan))")
        // Bowed: long chords, never broken; voiced in fourths inside the cellos' reach.
        #expect(after.sections.allSatisfy { $0.backing?.voicing == .quartal && [.sustain, .pad].contains($0.backing?.texture ?? .sustain) })
        #expect(before.sections.contains { $0.backing?.texture == .broken }, "Before: broken chords on cellos")
        let notes = Compiler.notes(after).filter { $0.track == 0 }
        #expect(notes.allSatisfy { (36...76).contains($0.pitch) }, "\(Set(notes.map(\.pitch)).sorted())")
        #expect(Self.mean(notes.map(\.duration)) > 2 * Self.mean(Compiler.notes(before).filter { $0.track == 0 }.map(\.duration)), "long notes")
        // The chords already sustain: no bed on top.
        #expect(!after.tracks.contains(where: Texture.isBed))
        let mixBefore = try await Self.measure(before, bars: 4..<20), mixAfter = try await Self.measure(after, bars: 4..<20)
        print("British jazz with cello (backing): before \(mixBefore); after \(mixAfter)")
        // The per-voice trims (`VoiceLevel`) play the built-in voice standing in for the cellos at a
        // recording's level, 8.5 dB under the built-in kit and bass in the middle: less of this render
        // is the cellos' side (−24 to −27 dB), still a stereo hall. (The cellos
        // play the chords here; the solo cello's own trim does not reach this render.)
        // Since 65's instrument realism the plain backing is stereo as well (its broken chords spread
        // by pitch, about −20 dB); the held, panned cellos in the hall stay clearly stereo.
        #expect(mixAfter.width > -28, "width \(mixBefore.width) → \(mixAfter.width) dB")
    }

    @Test func wholeSongsTakeTheirRoomAndKeepTheGuideInTheMiddle() async throws {
        for text in [Self.jazzBrass, Self.britishCello] {
            let before = try Self.plain { try Self.wholeSong(text) }
            let after = try Self.wholeSong(text)
            let guide = try #require(after.guideIndex)
            #expect(after.project.tracks[guide].pan == 0, "The sung guide stays in the middle")
            #expect(Compiler.notes(after.project).filter { $0.track == guide } == Compiler.notes(before.project).filter { $0.track == guide }, "and is never shaped")
            let hall = text == Self.britishCello
            #expect(after.project.studioMix?.room == .spacious && after.project.masterFX?.space == (hall ? .hall : nil))
            // In the hall the parts send more (the mixer's steps), so the mix is not drier; the bass stays dry.
            for (index, track) in after.project.tracks.enumerated() {
                let send = track.dynamics?.reverbSend ?? 0
                if index == BeatMachine.bassTrack(in: after.project) || track.role == .bass { #expect(after.project.roomSend(track: index) == 0) }
                else if hall { #expect(Texture.mixerSends.contains(send) && send > StudioRoom.spacious.send(for: track.role), "\(track.role) \(send)") }
                else { #expect(send == 0, "the classic room keeps the studio's sends") }
            }
            let mixBefore = try await Self.measure(before.project, bars: 0..<16), mixAfter = try await Self.measure(after.project, bars: 0..<16)
            print("\(text) (whole song): before \(mixBefore); after \(mixAfter)")
            #expect(mixAfter.width > mixBefore.width - 1.5 && abs(mixAfter.lufs - mixBefore.lufs) < 2, "\(mixBefore) → \(mixAfter)")
        }
    }

    // MARK: The bed

    @Test func aBedHoldsTheChordsUnderTheLead() throws {
        let song = try Self.backing("modern jazz with a soft background")   // 84: asked for, no longer added by itself
        let bed = try #require(song.tracks.firstIndex(where: Texture.isBed), "\(song.tracks.map(\.name))")
        let lead = try #require(InstrumentTargets.melodies(song).first)
        #expect(lead < bed && song.tracks[bed].studioSound.flatMap(InstrumentCatalog.entry)?.family == .strings && song.tracks[bed].synth == nil)
        #expect(song.tracks[bed].gain == AudibleArrangement.levels[.layer] && AudibleArrangement.part(of: bed, in: song) == .layer, "B's layer level")
        #expect(song.tracks[bed].pan != 0 && abs(song.tracks[bed].pan) < abs(song.tracks[0].pan) && (song.tracks[bed].pan > 0) != (song.tracks[0].pan > 0))
        let notes = Compiler.notes(song).filter { $0.track == bed }
        #expect(Self.mean(notes.map(\.duration)) >= Double(barTicks) / 2, "held")
        #expect(Self.mean(notes.map(\.velocity)) + 20 < Self.mean(Compiler.notes(song).filter { $0.track == lead }.map(\.velocity)), "quiet")
        // Thicker in the chorus than in the verse.
        let roles = Texture.partRoles(song)
        func voices(_ role: ArrangementDynamics.Role) -> Int {
            guard let section = song.sections.indices.first(where: { roles[$0] == role }).map({ song.sections[$0] }) else { return 0 }
            return notes.filter { $0.tick == section.start }.count
        }
        #expect(voices(.chorus) == voices(.verse) + 1, "verse \(voices(.verse)), chorus \(voices(.chorus))")
        // No bed without room for a track, without a lead, or over chords that already sustain.
        var full = Project.demo()
        while full.tracks.count < 8 { try full.addMelody() }
        #expect(Texture.addBed(TextureSpec.preset(words: "bossa nova"), to: &full) == nil)
        var bare = Project.demo()
        #expect(Texture.addBed(TextureSpec.preset(words: "bossa nova"), to: &bare) == nil, "no lead: the bed would become the melody")
        // The synth pad only over synth chords.
        #expect(Texture.bed(.pad, in: Project.demo()) == .strings)
        var synthChords = Project.demo()
        synthChords.tracks[0].studioSound = nil
        synthChords.tracks[0].synth = SynthPatch.presets.first?.patch
        #expect(Texture.bed(.pad, in: synthChords) == .pad)
    }

    // MARK: The lead: a horn section, stabs, bowed legato, chorus octaves

    @Test func aBrassLeadPlaysAsASection() throws {
        let song = try Self.backing("big band")
        let lead = try #require(InstrumentTargets.melodies(song).first)
        #expect(InstrumentCatalog.entry(song.tracks[lead].studioSound)?.family == .brass)
        let notes = Compiler.notes(song).filter { $0.track == lead }
        let onsets = Dictionary(grouping: notes, by: \.tick)
        #expect(Double(onsets.values.filter { $0.count == 3 }.count) >= Double(onsets.count) * 0.7, "three horns")
        let range = try #require(InstrumentCatalog.entry("brass-section")?.range)
        #expect(notes.allSatisfy { range.contains($0.pitch) })
        for group in onsets.values where group.count == 3 {
            let pitches = group.map(\.pitch).sorted()
            #expect(pitches[2] - pitches[0] <= 12, "a close section under the top line: \(pitches)")
        }
        // Funk horns stab; 84: the last chord of the song rings.
        let funk = try Self.backing("funk")
        let horns = try #require(InstrumentTargets.melodies(funk).first)
        #expect(Compiler.notes(funk).filter { $0.track == horns && $0.tick < funk.length - barTicks - 120 }.allSatisfy { $0.duration <= barTicks / 8 }, "stabs")
    }

    @Test func aBowedLeadPlaysLongJoinedNotes() throws {
        var song = Project.demo()
        try song.addMelody()
        let lead = song.tracks.count - 1
        try song.setInstrument("cellos", track: lead)
        let detached = (0..<8).map { NoteEvent(tick: $0 * ppq, duration: ppq / 2, pitch: [48, 50, 52, 53, 55, 53, 52, 50][$0], velocity: 90) }
        MelodyWriting.write(detached, track: lead, bars: 0...1, in: &song)
        Texture.shapeLead(TextureSpec(chorusDoubling: false, arc: .flat), in: &song, scope: .song)
        let notes = MelodyWriting.notes(song, track: lead, bars: 0...1).sorted { $0.tick < $1.tick }
        #expect(notes.count == 8)
        for (a, b) in zip(notes, notes.dropFirst()) { #expect(a.tick + a.duration == b.tick, "joined: \(a.tick)+\(a.duration) → \(b.tick)") }
    }

    @Test func aQuickTrackOpensItsChordsAndDoublesItsChorus() throws {
        let base = try ProjectTemplates.make(name: "New", bpm: QuickTrack.tempo(for: .pop, seed: 3), root: 2, minor: true, bars: QuickTrack.sectionBars, template: .empty)
        let song = try QuickTrack.make(from: base, genre: .pop, seed: 3).project
        let again = try QuickTrack.make(from: base, genre: .pop, seed: 3).project
        #expect(Compiler.notes(song) == Compiler.notes(again), "deterministic for a seed")
        let plain = try Self.plain { try QuickTrack.make(from: base, genre: .pop, seed: 3).project }
        // The sketch's close chords from C4 give way to the style's open voicing.
        let verse = song.sections[0]
        func spans(_ project: Project) -> [Int] { Self.chords(project, in: verse).map { $0.max()! - $0.min()! } }
        #expect(spans(plain).filter { $0 <= 12 }.count >= spans(plain).count / 2, "\(Self.chords(plain, in: verse))")
        #expect(spans(song).allSatisfy { $0 > 12 } && Self.mean(spans(song)) > Self.mean(spans(plain)) + 6, "\(Self.chords(song, in: verse))")
        // The chorus plays the lead with its octave.
        let lead = try #require(InstrumentTargets.melodies(song).first)
        let bars = QuickTrack.sectionBars
        let chorus = Dictionary(grouping: MelodyWriting.notes(song, track: lead, bars: bars...(2 * bars - 1)), by: \.tick)
        let doubled = chorus.values.filter { group in group.contains { a in group.contains { $0.pitch == a.pitch + 12 } } }
        #expect(Double(doubled.count) >= Double(chorus.count) * 0.7, "\(doubled.count) of \(chorus.count) onsets")
        #expect(MelodyWriting.notes(song, track: lead, bars: 0...(bars - 1)).count == MelodyWriting.notes(plain, track: lead, bars: 0...(bars - 1)).count, "the verse alone")
        try song.validate()
    }

    // MARK: The musician's choices

    @Test func aBackingOnTheMusiciansSongKeepsTheirPansAndRoom() throws {
        var song = Project.demo()
        song.tracks[0].pan = 0.5
        song.setStudioMix(StudioMix(room: .dry))
        let free = try Self.backing(Self.britishCello, on: song)
        #expect(free.tracks[0].pan == 0.5, "a pan the musician set stays")
        let kept = try Self.backing(Self.britishCello, on: song, form: .keep)
        #expect(kept.masterFX?.space == song.masterFX?.space && kept.studioMix == song.studioMix, "their room and space")
        #expect(kept.tracks.allSatisfy { ($0.dynamics?.reverbSend ?? 0) == 0 }, "no sends of the texture's own")
        // A handpan rings on by itself: the classic room, a little of it, whatever the style says.
        var handpan = Project.demo()
        try handpan.setInstrument("hang", track: 0)
        handpan.setStudioMix(StudioMix(room: .spacious))
        Texture.apply(TextureSpec.preset(words: "ambient"), to: &handpan)
        #expect(handpan.masterFX?.space == nil && handpan.studioMix?.room == .little)
    }
}
