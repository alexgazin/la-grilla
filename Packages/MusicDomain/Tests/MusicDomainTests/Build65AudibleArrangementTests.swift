import Testing
import Foundation
@testable import MusicDomain

/// 65 · Andrey: generated songs "only write drums and keys". The bass and the lead were written but
/// played the kernel's built-in voice (two sine partials), which a phone speaker cannot reproduce
/// under 200 Hz and which melted into the chords. A part keeps the voice it was given (the style
/// band's instrument or synth, the musician's words); `AudibleArrangement` gives the rest a stand-in
/// synth of their role, lifts an upright bass for a phone, starts generated songs from one level
/// table, and the derived bass stays in its instrument's range. Every voice a generator chooses plays
/// at a recording's loudness (`VoiceLevel`), so the table holds on the device whatever plays a part;
/// older songs and the musician's own tracks play as before.
@Suite struct Build65AudibleArrangementTests {
    static let prompts = ["лоу-фай хип-хоп с басом и флейтой", "house track", "jazz trio"]

    static func parts(_ project: Project) -> [AudibleArrangement.Part] {
        project.tracks.indices.map { AudibleArrangement.part(of: $0, in: project) }
    }

    /// The track plays a recording (a catalog instrument with a bank in the app, or a sample) or a synth.
    static func heard(_ track: Track) -> Bool { !AudibleArrangement.playsBuiltInVoice(track) }

    /// A bass or a lead's own voice: an instrument with a bank in the app (the band's, the words') with
    /// no synth behind it, a preset synth (the band's for electronic styles) or the part's stand-in.
    static func ownVoice(_ track: Track, part: AudibleArrangement.Part) -> Bool {
        if InstrumentCatalog.entry(track.studioSound)?.core != nil { return track.synth == nil }
        guard let synth = track.synth else { return track.instrumentSample != nil }
        return SynthPatch.presets.contains { $0.patch == synth } || synth == (part == .bass ? AudibleArrangement.bassSynth : AudibleArrangement.leadSynth)
    }

    // MARK: Phone-speaker loudness (offline render)

    /// Two 2nd-order Butterworth high-passes at 200 Hz: −24 dB/oct, roughly a phone speaker.
    struct HighPass {
        var b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0
        init(rate: Double) {
            let k = tan(Double.pi * 200 / rate), q = 0.7071, a0 = 1 + k / q + k * k
            b0 = 1 / a0; b1 = -2 / a0; b2 = 1 / a0; a1 = 2 * (k * k - 1) / a0; a2 = (1 - k / q + k * k) / a0
        }
        mutating func run(_ x: Double) -> Double { let y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y }
    }

    /// Integrated loudness of one track (8 bars from tick `from`) through the phone filter, LUFS.
    static func phoneLoudness(_ project: Project, track: Int, from: Int = 0) async throws -> Double {
        try await loudness(project, track: track, from: from).phone
    }

