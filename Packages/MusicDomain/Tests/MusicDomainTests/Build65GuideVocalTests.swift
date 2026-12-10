import AudioDSP
import Foundation
import Testing
@testable import MusicDomain

/// 65 · Andrey on build 64: "it would be interesting to add vocals, at least as an option or a layer, to hear how the
/// track sounds with a voice". "Guide vocal (sketch voice)" in the track builder and in Whole Song: a singable topline
/// the guide singer (our formant synth) sings in front of the band. Off by default: nothing changes without it.
@Suite struct Build65GuideVocalTests {
    static let lexicon: EnglishLexicon = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/Voice/en-lexicon.txt").standardized
        return EnglishLexicon(text: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
    }()

    /// What the app's renderer would hold: a take for every phrase key, found with the lexicon it rendered with.
    struct Cache: GuideVoiceCache {
        var ids: [String: UUID]
        var lexicon: EnglishLexicon?
        func take(for key: String) -> UUID? { ids[key] }
        static func rendered(_ project: Project, lexicon: EnglishLexicon? = Build65GuideVocalTests.lexicon) -> Cache {
            let keys = GuideVoice.phrases(project, lexicon: lexicon).map { GuideVoice.cacheKey($0, bpm: project.bpm, rate: 48_000) }
            return Cache(ids: Dictionary(keys.map { ($0, StableID.uuid($0)) }, uniquingKeysWith: { first, _ in first }), lexicon: lexicon)
        }
    }

    static let boomBap = "8 bars of boom bap at 88 BPM in D minor. First 4 bars only bass and drums. Half-bar break before the loop."
    static let songForm = "Verse: 8 bars Am F C G. Chorus: 8 bars F G Am Am. Verse. Chorus."
    static let neutral: Set<String> = ["loo", "la", "na", "doo"]

    static func brief(_ text: String?, vocal: Bool, seed: UInt32 = 1) throws -> TrackBrief {
        var brief = try text.map { try TrackBrief().suggesting($0) } ?? TrackBrief()
        brief.vocal = vocal ? true : nil
        brief.seed = seed
        return brief
    }

    static func builder(_ text: String? = nil, vocal: Bool, seed: UInt32 = 1) throws -> Project {
        try PreparedTrackDraft.arrangedProject(brief: brief(text, vocal: vocal, seed: seed), name: "Vocal", sourcePrompt: text ?? "")
    }

    /// The vocal track's notes on the song timeline, with the part each starts in.
    static func sung(_ project: Project) throws -> (track: Int, notes: [NoteEvent]) {
        let track = try #require(project.tracks.firstIndex { $0.guideVoice?.leadVocal == true })
        return (track, GuideVoice.melodyNotes(project, track: project.tracks[track]))
    }

    static func section(_ project: Project, at tick: Int) -> Int { project.sections.lastIndex { $0.start <= tick } ?? 0 }

    static func shape(_ notes: [NoteEvent]) -> [[Int]] { notes.map { [$0.tick, $0.duration, $0.pitch] } }

    // MARK: The topline

