import Testing
import Foundation
@testable import MusicDomain

/// 60 · "Whole song in one tap" (architect A5, B2): the three Claude tasks on canned answers for ten
/// genres, repairs on broken plans, the free version on this iPhone, one Undo, the cost model, the
/// privacy of the requests, words fitted to the guide, mixing a voice in words and the players'
/// song actions.
struct WholeSongTests {
    static let genres: [BeatPreset.Genre] = [.pop, .lofi, .rnb, .rock, .acoustic, .house, .trap, .jazz, .funk, .synthwave]

    /// Checks a JSON value against one of our structured-output schemas (types, enums, every
    /// property present and none extra), as the API's strict mode does.
    static func violations(_ value: Any, _ schema: JSONValue, _ path: String = "$") -> [String] {
        guard case .object(let rules) = schema, case .string(let type)? = rules["type"] else { return ["\(path): no schema"] }
        switch type {
        case "object":
            guard let object = value as? [String: Any], case .object(let properties)? = rules["properties"] else { return ["\(path): not an object"] }
            var found: [String] = []
            for (key, rule) in properties {
                if let item = object[key] { found += violations(item, rule, path + "." + key) } else { found.append("\(path).\(key) is missing") }
            }
            found += object.keys.filter { properties[$0] == nil }.map { "\(path).\($0) is not in the schema" }
            return found
        case "array":
            guard let array = value as? [Any], let items = rules["items"] else { return ["\(path): not an array"] }
            return array.enumerated().flatMap { violations($0.element, items, "\(path)[\($0.offset)]") }
        case "string":
            guard let text = value as? String else { return ["\(path): not a string"] }
            if case .array(let values)? = rules["enum"], !values.contains(.string(text)) { return ["\(path): “\(text)” is not allowed"] }
            return []
        case "integer":
            guard let number = value as? NSNumber, number.doubleValue == number.doubleValue.rounded() else { return ["\(path): not an integer"] }
            return []
        case "number": return value is NSNumber ? [] : ["\(path): not a number"]
        case "boolean": return value is Bool || value is NSNumber ? [] : ["\(path): not a boolean"]
        default: return ["\(path): unknown type \(type)"]
        }
    }