    /// Integrated loudness of one track (8 bars from tick `from`) on full-range speakers and through the phone filter, LUFS.
    static func loudness(_ project: Project, track: Int, from: Int = 0) async throws -> (full: Double, phone: Double) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audible-" + UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        var song = project
        for index in song.tracks.indices where song.tracks[index].role == .drums { song.tracks[index].studioSound = nil }
        let settings = WAVSettings(sampleRate: 48_000, bitDepth: 16, tailSeconds: 0, dither: false)
        _ = try await OfflineRenderer.render(song, to: url, settings: settings, range: from..<min(song.length, from + 8 * barTicks), isolatedTrack: song.tracks[track].id)
        let wav = try LoudnessMeter.readWAV(url)
        let filtered = wav.channels.map { channel in
            var first = HighPass(rate: Double(wav.rate)), second = HighPass(rate: Double(wav.rate))
            return channel.map { Float(second.run(first.run(Double($0)))) }
        }
        return (LoudnessMeter.measure(channels: wav.channels, rate: wav.rate).integratedLUFS,
                LoudnessMeter.measure(channels: filtered, rate: wav.rate).integratedLUFS)
    }

    // MARK: The track builder

    @Test func builderBassAndLeadAreHeardAtTheirLevels() throws {
        for text in Self.prompts {
            let brief = try TrackBrief().suggesting(text)
            var form = brief
            form.songForm = SongFormBrief.starter(keyRoot: brief.root, minor: brief.minor)
            for made in [brief, form] {
                let project = try PreparedTrackDraft.arrangedProject(brief: made, name: "Audible", sourcePrompt: text)
                let parts = Self.parts(project)
                #expect(parts.contains(.bass) && parts.contains(.lead), "\(text): the builder writes a bass and a lead")
                for (index, track) in project.tracks.enumerated() {
                    let part = parts[index]
                    #expect(track.gain == AudibleArrangement.levels[part], "\(text): \(part) starts at its level")
                    #expect(track.levelMatched == true, "\(text): the \(part)'s voice plays at a recording's level")
                    guard part == .bass || part == .lead else { continue }
                    #expect(Self.heard(track), "\(text): the \(part) is heard, never the built-in voice")
                    #expect(Self.ownVoice(track, part: part), "\(text): the \(part) plays the band's instrument or synth, or its stand-in")
                    let dark = part == .bass && AudibleArrangement.darkOnPhone.contains(track.studioSound ?? "")
                    #expect(track.equalizer == (dark ? AudibleArrangement.presence : nil), "\(text): only an upright bass gets the phone lift")
                }
            }
        }
        // The flute the description names stays the flute; the handpan song's upright bass stays.
        let handpan = try PreparedTrackDraft.arrangedProject(brief: TrackBrief().suggesting(Self.prompts[0]), name: "Audible", sourcePrompt: Self.prompts[0])
        #expect(handpan.tracks.contains { $0.studioSound == "concert-flute" && $0.synth == nil })
    }

    @Test func builderBassAndLeadReachAPhoneSpeaker() async throws {
        let text = "house track"
        // The voices alone: the texture's chorus octave (65 · R) would lift the built-in lead too.
        let project = try Texture.$bypassed.withValue(true) { try PreparedTrackDraft.arrangedProject(brief: TrackBrief().suggesting(text), name: "Audible", sourcePrompt: text) }
        let parts = Self.parts(project)
        let chords = try #require(parts.firstIndex(of: .chords)), bass = try #require(parts.firstIndex(of: .bass)), lead = try #require(parts.firstIndex(of: .lead))
        // Build 64: the bass and the lead on the built-in voice. Then: their own voices, each at its own
        // loudness, at the levels for such voices. Now: the same voices, level-matched, at the level table.
        var before = project, native = project
        for index in project.tracks.indices { before.tracks[index].levelMatched = nil; native.tracks[index].levelMatched = nil }
        before.tracks[bass].synth = nil; before.tracks[bass].gain = -4
        before.tracks[lead].synth = nil; before.tracks[lead].gain = -11
        before.tracks[chords].gain = -9
        for index in project.tracks.indices { native.tracks[index].gain = AudibleArrangement.nativeLevels[parts[index]] ?? project.tracks[index].gain }
        func against(_ song: Project) async throws -> (bass: (full: Double, phone: Double), lead: Double, chords: (full: Double, phone: Double)) {
            let c = try await Self.loudness(song, track: chords), b = try await Self.loudness(song, track: bass)
            return ((b.full, b.phone), try await Self.phoneLoudness(song, track: lead) - c.phone, c)
        }
        let old = try await against(before), loud = try await against(native), now = try await against(project)
        // The built-in voice is nearly a sine: the phone filter takes about 9 dB of it. The house band's
        // synth bass keeps its harmonics there (as the stand-in would). Here no bank loads, so the chords
        // play the built-in voice, the bass the band's synth bass and the lead the stand-in. At their own
        // loudness they looked balanced against the built-in chords (lead +2.2 LU), while on the device
        // the recorded piano plays 12 dB under that voice and the lead sat 11 LU over it. Level-matched,
        // every voice plays at a recording's loudness, here as on the device (measured with the core
        // banks decoded: the lead +1.3, the bass −1.8 LU on a phone).
        // Measured here: phone loss 8.9 → 4.1 dB; lead −8.3 (64) → +2.2 → +1.2 LU; bass on a phone
        // −9.0 → −5.3 → −1.8 LU (+1.1 on full range); the chords −29.2 → −41.7 LUFS.
        let lossBefore = old.bass.full - old.bass.phone, lossAfter = now.bass.full - now.bass.phone
        #expect(lossAfter < 6 && lossBefore - lossAfter > 3, "phone loss \(lossBefore) → \(lossAfter) dB")
        let bassNow = now.bass.phone - now.chords.phone
        #expect((-3...2).contains(bassNow), "bass \(old.bass.phone - old.chords.phone) → \(loud.bass.phone - loud.chords.phone) → \(bassNow) LU")
        #expect(old.lead < -6 && (0...4).contains(now.lead), "lead \(old.lead) → \(loud.lead) → \(now.lead) LU")
        // The trims, not the faders, brought the voices down: the musician's faders read the level table.
        #expect(project.tracks.indices.allSatisfy { project.tracks[$0].gain == AudibleArrangement.levels[parts[$0]] })
        #expect(now.chords.full < loud.chords.full - 10, "the built-in chords play at a recording's level: \(loud.chords.full) → \(now.chords.full) LUFS")
    }

    // MARK: Whole Song

    @Test func wholeSongBassIsHeardAndGenreInstrumentsStillWin() throws {
        let house = try #require(try WholeSongPipeline.run(WholeSongBrief(text: "house track"), mode: .rules, defaults: SoundDefaults()).draft)
        let parts = Self.parts(house.project)
        let bass = try #require(parts.firstIndex(of: .bass))
        #expect(Self.heard(house.project.tracks[bass]) && Self.ownVoice(house.project.tracks[bass], part: .bass),
                "house has no recorded bass: its band's synth bass (or the stand-in) plays")
        for (index, track) in house.project.tracks.enumerated() where parts[index] != .lead {
            #expect(track.gain == AudibleArrangement.levels[parts[index]], "\(parts[index]) at its level")
        }
        #expect(house.project.tracks.allSatisfy { $0.levelMatched == true }, "every voice of the new song is level-matched")
        let guide = try #require(house.guideIndex)
        #expect(house.project.tracks[guide].gain == -9 && house.project.tracks[guide].synth == nil && house.project.tracks[guide].instrumentSample != nil,
                "the guide keeps its own sound and level, with no stand-in behind it")
        // A genre with a recorded bass plays it: the stand-in never blocks the genre's instruments.
        let lofi = try #require(try WholeSongPipeline.run(WholeSongBrief(text: "lofi hip hop"), mode: .rules, defaults: SoundDefaults()).draft)
        let lofiBass = try #require(lofi.project.tracks.first { $0.role == .bass })
        #expect(lofiBass.studioSound == InstrumentCatalog.defaults(for: .lofi).bass && lofiBass.synth == nil)
        #expect(lofiBass.equalizer == AudibleArrangement.presence, "the lo-fi upright bass gets its phone lift")
    }

    // MARK: The backing composer

    @Test func backingVoicesTheBassAndKeepsTheMusiciansLevels() async throws {
        let demo = Project.demo()
        let brief = BackingBrief(style: "house track", form: .free)
        let result = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: demo), brief: brief, project: demo)
        let bass = try #require(result.project.tracks.firstIndex { $0.role == .bass })
        #expect(Self.heard(result.project.tracks[bass]) && Self.ownVoice(result.project.tracks[bass], part: .bass), "the band's bass voice, or the stand-in")
        #expect(result.project.tracks.map(\.gain) == demo.tracks.map(\.gain), "the musician's own levels stay")
        // The house band's recorded piano takes the chords: the voices the backing chose play at a
        // recording's level; the musician's other tracks keep theirs.
        #expect(!AudibleArrangement.playsAtRecordingLevel(demo) && AudibleArrangement.playsAtRecordingLevel(result.project))
        #expect(result.project.tracks[bass].levelMatched == true && result.project.tracks[1].levelMatched == nil)
        // The derived bass was 18–35 LU under the chords through the phone filter: the built-in voice's
        // low sine loses most of itself there, the band's synth bass keeps its harmonics. Measured: loss
        // 17.2 → 6.0 dB, the bass −6.5 → −0.9 LU against the chords on a phone.
        var before = result.project
        before.tracks[bass].synth = nil; before.tracks[bass].levelMatched = nil
        // Measured where the band plays: since build 65 a house form may open with a calm intro.
        let from = result.project.sections.first { ($0.backing?.resolvedEnergy ?? .normal) != .calm }?.start ?? 0
        let was = try await Self.loudness(before, track: bass, from: from), now = try await Self.loudness(result.project, track: bass, from: from)
        let chords = try await Self.phoneLoudness(result.project, track: 0, from: from)
        #expect((was.full - was.phone) - (now.full - now.phone) > 5, "phone loss \(was.full - was.phone) → \(now.full - now.phone) dB")
        #expect(now.phone - chords > was.phone - chords + 3 && now.phone - chords > -6, "bass \(was.phone - chords) → \(now.phone - chords) LU on a phone")

        // A song without a bass track gets one at the bass level.
        var bare = demo
        bare.tracks.removeAll { $0.role == .bass }
        let added = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: bare), brief: brief, project: bare)
        let new = try #require(added.project.tracks.first { $0.role == .bass })
        #expect(new.gain == AudibleArrangement.levels[.bass] && new.levelMatched == true && Self.heard(new) && Self.ownVoice(new, part: .bass))
        #expect(added.project.tracks.filter { $0.role != .bass }.map(\.gain) == bare.tracks.map(\.gain))

        // An older song whose chords keep the built-in voice (locked here) keeps every voice at its own
        // level: nothing is level-matched, and the added bass takes the level for such voices.
        var old = bare
        old.tracks[0].locked = true
        let kept = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: old), brief: brief, project: old)
        let oldBass = try #require(kept.project.tracks.first { $0.role == .bass })
        #expect(!AudibleArrangement.playsAtRecordingLevel(kept.project) && kept.project.tracks.allSatisfy { $0.levelMatched == nil })
        #expect(oldBass.gain == AudibleArrangement.nativeLevels[.bass] && Self.heard(oldBass))
        #expect(kept.project.voiceTrims(SampleLibrary()).allSatisfy { $0 == 0 })
    }

    // MARK: An upright bass on a phone

    @Test func anUprightBassKeepsItsPresenceOnAPhone() throws {
        // The lift is in the growl and the attack, never in the boom.
        let response = AudibleArrangement.presence.response(at: [60, 500, 1500, 6000], rate: 48_000)
        #expect(response[0] < 0.5 && response[1] > 5 && response[2] > 5 && response[3] < 2, "\(response)")
        #expect((try? AudibleArrangement.presence.validate()) != nil)
        // The builder's bands that play an upright bass lift it; a band with another bass plays it flat.
        for text in ["jazz trio", "лоу-фай хип-хоп с басом и флейтой"] {
            let project = try PreparedTrackDraft.arrangedProject(brief: TrackBrief().suggesting(text), name: "Audible", sourcePrompt: text)
            let bass = try #require(Self.parts(project).firstIndex(of: .bass))
            #expect(project.tracks[bass].studioSound == "upright-pizz" && project.tracks[bass].equalizer == AudibleArrangement.presence, "\(text)")
        }
        // A new song by genre (Settings › Sound for new songs) and a backing whose band brings the upright.
        var fresh = Project.demo()
        SoundDefaults().apply(to: &fresh, genre: .lofi)
        #expect(fresh.tracks[2].studioSound == "upright-pizz" && fresh.tracks[2].equalizer == AudibleArrangement.presence)
        let brief = BackingBrief(style: "jazz trio", form: .free)
        let backing = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: Project.demo()), brief: brief, project: Project.demo())
        let upright = try #require(backing.project.tracks.first { $0.role == .bass })
        #expect(upright.studioSound == "upright-pizz" && upright.equalizer == AudibleArrangement.presence, "the jazz trio's upright bass is lifted")
        // The musician's equalizer, a locked track, another bass and a lead keep their sound.
        var song = Project.demo()
        try song.addMelody()
        song.tracks[3].clips = [Clip(patternID: song.patterns[0].id, start: 0, length: barTicks)]
        for index in [2, 3] { song.tracks[index].studioSound = "upright-pizz" }
        var own = song
        own.tracks[2].equalizer = StudioEQ()
        AudibleArrangement.present(&own)
        #expect(own.tracks[2].equalizer == StudioEQ() && own.tracks[3].equalizer == nil, "the musician's EQ stays; a lead is no bass")
        var locked = song
        locked.tracks[2].locked = true
        AudibleArrangement.present(&locked)
        #expect(locked.tracks[2].equalizer == nil)
        var finger = song
        finger.tracks[2].studioSound = "bass-finger"
        AudibleArrangement.present(&finger)
        #expect(finger.tracks[2].equalizer == nil, "an electric bass reaches a phone as it is")
    }

    // MARK: The local composer (Track in a minute, the assistant's sketch)

    @Test func sketchBassAndMelodyAreHeard() throws {
        let empty = try ProjectTemplates.make(name: "Audible", bpm: 90, root: 9, minor: true, bars: 4, template: .empty)
        let song = try SketchComposer.compose(empty, plan: SketchPlan(style: .hipHop, bpm: 90, root: 9, minor: true, bars: 4, seed: 3), scope: empty.sections[0].id)
        let parts = Self.parts(song)
        let bass = try #require(parts.firstIndex(of: .bass)), lead = try #require(parts.firstIndex(of: .lead))
        #expect(song.tracks[bass].synth == AudibleArrangement.bassSynth && song.tracks[bass].gain == AudibleArrangement.levels[.bass])
        #expect(song.tracks[lead].synth == AudibleArrangement.leadSynth && song.tracks[lead].gain == AudibleArrangement.levels[.lead])
        #expect(song.tracks.allSatisfy { $0.levelMatched == true }, "a new song: every voice is level-matched")
        for track in song.tracks where empty.tracks.contains(where: { $0.id == track.id }) {
            #expect(track.gain == empty.tracks.first { $0.id == track.id }?.gain, "the song's own tracks keep their levels")
        }
    }

    // MARK: Fallbacks keep the family

    @Test func packOnlyAndUnknownSoundsGetTheirFamilysStandIn() throws {
        var project = Project.demo()
        try project.addMelody()
        let melody = project.tracks.count - 1
        project.tracks[melody].clips = [Clip(patternID: project.patterns[0].id, start: 0, length: barTicks)]
        let pairs: [(Int, String?, SynthPatch?)] = [
            (0, "harpsichord-english", AudibleArrangement.struckSynth), // pack-only keys: struck, never a pad or a sine
            (melody, "recorder-tenor", AudibleArrangement.leadSynth),    // pack-only woodwind on a melody
            (2, "upright-pizz", nil),                                    // a core bass plays its own bank
            (2, "no-such-bass", AudibleArrangement.bassSynth),           // an id this build lacks
            (melody, nil, AudibleArrangement.leadSynth),                 // a soundless melody
            (0, nil, nil),                                               // the first chord track keeps the chord voice
        ]
        for (index, id, expected) in pairs {
            var song = project
            song.tracks[index].studioSound = id
            #expect(AudibleArrangement.standIn(for: index, in: song) == expected, "\(index) \(id ?? "none")")
        }
        // A pack-only chord instrument keeps its id: with the pack installed the recording plays.
        var song = project
        song.tracks[0].studioSound = "electric-di"
        AudibleArrangement.voice(&song)
        #expect(song.tracks[0].studioSound == "electric-di" && song.tracks[0].synth == AudibleArrangement.struckSynth)
        // A track of its own (a sample, a musician's synth, a locked part) is left alone.
        var own = project
        own.tracks[2].synth = SynthPatch.presets[2].patch
        own.tracks[melody].locked = true
        AudibleArrangement.voice(&own)
        #expect(own.tracks[2].synth == SynthPatch.presets[2].patch && own.tracks[melody].synth == nil)
        #expect(!AudibleArrangement.isStandIn(SynthPatch.presets[2].patch) && !AudibleArrangement.isStandIn(SynthPatch.presets[0].patch),
                "a musician's preset is never taken for a stand-in")
    }

    @Test func aStandInGivesWayToTheGenresRecordedInstrument() {
        var project = Project.demo()
        project.tracks[2].synth = AudibleArrangement.bassSynth
        SoundDefaults().applyGenreInstruments(.lofi, to: &project)
        #expect(project.tracks[2].studioSound == InstrumentCatalog.defaults(for: .lofi).bass && project.tracks[2].synth == nil)
        // A musician's synth still keeps the track.
        var own = Project.demo()
        own.tracks[2].synth = SynthPatch.presets[2].patch
        SoundDefaults().applyGenreInstruments(.lofi, to: &own)
        #expect(own.tracks[2].studioSound == nil)
    }

    // MARK: Level-matched voices

    @Test func generatedVoicesPlayAtARecordingsLevel() throws {
        let project = try PreparedTrackDraft.arrangedProject(brief: TrackBrief().suggesting("house track"), name: "Audible", sourcePrompt: "house track")
        let parts = Self.parts(project)
        let chords = try #require(parts.firstIndex(of: .chords)), bass = try #require(parts.firstIndex(of: .bass)), lead = try #require(parts.firstIndex(of: .lead))
        // No bank loads here: the chords play the built-in voice, the bass the band's synth bass and the
        // lead the stand-in. Each plays its trim under the fader; the faders stay the role levels.
        let none = SampleLibrary()
        let trims = project.voiceTrims(none)
        #expect(trims[chords] == -12.5 && trims[bass] == -6 && trims[lead] == -16.5, "\(trims)")
        #expect(project.playingGains(trims: trims)[lead] == AudibleArrangement.levels[.lead]! - 16.5)
        // The trim follows what plays: the built-in voice, a recording with its bank, a sample.
        var song = project
        song.tracks[lead].synth = nil
        #expect(VoiceLevel.voice(of: lead, in: song, library: none) == .builtIn && song.voiceTrims(none)[lead] == -12)
        song.tracks[lead].studioSound = "concert-flute"
        #expect(song.voiceTrims(none)[lead] == -12, "a recording whose bank has not loaded plays the built-in voice, and its trim")
        var flute = SampleLibrary()
        flute.insertStudio(try #require(try PreparedStudioBank.make(id: "concert-flute", pcm: InstrumentFixtures.bank(pitches: [60, 72]))))
        #expect(VoiceLevel.voice(of: lead, in: song, library: flute) == .recording("concert-flute"))
        #expect(song.voiceTrims(flute)[lead] == 7.5, "the flute's single notes sit 7 LU under the other recordings")
        song.tracks[lead].studioSound = "rhodes"
        #expect(song.voiceTrims(flute)[lead] == -12 && song.voiceTrims(SampleLibrary())[lead] == -12)
        song.tracks[lead].studioSound = nil
        song.tracks[lead].instrumentSample = try InstrumentFixtures.padSample("Take", seed: 1).asset
        #expect(VoiceLevel.voice(of: lead, in: song, library: none) == .sample && song.voiceTrims(none)[lead] == 0)
        // A synth preset on the chords, a bass and a lead; any other patch takes the presets' median.
        var synths = project
        synths.tracks[chords].synth = SynthPatch.presets[0].patch
        synths.tracks[lead].synth = SynthPatch(wave: .triangle, cutoff: 0.3)
        #expect(synths.voiceTrims(none)[chords] == -13.5 && synths.voiceTrims(none)[lead] == -10.5)
    }

    @Test func olderSongsAndTheMusiciansTracksPlayAsBefore() throws {
        // A song saved before 65 has no flag: every voice at its own level, bit for bit.
        var old = Project.demo()
        old.tracks[2].synth = SynthPatch.presets[2].patch
        #expect(old.voiceTrims(SampleLibrary()).allSatisfy { $0 == 0 })
        #expect(old.playingGains(trims: old.voiceTrims(SampleLibrary())) == old.tracks.map(\.gain))
        let json = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        #expect(!json.contains("levelMatched"), "an older song writes no new key")
        let decoded = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        #expect(decoded.tracks.allSatisfy { $0.levelMatched == nil })
        // The flag travels with a generated song in a remix link; a track the musician adds keeps its level.
        var made = try PreparedTrackDraft.arrangedProject(brief: TrackBrief().suggesting("jazz trio"), name: "Audible", sourcePrompt: "jazz trio")
        let opened = try RemixLink.project(from: RemixLink.payload(made, author: nil))
        #expect(opened.tracks.allSatisfy { $0.levelMatched == true })
        let classic = try RemixLink.project(from: RemixLink.payload(old, author: nil))
        #expect(classic.tracks.allSatisfy { $0.levelMatched == nil })
        if made.tracks.count < 8 {
            try made.addMelody()
            #expect(made.tracks.last?.levelMatched == nil && made.voiceTrims(SampleLibrary()).last == 0)
        }
        // A fader at off stays off, and a trimmed level stays in the kernel's range.
        #expect(VoiceLevel.playing(-61, trim: 7.5) == -61 && VoiceLevel.playing(0, trim: 9) == 6 && VoiceLevel.playing(-55, trim: -12) == -60)
        #expect(VoiceLevel.playing(-4, trim: 0) == -4 && VoiceLevel.playing(-10, trim: -12.5) == -22.5)
    }

    @Test func aLevelLaneMovesWithTheTrim() async throws {
        let project = try PreparedTrackDraft.arrangedProject(brief: TrackBrief().suggesting("house track"), name: "Audible", sourcePrompt: "house track")
        let lead = try #require(Self.parts(project).firstIndex(of: .lead))
        var solo = project
        for index in solo.tracks.indices where index != lead { solo.tracks[index].mute = true }
        var lane = solo
        lane.tracks[lead].automation = [AutomationLane(parameter: .level, points: [.init(tick: 0, value: lane.tracks[lead].gain)])]
        // Lanes play in a whole-song render: a lane at the fader's value sounds as the fader does.
        func render(_ song: Project) async throws -> Double {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("lane-" + UUID().uuidString + ".wav")
            defer { try? FileManager.default.removeItem(at: url) }
            let settings = WAVSettings(sampleRate: 48_000, bitDepth: 16, tailSeconds: 0, dither: false)
            _ = try await OfflineRenderer.render(song, to: url, settings: settings, range: 0..<min(song.length, 4 * barTicks))
            let wav = try LoudnessMeter.readWAV(url)
            return LoudnessMeter.measure(channels: wav.channels, rate: wav.rate).integratedLUFS
        }
        let flat = try await render(solo), automated = try await render(lane)
        #expect(abs(flat - automated) < 0.3, "\(flat) vs \(automated) LUFS")
        var unmatched = solo
        unmatched.tracks[lead].levelMatched = nil
        let native = try await render(unmatched)
        #expect(native - flat > 15, "the stand-in lead at its own level: \(native) vs \(flat) LUFS")
    }

    // MARK: Register

    @Test func derivedBassStaysInItsInstrumentsRange() {
        var project = Project.demo()
        // C♯, D, D♯ and E: the derived roots are 25, 26, 27 and 28.
        project.patterns[0].chords = [1, 2, 3, 4].enumerated().map { ChordEvent(tick: $0.offset * barTicks, chord: Chord(root: $0.element)) }
        func bass(_ song: Project) -> [Int] { Array(Compiler.notes(song).filter { $0.track == 2 }.map(\.pitch).prefix(4)) }
        #expect(bass(project) == [25, 26, 27, 28], "a classic bass plays as before")
        var upright = project
        upright.tracks[2].studioSound = "upright-pizz"
        #expect(bass(upright) == [37, 38, 39, 28], "nothing under E1, the upright's lowest note")
        var finger = project
        finger.tracks[2].studioSound = "bass-finger"
        #expect(bass(finger) == [37, 38, 39, 28], "nothing under E1, the finger bass's lowest string")
        var standIn = project
        standIn.tracks[2].synth = AudibleArrangement.bassSynth
        #expect(bass(standIn) == [37, 38, 39, 28])
        var exact = upright
        exact.patterns[0].chords[0].chord.rootBassPitch = 25
        #expect(bass(exact).first == 25, "a root the chord sets exactly stays")
        // A part with a bass style (BackingRender) keeps the same floor.
        var styled = upright
        for index in styled.sections.indices { styled.sections[index].backing = SectionBacking(bass: .eighths) }
        #expect(bass(styled).allSatisfy { $0 >= 28 })
        // The compile cache follows the bass instrument.
        var cache = MusicCompilationCache()
        let classic = Array(cache.notes(project).filter { $0.track == 2 }.map(\.pitch).prefix(4))
        let lifted = Array(cache.notes(upright).filter { $0.track == 2 }.map(\.pitch).prefix(4))
        #expect(classic == [25, 26, 27, 28] && lifted == [37, 38, 39, 28])
    }
}