    /// Range, chord tones on the strong beats, rests between phrases, a chorus higher than (and different from) the
    /// verse with its hook coming back; the same seed writes the same line.
    @Test func theToplineIsSingable() throws {
        // A song form with verses and choruses (Whole Song by rules: verse, chorus, verse, chorus, bridge, chorus).
        // 65 · A new song by rules takes one of its style's forms (`StyleForms`); the fixture plan keeps these six parts.
        let request = WholeSongBrief(text: "warm indie pop about the sea")
        let draft = try WholeSongBuilder.draft(WholeSongPrompt.rulesPlan(request, fixture: true), brief: request)
        var project = draft.project
        project.tracks.removeAll { $0.id == draft.guideTrack }
        let parts = VocalTopline.parts(roles: draft.roles, sings: draft.sings)
        #expect(parts.map(\.role) == [.verse, .chorus, .verse, .chorus, .bridge, .chorus])
        let range = VocalTopline.range(project)
        #expect(range.count == VocalTopline.span + 1)
        let lines = VocalTopline.write(project, parts: parts, range: range, seed: 7)
        var verse: [NoteEvent] = [], chorus: [NoteEvent] = []
        for part in parts {
            let notes = try #require(lines[part.section])
            let section = project.sections[part.section]
            #expect(!notes.isEmpty)
            // Within the ninth.
            #expect(notes.allSatisfy { range.contains($0.pitch) })
            let chords = Arrangement.harmony(project, section: section)
            for (index, note) in notes.enumerated() {
                #expect(note.tick >= 0 && note.tick + note.duration <= section.length)
                if index > 0 { #expect(note.tick >= notes[index - 1].tick + notes[index - 1].duration, "One note at a time") }
                // Strong beats (beats 1 and 3) sing the chord.
                if note.tick % (barTicks / 2) == 0 {
                    #expect(VocalTopline.chordTones(chords, at: note.tick, project: project).contains(note.pitch % 12), "\(section.name) tick \(note.tick)")
                }
                // No leap wider than a sixth inside a phrase.
                if index > 0, note.tick - (notes[index - 1].tick + notes[index - 1].duration) < ppq { #expect(abs(note.pitch - notes[index - 1].pitch) <= 9) }
            }
            // Every two bars end with at least two beats to breathe.
            for phrase in stride(from: 0, to: section.length / (2 * barTicks), by: 1) {
                let breath = (phrase * 2 + 1) * barTicks + barTicks / 2
                #expect(!notes.contains { $0.tick < breath + barTicks / 2 && $0.tick + $0.duration > breath }, "\(section.name): a rest closes phrase \(phrase + 1)")
            }
            if part.role == .verse { verse += notes }
            if part.role == .chorus { chorus += notes }
        }
        // The chorus sits higher than the verse and is a different line; its first phrase comes back as the hook.
        let mean = { (notes: [NoteEvent]) in Double(notes.map(\.pitch).reduce(0, +)) / Double(max(1, notes.count)) }
        #expect(mean(chorus) >= mean(verse) + 2, "chorus \(mean(chorus)) over verse \(mean(verse))")
        let firstVerse = try #require(lines[0]), firstChorus = try #require(lines[1])
        #expect(Self.shape(firstVerse) != Self.shape(firstChorus))
        let hook = firstChorus.filter { $0.tick < 2 * barTicks }, back = firstChorus.filter { $0.tick >= 4 * barTicks && $0.tick < 6 * barTicks }
        #expect(hook.map(\.tick) == back.map { $0.tick - 4 * barTicks } && hook.map(\.duration) == back.map(\.duration), "The hook's rhythm returns")
        // Repeated parts over the same chords sing the same line.
        #expect(Self.shape(try #require(lines[2])) == Self.shape(firstVerse))
        #expect(Self.shape(try #require(lines[5])) == Self.shape(firstChorus))
        // Deterministic for a seed; another seed is another line.
        let again = VocalTopline.write(project, parts: parts, range: range, seed: 7)
        #expect(parts.allSatisfy { Self.shape(again[$0.section] ?? []) == Self.shape(lines[$0.section] ?? []) })
        let other = VocalTopline.write(project, parts: parts, range: range, seed: 8)
        #expect(parts.contains { Self.shape(other[$0.section] ?? []) != Self.shape(lines[$0.section] ?? []) })
    }

    @Test func partsRangeAndSyllables() throws {
        var project = Project(name: "Parts", bars: 4)
        project.sections = ["Intro", "Verse", "Pre-chorus", "Chorus", "Guitar solo", "Bridge", "Hook", "Outro"].enumerated().map {
            Section(name: $0.element, start: $0.offset * 4 * barTicks, length: 4 * barTicks)
        }
        #expect(VocalTopline.parts(project).map(\.role) == [.verse, .preChorus, .chorus, .bridge, .chorus])
        #expect(VocalTopline.parts(project).map(\.section) == [1, 2, 3, 5, 6])
        project.sections = [Section(name: "Ambient drift", start: 0, length: 4 * barTicks)]
        #expect(VocalTopline.parts(project).map(\.role) == [.verse], "A song with no sung part names sings its parts")
        // A ninth from the tonic (or its fifth) near C4, inside a narrower limit.
        for root in 0..<12 {
            project.keyRoot = root
            let range = VocalTopline.range(project)
            #expect(range.count == 15 && (56...62).contains(range.lowerBound) && [root, (root + 7) % 12].contains(range.lowerBound % 12))
            let limited = VocalTopline.range(project, within: 60...79)
            #expect(limited.lowerBound >= 60 && limited.upperBound <= 79 && limited.count == 15)
        }
        #expect(VocalTopline.range(project, within: 57...67) == 57...67)
        // Neutral syllables start with a consonant and sing in both lexicon and letter-to-sound spellings.
        for role in VocalTopline.Role.allCases {
            let word = VocalTopline.syllable(for: role)
            let sung = try #require(G2P.syllables([word], lexicon: Self.lexicon).first)
            #expect(sung.phones.first?.role == .onset && sung.phones.contains { $0.role == .nucleus }, "\(word)")
        }
    }

    // MARK: The track builder

    @Test func builderVocalAddsASungGuideLane() throws {
        for text in [nil, Self.boomBap, Self.songForm] {
            let off = try Self.builder(text, vocal: false), on = try Self.builder(text, vocal: true)
            // On: one more track, the guide vocal, after every track the song had.
            #expect(on.tracks.count == off.tracks.count + 1)
            #expect(zip(off.tracks, on.tracks).allSatisfy { $0.role == $1.role && $0.gain == $1.gain && $0.name == $1.name })
            let (track, notes) = try Self.sung(on)
            let vocal = on.tracks[track]
            #expect(track == on.tracks.count - 1 && vocal.role == .melody && vocal.name == VocalTopline.trackName)
            #expect(vocal.guideVoice == GuideVoiceSettings(enabled: true, preset: .soft, leadVocal: true))
            #expect(vocal.gain == VocalTopline.gain && !vocal.mute && (vocal.dynamics?.reverbSend ?? 0) > 0)
            #expect(vocal.instrumentSample == (try VocalTopline.choirPad()).asset, "The choir pad sings it until the voice renders")
            #expect(!notes.isEmpty && notes.allSatisfy { Self.neutral.contains($0.syllable ?? "") })
            // Intros and outros rest; a hook sings "la".
            for note in notes {
                let index = Self.section(on, at: note.tick)
                let role = ArrangementDynamics.role(of: on.sections[index], index: index, count: on.sections.count)
                #expect(role != .intro && role != .outro)
                if role == .chorus { #expect(note.syllable == "la") }
            }
            #expect(notes.map(\.pitch).max()! - notes.map(\.pitch).min()! <= VocalTopline.span)
            try on.validate()
            // The guide singer sings it: phrases with syllables, a lane in front with a vocal chain, room and delay.
            let phrases = GuideVoice.phrases(on, lexicon: Self.lexicon)
            #expect(!phrases.isEmpty && phrases.allSatisfy { $0.language == .en && $0.track == vocal.id })
            let cache = Cache.rendered(on)
            let plan = AudioTrackKernel.plan(on)
            let live = GuideVoice.withGuideLane(plan, project: on, cache: cache)
            #expect(live.lanes.count == plan.lanes.count + 1)
            let lane = try #require(live.lanes.last)
            #expect(lane.gainDB == Float(VocalTopline.gain + GuideVoice.faderOffsetDB) && lane.audible && lane.strip.stereo && lane.strip.sendRoom > 0 && lane.strip.sendDelay > 0)
            #expect(lane.strip.compRatio > 1 && lane.strip.highPassHz > 0, "The Clean vocal chain")
            #expect(GuideVoice.silencedTrackIndices(on, cache: cache) == [track], "The voice sings instead of the choir pad")
            // Doubles only on the chorus.
            let doubled = live.clips.filter { $0.adtCents > 0 }
            let chorusPhrases = phrases.filter { GuideVoice.doubles($0, in: on) }
            #expect(doubled.count == 2 * chorusPhrases.count && !chorusPhrases.isEmpty)
            #expect(doubled.allSatisfy { abs($0.pan) == GuideVoice.doubleWidth })
            // Off: no guide anywhere, and the same song as before.
            #expect(GuideVoice.singingTracks(off).isEmpty && GuideVoice.withGuideLane(AudioTrackKernel.plan(off), project: off, cache: cache) == AudioTrackKernel.plan(off))
        }
    }

    @Test func builderVocalOffChangesNothingAndIsDeterministic() throws {
        // Off is nil: older recipes (and briefs that never touched the switch) encode as before.
        let brief = try Self.brief(Self.boomBap, vocal: false)
        #expect(brief.vocal == nil)
        #expect(!String(decoding: try JSONEncoder().encode(brief), as: UTF8.self).contains("vocal"))
        func picture(_ project: Project) -> [String] {
            project.tracks.map { track in
                let notes = GuideVoice.melodyNotes(project, track: track).map { "\($0.tick):\($0.pitch):\($0.duration):\($0.syllable ?? "")" }
                return "\(track.role) \(track.gain) \(track.guideVoice != nil) \(notes.joined(separator: ","))"
            } + project.sections.map { "\($0.name) \($0.start) \($0.length)" }
        }
        let first = try Self.builder(Self.boomBap, vocal: false), second = try Self.builder(Self.boomBap, vocal: false)
        #expect(picture(first) == picture(second))
        #expect(first.tracks.allSatisfy { $0.guideVoice == nil && $0.name != VocalTopline.trackName })
        // On: the band is the same song, plus the vocal; the same seed sings the same line, a new variation another.
        let on = try Self.builder(Self.boomBap, vocal: true)
        #expect(Array(picture(on).prefix(first.tracks.count)) == Array(picture(first).prefix(first.tracks.count)))
        #expect(picture(on) == picture(try Self.builder(Self.boomBap, vocal: true)))
        #expect(picture(on) != picture(try Self.builder(Self.boomBap, vocal: true, seed: 2)))
        // The draft stages the choir pad (Listen and Create play what the picture shows).
        let draft = try PreparedTrackDraft.make(brief: Self.brief(Self.boomBap, vocal: true), name: "Vocal", factoryDirectory: nil, sourcePrompt: Self.boomBap)
        let pad = try VocalTopline.choirPad()
        #expect(draft.assets[pad.asset.relativePath] == pad.data)
        let plain = try PreparedTrackDraft.make(brief: Self.brief(Self.boomBap, vocal: false), name: "Vocal", factoryDirectory: nil, sourcePrompt: Self.boomBap)
        #expect(plain.assets[pad.asset.relativePath] == nil)
    }

    // MARK: Whole Song

    @Test func wholeSongVocalByRules() throws {
        let on = try #require(try WholeSongPipeline.run(WholeSongBrief(text: "warm indie pop about the sea", vocal: true), mode: .rules).draft)
        let off = try #require(try WholeSongPipeline.run(WholeSongBrief(text: "warm indie pop about the sea"), mode: .rules).draft)
        let index = try #require(on.guideIndex), plain = try #require(off.guideIndex)
        // Off: the 60 guide on the "oo" choir, a little under the band, no words, no singer.
        #expect(off.project.tracks[plain].guideVoice == nil && off.project.tracks[plain].gain == -9)
        #expect(GuideVoice.melodyNotes(off.project, track: off.project.tracks[plain]).allSatisfy { $0.syllable == nil })
        // On: the guide is the vocal, sung by the guide singer in front on neutral syllables (no words by rules).
        let vocal = on.project.tracks[index]
        #expect(vocal.guideVoice?.leadVocal == true && vocal.guideVoice?.enabled == true && vocal.gain == VocalTopline.gain && !vocal.mute)
        let notes = GuideVoice.melodyNotes(on.project, track: vocal)
        #expect(!notes.isEmpty && notes.allSatisfy { Self.neutral.contains($0.syllable ?? "") })
        #expect(notes.filter { on.roles[Self.section(on.project, at: $0.tick)] == "chorus" }.allSatisfy { $0.syllable == "la" })
        // The rules melody is the topline: the chorus hook returns, every two bars breathe, within the singer's range.
        #expect(notes.allSatisfy { on.vocalRange.contains($0.pitch) })
        #expect(notes.map(\.pitch).max()! - notes.map(\.pitch).min()! <= VocalTopline.span)
        for (part, section) in on.project.sections.enumerated() {
            let inside = notes.filter { $0.tick >= section.start && $0.tick < section.start + section.length }
            // 65 · The style's form may open with an intro or hold a solo: those are played, not sung (`StyleForms`).
            #expect(inside.isEmpty != on.sings[part], "part \(part + 1) sings: \(on.sings[part])")
            for phrase in 0..<(section.length / (2 * barTicks)) {
                let breath = section.start + (phrase * 2 + 1) * barTicks + barTicks / 2
                #expect(!inside.contains { $0.tick < breath + barTicks / 2 && $0.tick + $0.duration > breath })
            }
        }
        let cache = Cache.rendered(on.project)
        #expect(GuideVoice.withGuideLane(AudioTrackKernel.plan(on.project), project: on.project, cache: cache).lanes.last?.strip.isDry == false)
        // The song's sound and form are the same; only the melody, its words and its level differ.
        #expect(on.roles == off.roles && on.project.tracks.count == off.project.tracks.count && on.project.bpm == off.project.bpm)
        // Deterministic.
        let again = try #require(try WholeSongPipeline.run(WholeSongBrief(text: "warm indie pop about the sea", vocal: true), mode: .rules).draft)
        #expect(Self.shape(GuideVoice.melodyNotes(again.project, track: again.project.tracks[index])) == Self.shape(notes))
    }

    @Test func wholeSongVocalSingsClaudesWords() throws {
        // The canned Claude answers (UI tests' --claude-stub): Claude's lyrics draft is sung, not "la".
        let run = try WholeSongPipeline.run(WholeSongBrief(text: "summer by the sea", vocal: true), mode: .fixture)
        let draft = try #require(run.draft)
        let index = try #require(draft.guideIndex)
        let notes = GuideVoice.melodyNotes(draft.project, track: draft.project.tracks[index])
        let words = notes.compactMap(\.syllable).filter { $0 != "_" }
        #expect(!words.isEmpty && words.contains { !Self.neutral.contains($0) })
        #expect(draft.project.tracks[index].guideVoice?.leadVocal == true)
        // Every part's notes carry syllables: words where the draft gave them, neutral syllables elsewhere.
        for (part, section) in draft.project.sections.enumerated() where draft.sings[part] {
            let inside = notes.filter { $0.tick >= section.start && $0.tick < section.start + section.length }
            #expect(inside.isEmpty || inside.contains { $0.syllable != nil })
        }
        #expect(!GuideVoice.phrases(draft.project, lexicon: Self.lexicon).isEmpty)
        // Off, the same fixture keeps the 60 guide (words on the choir until the musician turns the voice on).
        let plain = try #require(try WholeSongPipeline.run(WholeSongBrief(text: "summer by the sea"), mode: .fixture).draft)
        #expect(plain.project.tracks[try #require(plain.guideIndex)].guideVoice == nil)
    }

    // MARK: The guide singer's lane (fixes found on the way)

    @Test func liveLaneFindsEnglishPhrasesWithTheLexicon() throws {
        let project = try Self.builder(vocal: true)
        let rendered = Cache.rendered(project)
        // The renderer keys the chorus's "la" with the lexicon (l aa); before 65 live playback looked it up without
        // one (l ae) and missed it ("loo" spells the same both ways).
        var blind = rendered
        blind.lexicon = nil
        let plan = AudioTrackKernel.plan(project)
        let found = GuideVoice.withGuideLane(plan, project: project, cache: blind).clips.count - plan.clips.count
        let all = GuideVoice.withGuideLane(plan, project: project, cache: rendered).clips.count - plan.clips.count
        let chorus = GuideVoice.phrases(project, lexicon: Self.lexicon).filter { GuideVoice.doubles($0, in: project) }.count
        #expect(chorus > 0 && found == all - 3 * chorus, "Each chorus phrase (and its two doubles) was missing")
        #expect(!GuideVoice.silencedTrackIndices(project, cache: rendered).isEmpty)
    }

    @Test func guideLaneFollowsMuteSoloFaderAndPan() throws {
        var project = try Self.builder(vocal: true)
        let (track, _) = try Self.sung(project)
        let cache = Cache.rendered(project)
        func lane(_ song: Project) -> AudioTrackKernel.Lane? { GuideVoice.withGuideLane(AudioTrackKernel.plan(song), project: song, cache: cache).lanes.last }
        project.tracks[track].gain = -12; project.tracks[track].pan = -0.4
        #expect(lane(project)?.gainDB == -19 && lane(project)?.pan == -0.4)
        project.tracks[track].mute = true
        #expect(lane(project)?.audible == false, "The guide off mutes the voice too")
        project.tracks[track].mute = false
        project.tracks[0].solo = true
        #expect(lane(project)?.audible == false)
        project.tracks[track].solo = true
        #expect(lane(project)?.audible == true)
        // A 60 guide (not a lead vocal) stays dry, at −3 dB per phrase, its lane 7 dB under the fader (−9 → −16).
        project.tracks[track].guideVoice?.leadVocal = nil
        project.tracks[track].gain = -9
        let quiet = GuideVoice.withGuideLane(AudioTrackKernel.plan(project), project: project, cache: cache)
        #expect(quiet.lanes.last?.strip.isDry == true && quiet.lanes.last?.gainDB == -16 && quiet.clips.allSatisfy { $0.gain == -3 && $0.adtCents == 0 })
    }

    // MARK: Less robotic (the quality pass, measured)

    /// A phrase of the topline as the singer gets it.
    static func phrase() throws -> GuidePhrase {
        let project = try builder(boomBap, vocal: true)
        return try #require(GuideVoice.phrases(project, lexicon: lexicon).first)
    }

    /// The synth's input before 65: every note its full length, no scoops (the onset of a note right after another
    /// had no room, so "la la la" sang "a a a").
    static func plainInput(_ phrase: GuidePhrase, bpm: Double) -> (notes: [LGSingNote], phones: [LGSingPhone]) {
        let secondsPerTick = 60.0 / bpm / Double(ppq)
        var notes: [LGSingNote] = [], phones: [LGSingPhone] = []
        for (note, syllable) in zip(phrase.notes, phrase.syllables) {
            let first = Int32(phones.count)
            phones += syllable.phones.map(\.kernel)
            notes.append(LGSingNote(start: GuideVoice.leadSeconds + Double(note.tick) * secondsPerTick, duration: max(0.06, Double(note.duration) * secondsPerTick),
                                    pitch: Float(note.pitch), velocity: Float(note.velocity) / 127, bendCents: 0, firstPhone: first, phoneCount: Int32(syllable.phones.count)))
        }
        return (notes, phones)
    }

    static func sing(_ notes: [LGSingNote], _ phones: [LGSingPhone], seconds: Double) -> [Float] {
        var out = [Float](repeating: 0, count: Int(seconds * 48_000) + 4_800)
        var voice = LGSingVoice(preset: 0, level: -6, breath: 0.05, vibratoCents: 22, vibratoHz: 5.2, seed: 60)
        let written = notes.withUnsafeBufferPointer { n in phones.withUnsafeBufferPointer { p in out.withUnsafeMutableBufferPointer { o in
            lg_sing_render(&voice, n.baseAddress, Int32(n.count), p.baseAddress, Int32(p.count), 48_000, o.baseAddress, Int32(o.count))
        } } }
        return Array(out.prefix(max(0, Int(written))))
    }

    /// The level (dB) in 5 ms frames from `start` for `seconds`.
    static func envelope(_ samples: [Float], from start: Double, seconds: Double) -> [Double] {
        let frame = 240
        let first = Int(start * 48_000), last = min(samples.count, first + Int(seconds * 48_000))
        return stride(from: first, to: last - frame, by: frame).map { index in
            let slice = samples[index..<(index + frame)]
            return 10 * log10(max(1e-12, slice.reduce(0.0) { $0 + Double($1 * $1) } / Double(frame)))
        }
    }

    /// Each consonant between two notes is heard as a dip in level: the deepest dip (dB under the softer of the two
    /// vowels around it) at each note change.
    static func consonantDips(_ samples: [Float], notes: [LGSingNote]) -> [Double] {
        zip(notes, notes.dropFirst()).compactMap { (_: LGSingNote, next: LGSingNote) -> Double? in
            let around = envelope(samples, from: max(0, next.start - 0.14), seconds: 0.24)
            guard around.count > 8 else { return nil }
            let before = around.prefix(8).max() ?? 0, after = around.suffix(8).max() ?? 0
            let low = around[(around.count / 2 - 6)..<(around.count / 2 + 2)].min() ?? 0
            return min(before, after) - low
        }
    }

    @Test func consonantsBetweenLegatoNotesAreSung() throws {
        let phrase = try Self.phrase()
        let bpm = 88.0
        let input = GuideVoice.kernelInput(phrase, bpm: bpm)
        let plain = Self.plainInput(phrase, bpm: bpm)
        // Notes that ran into the next onset now leave it room; none loses more than 40 %.
        for (index, (new, old)) in zip(input.notes, plain.notes).enumerated() {
            #expect(new.start == old.start && new.duration <= old.duration && new.duration >= old.duration * 0.6 - 1e-9, "note \(index)")
        }
        let now = Self.consonantDips(Self.sing(input.notes, input.phones, seconds: input.seconds), notes: input.notes)
        let before = Self.consonantDips(Self.sing(plain.notes, plain.phones, seconds: input.seconds), notes: plain.notes)
        let mean = { (values: [Double]) in values.reduce(0, +) / Double(max(1, values.count)) }
        print("guide vocal · consonant dips between notes: before \(String(format: "%.1f", mean(before))) dB, now \(String(format: "%.1f", mean(now))) dB (\(now.count) note changes)")
        #expect(mean(now) > mean(before) + 2, "The l's between notes are heard")
    }

    @Test func phrasesStartWithAScoopAndVaryTheirVibrato() throws {
        let phrase = try Self.phrase()
        let input = GuideVoice.kernelInput(phrase, bpm: 88)
        #expect(input.notes.first?.bendCents == GuideVoice.phraseScoopCents)
        // The scoop is heard: the first 60 ms of the phrase sit flat, then the note settles.
        func onsetCents(_ notes: [LGSingNote], _ phones: [LGSingPhone]) throws -> Double {
            let first = notes[0]
            let note = LGSingNote(start: first.start, duration: 0.5, pitch: first.pitch, velocity: first.velocity, bendCents: first.bendCents, firstPhone: first.firstPhone, phoneCount: first.phoneCount)
            let audio = Self.sing([note], phones, seconds: first.start + 0.7)
            let frames = try VoiceAnalyzer.frames(audio, sampleRate: 48_000)
            let early = frames.filter { $0.time > first.start + 0.02 && $0.time < first.start + 0.06 }.compactMap(\.midi)
            let settled = frames.filter { $0.time > first.start + 0.13 && $0.time < first.start + 0.2 }.compactMap(\.midi)
            guard !early.isEmpty, !settled.isEmpty else { return 0 }
            return (early.reduce(0, +) / Double(early.count) - settled.reduce(0, +) / Double(settled.count)) * 100
        }
        let scooped = try onsetCents(input.notes, input.phones)
        let plain = Self.plainInput(phrase, bpm: 88)
        let straight = try onsetCents(plain.notes, plain.phones)
        print("guide vocal · onset pitch against the settled note: before \(String(format: "%.0f", straight)) cents, now \(String(format: "%.0f", scooped)) cents")
        #expect(scooped < straight - 5)
        // Phrases do not all wobble alike, and the same phrase always sings the same way (a cached take stays exact).
        let project = try Self.builder(Self.boomBap, vocal: true)
        let voices = GuideVoice.phrases(project, lexicon: Self.lexicon).map { GuideVoice.voice($0, bpm: project.bpm) }
        #expect(Set(voices.map { "\($0.vibratoCents)/\($0.vibratoHz)" }).count > 1 || voices.count == 1)
        // 66: the rate centres on 5.3–6.0 Hz (the synth lets it wander around that).
        #expect(voices.allSatisfy { (18...30).contains($0.vibratoCents) && (5.29...6.01).contains($0.vibratoHz) })
        let once = try #require(GuideVoice.render(phrase, bpm: 88, rate: 48_000)), twice = try #require(GuideVoice.render(phrase, bpm: 88, rate: 48_000))
        #expect(once == twice && (once.map { abs($0) }.max() ?? 0) > 0.1)
    }

    // MARK: In front of the band (level, measured)

    /// The song's guide lanes alone through the kernel (its strip, room and doubles), as live playback plays them.
    static func voiceAlone(_ project: Project) throws -> [[Float]] {
        let phrases = GuideVoice.phrases(project, lexicon: lexicon)
        var library = AudioTakeLibrary()
        var ids: [String: UUID] = [:]
        for phrase in phrases {
            let key = GuideVoice.cacheKey(phrase, bpm: project.bpm, rate: 48_000)
            let id = StableID.uuid(key)
            ids[key] = id
            library.insert(id, samples: try #require(GuideVoice.render(phrase, bpm: project.bpm, rate: 48_000)), rate: 48_000)
        }
        let plan = GuideVoice.withGuideLane(AudioTrackKernel.Plan(clips: [], lanes: []), project: project, cache: Cache(ids: ids, lexicon: lexicon))
        guard let kernel = lg_create(48_000) else { throw ExportError.renderUnavailable }
        defer { lg_destroy(kernel) }
        guard library.withKernelTakes(Set(plan.clips.map(\.assetID)), { AudioTrackKernel.submit(plan, kernel: kernel, takes: $0) }) else { throw ExportError.renderUnavailable }
        let notes: [LGNote] = []
        guard lg_submit_samples_eq(kernel, notes, 0, project.bpm, 0, Int32(project.length), 0, 1, nil, nil, nil) != 0 else { throw ExportError.renderUnavailable }
        lg_master(kernel, 0); lg_metronome(kernel, 0)
        lg_seek(kernel, 0); lg_play(kernel, 1)
        let frames = Int(Double(project.length) / Double(ppq) * 60 / project.bpm * 48_000)
        var left: [Float] = [], right: [Float] = []
        var l = [Float](repeating: 0, count: 4_096), r = l
        while left.count < frames {
            let count = Int32(min(4_096, frames - left.count))
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in lg_render(kernel, lp.baseAddress, rp.baseAddress, count) } }
            left += l.prefix(Int(count)); right += r.prefix(Int(count))
        }
        return [left, right]
    }

    /// Integrated loudness of an export of the song (the guide singer is never exported), or of one track of it.
    static func exported(_ project: Project, samples: SampleLibrary, isolated: UUID? = nil) async throws -> Double {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vocal-" + UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        var song = project
        for index in song.tracks.indices where song.tracks[index].role == .drums { song.tracks[index].studioSound = nil }
        let settings = WAVSettings(sampleRate: 48_000, bitDepth: 16, tailSeconds: 0, dither: false)
        _ = try await OfflineRenderer.render(song, to: url, settings: settings, range: 0..<song.length, isolatedTrack: isolated, samples: samples)
        let wav = try LoudnessMeter.readWAV(url)
        return LoudnessMeter.measure(channels: wav.channels, rate: wav.rate).integratedLUFS
    }

    @Test func theVoiceSitsInFrontOfTheBand() async throws {
        for text in [Self.boomBap, Self.songForm] {
            let draft = try PreparedTrackDraft.make(brief: Self.brief(text, vocal: true), name: "Vocal", factoryDirectory: nil, sourcePrompt: text)
            let project = draft.project
            let (track, _) = try Self.sung(project)
            var band = project
            band.tracks[track].mute = true
            let lead = try #require(project.tracks.indices.first { AudibleArrangement.part(of: $0, in: project) == .lead })
            let voiceAudio = try Self.voiceAlone(project)
            let voice = LoudnessMeter.measure(channels: voiceAudio, rate: 48_000).integratedLUFS
            let mix = try await Self.exported(band, samples: draft.samples)
            let alone = try await Self.exported(band, samples: draft.samples, isolated: project.tracks[lead].id)
            // The chorus double spreads: the sides carry part of the voice.
            let side = zip(voiceAudio[0], voiceAudio[1]).reduce(0.0) { $0 + Double(($1.0 - $1.1) * ($1.0 - $1.1)) }
            let mid = zip(voiceAudio[0], voiceAudio[1]).reduce(0.0) { $0 + Double(($1.0 + $1.1) * ($1.0 + $1.1)) }
            print("guide vocal · \(text.prefix(24)): voice \(String(format: "%.1f", voice)) LUFS, lead \(String(format: "%.1f", alone)), band \(String(format: "%.1f", mix)); side/mid \(String(format: "%.1f", 10 * log10(max(1e-12, side / max(1e-12, mid))))) dB")
            // The per-voice trims (`VoiceLevel`) play the stand-in lead 16.5 dB under its fader, at a
            // recording's level, so the lead alone no longer bounds the voice from above: the band does.
            #expect(voice > alone + 1, "The voice sits over the generated lead")
            // 66: at `VocalTopline.gain` −5 the voice measured 3.2 (boom bap) and 2.4 LU (song form) over the band.
            #expect(voice > mix - 1 && voice < mix + 4, "In front of the band, not on top of it")
            #expect(side > 0)
        }
    }
}