    static func json<P: Encodable>(_ plan: P) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)) }

    static func brief(_ genre: BeatPreset.Genre? = .pop, language: WholeSongLanguage = .english, text: String = "warm indie pop about summer by the sea") -> WholeSongBrief {
        WholeSongBrief(text: text, genre: genre, mood: .bright, language: language)
    }

    @Test func fixturePlansForTenGenresAreValidAndNeedNoRepairs() throws {
        for genre in Self.genres {
            for language in [WholeSongLanguage.english, .russian] {
                let brief = Self.brief(genre, language: language)
                let plan = SongPlanTask.fixturePlan(.init(brief: brief, language: "en"))
                #expect(Self.violations(try Self.json(plan), SongPlanTask.schema).isEmpty, "\(genre): the plan matches its schema")
                let run = try WholeSongPipeline.run(brief, mode: .fixture)
                let draft = try #require(run.draft)
                #expect(run.isReady && run.steps == WholeSongStep.allCases, "\(genre): every step ran")
                // 84: the quiet background nobody asked for is named in the notes; nothing else is.
                #expect(draft.repairs == draft.project.tracks.filter(Texture.isBed).map(Texture.note(for:)), "\(genre): no repairs: \(draft.repairs)")
                #expect(draft.fit.isEmpty, "\(genre): every fixture line fits its phrase")
                #expect(draft.project.sections.count == 6 && draft.project.length <= 64 * barTicks)
                #expect(draft.project.sections.allSatisfy { $0.backing?.players != nil }, "Whole song turns the session players on")
                #expect(draft.lyricParts.count == 6 && LyricsDraftTask.parts(draft).count == 4, "Choruses written once are sung in every chorus")
                let guide = try #require(draft.guideIndex)
                let pad = try #require(draft.project.tracks[guide].instrumentSample)
                #expect(draft.sounds.filter { $0.asset == pad }.count == 1, "The guide plays the choir pad")
                // 64: the other sounds are the drum machine's pads an electronic beat plays.
                #expect(draft.sounds.filter { $0.asset != pad }.map(\.asset) == WholeSongRules.drumSounds(draft).map(\.asset))
                let notes = Compiler.notes(draft.project).filter { $0.track == guide }
                #expect(notes.count > 40 && notes.allSatisfy { draft.vocalRange.contains($0.pitch) })
                #expect(draft.project.studioMix != nil && draft.project.masterFX?.limiter == true)
                // The other two answers match their schemas too.
                var melodyRun = WholeSongRun(brief: brief, engine: .claude)
                melodyRun.start()
                let planned = try WholeSongPipeline.perform(.plan, run: melodyRun, mode: .fixture, language: "en", defaults: SoundDefaults(instruments: false)).0
                melodyRun.complete(.plan, draft: planned, source: .claude)
                let melody = GuideMelodyTask.fixturePlan(.init(brief: brief, draft: planned, language: "en"))
                #expect(Self.violations(try Self.json(melody), GuideMelodyTask.schema).isEmpty)
                let lyrics = LyricsDraftTask.fixturePlan(.init(brief: brief, draft: try #require(run.draft), language: "en"))
                #expect(Self.violations(try Self.json(lyrics), LyricsDraftTask.schema).isEmpty)
            }
        }
    }

    @Test func brokenPlansAreRepairedAndListed() throws {
        var plan = SongPlanTask.fixturePlan(.init(brief: Self.brief(), language: "en"))
        plan.tempo = 300
        plan.key.root = "H"
        plan.scale = "no-such-scale"
        plan.vocal = .init(low: "C2", high: "nonsense", guide: "kazoo")
        plan.parts[0].role = "hook"
        plan.parts[0].bars = 40
        plan.parts[1].players = .init(complexity: 9, intensity: -2, fills: "tons", vocalSpace: "huge")
        plan.parts[2].chords = [.init(symbol: "Xyz", beats: 4)]
        plan.parts += Array(repeating: plan.parts[3], count: 6)
        let draft = try WholeSongBuilder.draft(plan, brief: Self.brief())
        #expect(draft.project.sections.count <= 8 && draft.project.length <= 64 * barTicks)
        #expect(draft.project.bpm == 220 && draft.project.keyRoot == 9)
        #expect(draft.vocalRange == 57...76 && draft.guideSound == "choir")
        #expect(draft.roles[0] != "hook" && WholeSongBuilder.roles.contains(draft.roles[0]))
        let players = try #require(draft.project.sections[1].backing?.players)
        #expect(players.drums?.complexity == 1 && players.drums?.intensity == 0 && players.fills?.amount == .few)
        #expect(draft.repairs.count >= 8, "Every fix is listed: \(draft.repairs)")
        // A plan with no parts is not a song.
        plan.parts = []
        #expect(throws: (any Error).self) { try WholeSongBuilder.draft(plan, brief: Self.brief()) }
    }

    /// The song's written pitches with session players off.
    static func written(_ project: Project) -> [Int] {
        var plain = project
        for index in plain.sections.indices { plain.sections[index].backing?.players = nil }
        return Compiler.notes(plain).map(\.pitch)
    }

    @Test func theFreeVersionRunsOnThisIPhoneWithoutWords() throws {
        let run = try WholeSongPipeline.run(Self.brief(.lofi), mode: .rules)
        let draft = try #require(run.draft)
        #expect(run.isReady && run.steps == [.plan, .melody, .sound, .guide] && run.rows.count == 5)
        #expect(run.steps.allSatisfy { run.source(of: $0) == .iphone } && run.spent == 0 && run.requests == 0)
        #expect(draft.lyricParts.isEmpty && draft.project.sections.allSatisfy { $0.lyrics == nil })
        #expect(draft.guideIndex != nil && !draft.guideNotes(part: 1).isEmpty)
        #expect(draft.repairs.isEmpty && draft.project.studioMix?.room == .spacious, "Lo-fi is mixed in a spacious room")
        // Deterministic: the same request writes the same song. Session players vary their fills by
        // each new track's identity (FeelDice), so compare what is written, players set aside.
        let again = try #require(try WholeSongPipeline.run(Self.brief(.lofi), mode: .rules).draft)
        #expect(Self.written(again.project) == Self.written(draft.project))
        // "Another version" makes a different one.
        var other = Self.brief(.lofi); other.variation = 1
        let varied = try #require(try WholeSongPipeline.run(other, mode: .rules).draft)
        #expect(varied.project.keyRoot != draft.project.keyRoot || Compiler.notes(varied.project).map(\.pitch) != Compiler.notes(draft.project).map(\.pitch))
    }

    @Test func applyingIsOneUndoOnANewProject() throws {
        let draft = try #require(try WholeSongPipeline.run(Self.brief(), mode: .fixture).draft)
        var empty = Project(name: "New song", bars: 4)
        empty.revision = 3
        var song = WholeSongRules.rebase(draft.project, onto: empty, name: "  Sea  ")
        #expect(song.id == empty.id && song.revision == empty.revision && song.name == "Sea")
        try WholeSongRules.addVoiceTrack(to: &song)
        let voice = try #require(song.audioTracks?.first)
        #expect(voice.kind == .vocal && voice.inserts?.preset == .clean && voice.sends?.room == 0.20 && voice.clips.isEmpty)
        var history = History(), current = empty
        try history.apply(&current) { $0 = song }
        #expect(current.sections.count == 6 && history.canUndo)
        history.undo(&current)
        #expect(current.sections == empty.sections && current.tracks == empty.tracks && current.id == empty.id, "One Undo brings the empty song back")
        #expect(WholeSongRules.singingStart(draft) == 1, "Sing over it starts at the first chorus")
    }

    @Test func aSongCostsLessThanThirtyCentsWithOneRetry() {
        let opus = WholeSongCost.estimate(model: .best, lyrics: true)
        #expect(opus.requests == 3...4)
        #expect(opus.low >= 0.03 && opus.low < opus.high && opus.high <= 0.25, "Opus: \(opus.low)–\(opus.high)")
        #expect(WholeSongCost.withRetry(model: .best, lyrics: true) <= 0.30)
        #expect(WholeSongCost.estimate(model: .fast, lyrics: true).high < 0.02)
        #expect(WholeSongCost.estimate(model: .best, lyrics: false).requests == 2...3)
        // The fixture answers count like real ones: three requests, their sum shown during and after.
        let run = try? WholeSongPipeline.run(Self.brief(), mode: .fixture)
        #expect(run?.requests == 3 && (run?.spent ?? 0) > 0 && (run?.spent ?? 1) < 0.30 && (run?.tokens ?? 0) > 0)
    }

    @Test func requestsCarryNoAudioTakesOrVoiceData() throws {
        let brief = Self.brief()
        var run = WholeSongRun(brief: brief, engine: .claude)
        run.start()
        var draft = try WholeSongPipeline.perform(.plan, run: run, mode: .fixture, language: "en", defaults: SoundDefaults(instruments: false)).0
        run.complete(.plan, draft: draft, source: .claude)
        draft = try WholeSongPipeline.perform(.melody, run: run, mode: .fixture, language: "en", defaults: SoundDefaults(instruments: false)).0
        // Even a song with recordings and sung-note data sends none of it.
        let recorded = try Golden59.audio()
        draft.project.audioTracks = recorded.audioTracks
        draft.project.audioAssets = recorded.audioAssets
        let ids = (recorded.audioAssets ?? []).map(\.id.uuidString) + (recorded.audioTracks ?? []).map(\.id.uuidString)
        #expect(!ids.isEmpty)
        let bodies = [
            try ClaudePipeline.body(SongPlanTask.self, input: .init(brief: brief, language: "en"), model: .best),
            try ClaudePipeline.body(GuideMelodyTask.self, input: .init(brief: brief, draft: draft, language: "en"), model: .best),
            try ClaudePipeline.body(LyricsDraftTask.self, input: .init(brief: brief, draft: draft, language: "en"), model: .best),
        ]
        for body in bodies {
            let text = String(decoding: body, as: UTF8.self)
            #expect(!text.contains("base64") && !text.contains("voiceTakes") && !text.contains("\"image\""))
            #expect(ids.allSatisfy { !text.contains($0) }, "No take or track id")
            #expect(!text.contains(recorded.name), "No project name")
            let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            #expect((json["max_tokens"] as? Int ?? 0) <= 6000)
            let system = try #require(json["system"] as? [[String: Any]])
            // 66: the safety preamble goes first, then the cached primer.
            #expect(system.first?["text"] as? String == ClaudeSafety.preamble && system.dropFirst().first?["text"] as? String == ClaudePrimer.text,
                    "The safety preamble, then the cached primer")
        }
        #expect(SongPlanTask.profile.tier == .heavy && GuideMelodyTask.profile.tier == .heavy && LyricsDraftTask.profile.tier == .heavy)
        #expect(LyricsDraftTask.profile.scopes == [.music, .words] && !LyricsDraftTask.profile.scopes.contains(.lyrics), "A draft, never the musician's lyrics")
        #expect(run.scopes == [.music, .notes, .words] && WholeSongRun(brief: brief, engine: .iphone).scopes.isEmpty)
        var noWords = brief; noWords.language = .none
        #expect(!WholeSongRun(brief: noWords, engine: .claude).scopes.contains(.words) && !WholeSongRun(brief: noWords, engine: .claude).steps.contains(.lyrics))
    }

    @Test func theWordsConsentIsHonest() {
        let titles = ClaudeDataScope.words.titles
        #expect(titles.count == 1 && titles[0].contains("draft") && titles[0].contains("your own lyrics are not sent"))
        #expect(ClaudeDataScope.lyrics.titles == ["Your lyrics, only for the feature you ask"])
        #expect(ClaudeDataScope.all.contains(.words) && ClaudeDataScope.words.rawValue == 32)
    }

    @Test func linesFitTheirPhrasesOrAreMarkedNeverRewritten() {
        let phrase = (0..<4).map { NoteEvent(tick: $0 * ppq, duration: ppq, pitch: 60 + $0) }
        let second = (0..<4).map { NoteEvent(tick: 2 * barTicks + $0 * ppq, duration: ppq, pitch: 67) }
        #expect(LyricFit.targets(phrase + second) == [4, 4])
        // 5 syllables on 4 notes: the longest note splits.
        let longer = LyricFit.fit(lines: ["summer river sea"], to: phrase, part: 0)
        #expect(longer.notes.count == 5 && longer.marks.isEmpty && longer.changed == 1)
        #expect(longer.notes.compactMap(\.syllable) == ["sum-", "mer", "ri-", "ver", "sea"])
        #expect(longer.notes.reduce(0) { $0 + $1.duration } == 4 * ppq, "A split keeps the phrase's length")
        // 3 syllables on 4 notes: two short neighbours merge.
        let shorter = LyricFit.fit(lines: ["golden sea"], to: phrase, part: 0)
        #expect(shorter.notes.count == 3 && shorter.marks.isEmpty)
        // 8 syllables on 4 notes: marked, the notes and the words stay.
        let far = LyricFit.fit(lines: ["summer river golden morning"], to: phrase, part: 2)
        #expect(far.notes.count == 4 && far.marks == [LyricFit.Mark(part: 2, line: 0, syllables: 8, notes: 4)] && far.marks[0].longer)
        #expect(LyricFit.summary(far.marks) == ["Lines longer than their phrase: 1"])
        // Russian syllables, and the musician's own melody never bends.
        let own = LyricFit.fit(lines: ["Море и небо"], to: phrase, part: 0, bends: false)
        #expect(own.notes.count == 4 && own.marks.count == 1 && own.notes.map(\.pitch) == phrase.map(\.pitch))
        // A line with no phrase is marked; a phrase with no line keeps its notes.
        let extra = LyricFit.fit(lines: ["sea light we go", "sea", "home"], to: phrase + second, part: 0)
        #expect(extra.marks.contains { $0.line == 2 && $0.notes == 0 } && extra.marks.contains { $0.line == 1 && !$0.longer } && extra.notes.count == 8)
    }

    @Test func theWordsInTheSongAreClaudesLinesUnchanged() throws {
        var run = WholeSongRun(brief: Self.brief(), engine: .claude)
        run.start()
        for step in [WholeSongStep.plan, .melody] {
            let draft = try WholeSongPipeline.perform(step, run: run, mode: .fixture, language: "en", defaults: SoundDefaults(instruments: false)).0
            run.complete(step, draft: draft, source: .claude)
        }
        let draft = try #require(run.draft)
        let verse = LyricFit.targets(draft.guideNotes(part: 0))
        var lines = verse.map { _ in "Sea light we go" }
        lines[0] = "A very long line that cannot possibly fit into one short phrase at all"
        let plan = LyricsDraftPlan(title: "  Tide  ", parts: [.init(part: 1, lines: lines.map { .init(text: $0, syllables: 4) }),
                                                            .init(part: 2, lines: [.init(text: "Golden sea", syllables: 3)]),
                                                            .init(part: 1, lines: [.init(text: "duplicate", syllables: 3)])], explanation: "")
        let result = try WholeSongLyrics.apply(plan, to: draft)
        #expect(result.project.sections[0].lyrics == lines.joined(separator: "\n"), "Words are never rewritten")
        #expect(result.project.sections[3].lyrics == "Golden sea" && result.project.sections[5].lyrics == "Golden sea", "The chorus is sung in every chorus")
        #expect(result.fit.contains { $0.part == 0 && $0.line == 0 && $0.longer } && result.title == "Tide")
        let sung = Compiler.notes(result.project).filter { $0.track == result.guideIndex && $0.lyric != nil }
        #expect(!sung.isEmpty, "Syllables are on the guide notes")
    }

    @Test func theRunMovesStepByStepAndOnlyTheWordsMayFailQuietly() throws {
        var run = WholeSongRun(brief: Self.brief(), engine: .claude)
        #expect(run.rows == WholeSongRow.allCases && run.status(.form) == .waiting)
        #expect(run.start() == .plan && run.status(.chords) == .working && run.source(of: .instruments) == .claude && run.source(of: .mix) == .iphone)
        // The plan fails: Retry or finish on this iPhone (then no words).
        #expect(run.fail(.plan) == nil && run.status(.instruments) == .failed && WholeSongRow.failureRow(.plan) == .instruments)
        #expect(run.finishOnIPhone() == .plan && run.engine == .iphone && !run.steps.contains(.lyrics) && run.rows.count == 5)
        let draft = try WholeSongPipeline.perform(.plan, run: run, mode: .rules, language: "en", defaults: SoundDefaults(instruments: false)).0
        #expect(run.complete(.plan, draft: draft, source: .iphone) == .melody && run.source(of: .form) == .iphone)
        // The words fail: the song is built without them.
        var words = WholeSongRun(brief: Self.brief(), engine: .claude)
        words.start()
        words.complete(.plan, draft: draft, source: .claude, usage: ClaudeUsage(inputTokens: 10, outputTokens: 10, cacheReadTokens: 0, model: ClaudeModelChoice.best.rawValue))
        words.complete(.melody, draft: draft, source: .claude)
        #expect(words.current == .lyrics && words.fail(.lyrics) == .sound && words.lyricsFailed && words.status(.lyrics) == .failed)
        words.complete(.sound, draft: draft, source: .iphone)
        #expect(words.complete(.guide, draft: draft, source: .iphone) == nil && words.isReady && words.status(.mix) == .done)
        #expect(words.requests == 1 && words.spent > 0)
        // "Different lyrics" asks again (a new variation) and redoes the rules after them.
        #expect(words.againLyrics() == .lyrics && words.brief.variation == 1 && !words.lyricsFailed && words.status(.mix) == .waiting)
        // Stop applies nothing.
        var stopped = WholeSongRun(brief: Self.brief(), engine: .claude)
        stopped.start(); stopped.stop()
        #expect(stopped.state == .stopped && stopped.draft == nil)
    }

    @Test func aLockedMelodyStaysExactlyTheMusicians() throws {
        var expression = NoteExpression()
        expression.vibrato = Vibrato(rateHz: 5.5, depthCents: 30, delayTicks: 120)
        var notes = (0..<12).map { NoteEvent(tick: $0 * 2 * ppq, duration: ppq + 37, pitch: 64 + ($0 % 5), velocity: 70 + $0) }
        notes[3].expression = expression
        var brief = Self.brief()
        brief.lockedMelody = WholeSongLockedMelody(notes: notes, role: "chorus", bars: 6)
        let run = try WholeSongPipeline.run(brief, mode: .fixture)
        let draft = try #require(run.draft)
        let chorus = try #require(draft.roles.firstIndex(of: "chorus"))
        let kept = draft.guideNotes(part: chorus)
        #expect(kept == notes, "The locked part is the musician's notes, byte for byte")
        #expect(!draft.melodyTargets.contains(chorus) && draft.lockedRole == "chorus")
        // Claude writing that part anyway is discarded and listed.
        var plan = GuideMelodyTask.fixturePlan(.init(brief: brief, draft: draft, language: "en"))
        plan.lines.append(.init(part: chorus + 1, bars: [MelodyBarLine(bar: draft.project.sections[chorus].start / barTicks + 1, notes: "C4:4")]))
        var melodyRun = WholeSongRun(brief: brief, engine: .claude)
        melodyRun.start()
        let planned = try WholeSongPipeline.perform(.plan, run: melodyRun, mode: .fixture, language: "en", defaults: SoundDefaults(instruments: false)).0
        let changed = try WholeSongMelody.apply(plan, to: planned, lockedMelody: brief.lockedMelody)
        #expect(changed.guideNotes(part: chorus) == notes && changed.repairs.contains { $0.contains("not one the melody was asked for") })
        // The request carries the notes (scope notes), never audio.
        let body = String(decoding: try ClaudePipeline.body(SongPlanTask.self, input: .init(brief: brief, language: "en"), model: .best), as: UTF8.self)
        #expect(body.contains("Locked melody for chorus") && body.contains("bar 1: "))
    }

    @Test func mixingAVoiceInWords() throws {
        #expect(VocalMixWords.preset(for: "как на радио") == .radio && VocalMixWords.preset(for: "теплее") == .warm)
        #expect(VocalMixWords.preset(for: "lo-fi vocal") == .lofi && VocalMixWords.preset(for: "more upfront, like rap") == .rap)
        #expect(VocalMixWords.preset(for: "чище и прозрачнее") == .clean && VocalMixWords.preset(for: "brighter, airy") == .pop)
        #expect(VocalMixWords.preset(for: "drums louder") == nil)
        var song = try Golden59.audio()
        song.audioTracks?[1].kind = .vocal
        let parsed = MixWords.understand("голос как на радио, барабаны тише", project: song)
        #expect(parsed.actions.first == SongAction(kind: "setVocalChain", value: "radio") && parsed.actions.contains { $0.kind == "trackGain" && $0.value == "drums" })
        #expect(MixWords.understand("warmer", project: song).actions == [SongAction(kind: "masterTweak", value: "warmer")], "Without a word for the voice it is the master's")
        let applied = MixWords.candidate(parsed.actions, project: song)
        #expect(applied.audioTracks?[1].inserts == VocalChainPreset.radio.chain && applied.audioTracks?[1].sends == VocalChainPreset.radio.sends)
        #expect(applied.audioTracks?[0].inserts == nil && (try? applied.validate()) != nil && applied.requiredSchemaVersion == 17, "Only the vocal track")
        #expect(SongAction(kind: "setVocalChain", value: "warm").isMix && SongAction.kinds.contains("setVocalChain"))
        let none = MixWords.understand("vocal like the radio", project: Project.demo())
        #expect(none.actions.isEmpty && none.unknown.count == 1, "No vocal track in this song")
    }

    @Test func playersFollowSongActions() throws {
        let draft = try #require(try WholeSongPipeline.run(Self.brief(), mode: .rules).draft)
        var song = draft.project
        try SongActionResolver.apply(SongAction(kind: "setComplexity", part: 1, value: "drums", amount: 0.8), to: &song)
        try SongActionResolver.apply(SongAction(kind: "setIntensity", part: 2, value: "all", amount: 1), to: &song)
        try SongActionResolver.apply(SongAction(kind: "setFills", value: "many", amount: 0.6), to: &song)
        try SongActionResolver.apply(SongAction(kind: "setVocalSpace", value: "strong"), to: &song)
        #expect(song.sections[0].backing?.players?.drums?.complexity == 0.8)
        #expect([song.sections[1].backing?.players?.drums?.intensity, song.sections[1].backing?.players?.bass?.intensity, song.sections[1].backing?.players?.keys?.intensity] == [1, 1, 1])
        #expect(song.sections.allSatisfy { $0.backing?.players?.fills == FillSettings(amount: .many, complexity: 0.6) && $0.backing?.players?.vocalSpace == .strong })
        #expect(throws: (any Error).self) { try SongActionResolver.apply(SongAction(kind: "setComplexity", part: 1, value: "flute", amount: 1), to: &song) }
        // A classic song turns players on only where asked.
        var classic = Project.demo()
        try SongActionResolver.apply(SongAction(kind: "setVocalSpace", part: 1, value: "gentle"), to: &classic)
        #expect(classic.sections[0].backing?.players == SessionPlayers(vocalSpace: .gentle))
        #expect(SongAction(kind: "setFills", part: 1, value: "few").describe(in: classic).contains("Players"))
        #expect(ClaudePrimer.text.contains("PLAYERS") && ClaudePrimer.text.contains("setVocalSpace") && ClaudePrimer.text.contains("PART ROLES"))
    }

    @Test func rowsSaySoWhatWasMade() throws {
        let run = try WholeSongPipeline.run(Self.brief(), mode: .fixture)
        let draft = try #require(run.draft)
        #expect(WholeSongSummary.form(draft.project).hasPrefix("Verse · Chorus · Verse · Chorus · Bridge · Chorus · "))
        #expect(WholeSongSummary.chords(draft).hasPrefix("Verse: ") && WholeSongSummary.melody(draft).hasPrefix("Chorus: notes "))
        #expect(WholeSongSummary.lyrics(draft) == "Parts with words: 6 · lines: \(draft.lyricParts.reduce(0) { $0 + (draft.project.sections[$1].lyrics?.split(separator: "\n").count ?? 0) })")
        #expect(WholeSongSummary.mix(draft.project) == "Studio, room: A little · −14 LUFS" && WholeSongSummary.duration(draft.project).contains(":"))
        #expect(WholeSongRow.allCases.map(\.step) == [.plan, .plan, .plan, .melody, .lyrics, .sound])
    }

    /// Every key the code reads from `WholeSong.strings` is in the RU and EN tables, with the same
    /// placeholders (the presentation audit reads only the frozen `Localizable.strings`).
    @Test func everyWholeSongKeyIsTranslated() throws {
        let root = SoundRealismCompatibilityTests.repository
        func table(_ language: String) throws -> [String: String] {
            let url = root.appendingPathComponent("Resources/\(language).lproj/WholeSong.strings")
            return try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String])
        }
        let en = try table("en"), ru = try table("ru")
        let folders = ["App", "Features", "AudioRuntime", "Packages/MusicDomain/Sources/MusicDomain"]
        let call = try NSRegularExpression(pattern: #"(?:WholeSongStrings|WS)\.t\(\s*"((?:[^"\\]|\\.)*)""#)
        var keys: Set<String> = []
        for folder in folders {
            let url = root.appendingPathComponent(folder)
            for name in try FileManager.default.contentsOfDirectory(atPath: url.path) where name.hasSuffix(".swift") {
                let source = try String(contentsOf: url.appendingPathComponent(name), encoding: .utf8)
                for match in call.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                    guard let range = Range(match.range(at: 1), in: source) else { continue }
                    let raw = String(source[range])
                    let decoded = try JSONSerialization.jsonObject(with: Data(("\"" + raw + "\"").utf8), options: .fragmentsAllowed) as? String ?? raw
                    keys.insert(decoded)
                }
            }
        }
        #expect(keys.count > 60, "The scan finds the whole-song keys (\(keys.count))")
        let missing = keys.filter { en[$0] == nil || ru[$0] == nil }.sorted()
        #expect(missing.isEmpty, "Missing in WholeSong.strings: \(missing)")
        for title in (ClaudeDataScope.words.titles + ClaudeDataScope.lyrics.titles) { #expect(ru[title] != nil, "The consent line “\(title)” is translated") }
        for mood in WholeSongMood.allCases { #expect(ru[mood.title] != nil) }
        for language in WholeSongLanguage.allCases { #expect(ru[language.title] != nil) }
        for row in WholeSongRow.allCases { #expect(ru[row.title] != nil) }
    }
}
