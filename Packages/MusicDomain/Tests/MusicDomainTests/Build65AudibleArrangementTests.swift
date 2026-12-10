import Testing
import Foundation
@testable import MusicDomain

/// 65 · Andrey: generated songs "only write drums and keys". The bass and the lead were written but
/// played the kernel's built-in voice (two sine partials), which a phone speaker cannot reproduce
/// under 200 Hz and which melted into the chords. A part keeps the voice it was given (the style
/// band's instrument or synth, the musician's words); `AudibleArrangement` gives the rest a stand-in
/// synth of their role, lifts an upright bass for a phone, starts generated songs from one level
/// table, and the derived bass stays in its instrument's range.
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
        var before = project
        before.tracks[bass].synth = nil; before.tracks[bass].gain = -4
        before.tracks[lead].synth = nil; before.tracks[lead].gain = -11
        before.tracks[chords].gain = -9
        let chordsBefore = try await Self.phoneLoudness(before, track: chords), chordsAfter = try await Self.phoneLoudness(project, track: chords)
        let bassBefore = try await Self.loudness(before, track: bass), bassAfter = try await Self.loudness(project, track: bass)
        let leadBefore = try await Self.phoneLoudness(before, track: lead) - chordsBefore
        let leadAfter = try await Self.phoneLoudness(project, track: lead) - chordsAfter
        // The built-in voice is nearly a sine: the phone filter takes about 9 dB of it. The house band's
        // synth bass keeps its harmonics there (as the stand-in would) and stays within 8 LU of the
        // chords. Measured: loss 8.9 → 4.1 dB (the stand-in 4.2), bass −8.8 → −5.1 LU, lead −8.0 → +2.5 LU.
        let lossBefore = bassBefore.full - bassBefore.phone, lossAfter = bassAfter.full - bassAfter.phone
        #expect(lossAfter < 6 && lossBefore - lossAfter > 3, "phone loss \(lossBefore) → \(lossAfter) dB")
        #expect(bassAfter.phone - chordsAfter > -8, "bass \(bassBefore.phone - chordsBefore) → \(bassAfter.phone - chordsAfter) LU")
        #expect(leadBefore < -6 && leadAfter > 0, "lead \(leadBefore) → \(leadAfter) LU")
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
        // The derived bass was 18–35 LU under the chords through the phone filter.
        var before = result.project
        before.tracks[bass].synth = nil
        // Measured where the band plays: since build 65 a house form may open with a calm intro.
        let from = result.project.sections.first { ($0.backing?.resolvedEnergy ?? .normal) != .calm }?.start ?? 0
        let gained = try await Self.phoneLoudness(result.project, track: bass, from: from) - Self.phoneLoudness(before, track: bass, from: from)
        #expect(gained > 10, "the stand-in reaches the phone speaker: +\(gained) dB")

        // A song without a bass track gets one at the bass level.
        var bare = demo
        bare.tracks.removeAll { $0.role == .bass }
        let added = try ClaudeBacking.candidate(RulesBackingComposer.plan(brief, project: bare), brief: brief, project: bare)
        let new = try #require(added.project.tracks.first { $0.role == .bass })
        #expect(new.gain == AudibleArrangement.levels[.bass] && Self.heard(new) && Self.ownVoice(new, part: .bass))
        #expect(added.project.tracks.filter { $0.role != .bass }.map(\.gain) == bare.tracks.map(\.gain))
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
        #expect(bass(finger).allSatisfy { $0 >= 34 }, "the finger bass's recordings start at A♯1")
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
