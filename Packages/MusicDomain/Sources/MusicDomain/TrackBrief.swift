import Foundation

public enum TrackBriefError: Error, LocalizedError {
    case unknownIdea, tooManyChords, invalidTempo, invalidLength, invalidChord(String), invalidIntro
    public var errorDescription: String? {
        switch self {
        case .unknownIdea: NSLocalizedString("Try describing a rhythm or mood, or choose the settings below.", comment: "Track builder")
        case .tooManyChords: NSLocalizedString("Use at most one chord per bar.", comment: "Track builder")
        case .invalidTempo: NSLocalizedString("Enter a tempo from 40 to 240 BPM.", comment: "Track builder")
        case .invalidIntro: NSLocalizedString("The intro must end before the last bar finishes.", comment: "Track builder")
        case .invalidLength: NSLocalizedString("Choose a length of 4, 8 or 16 bars.", comment: "Track builder")
        case .invalidChord(let symbol): String(format:NSLocalizedString("Check the chord %@.",comment:"Track builder"), symbol)
        }
    }
}

public enum HipHopFeel: String, Codable, CaseIterable, Sendable {
    case boomBap = "Boom bap"
    case westCoast = "West Coast"
}

public struct TrackBrief: Codable, Equatable, Sendable {
    public var style: SketchStyle = .house
    public var tempo = 120
    public var root = 0
    public var minor = false
    public var songForm: SongFormBrief?
    public var bars = 8
    public var chordText = ""
    public var hipHopFeel: HipHopFeel = .boomBap
    public var introBars = 0
    public var endBreak = false
    public var laidBackKeys = false
    // Convert a small, audible performance delay to score ticks at the final tempo.
    var keysOffset: Int { laidBackKeys ? Int((0.024 * Double(tempo * ppq) / 60).rounded()) : 0 }
    public var drumVariation: UInt32 = 0
    public var bassVariation: UInt32 = 0
    public var seed: UInt32 = 1
    /// Absent in older recipes, whose saved seed becomes their first take.
    public internal(set) var auditionTake: ArrangementTake?
    /// 61 · Catalog instruments the description names, one per track ("handpan and bansuri flute":
    /// chords hang, melody concert-flute). `PreparedTrackDraft` puts them on the tracks; nil keeps
    /// the builder's own sounds. Absent in older recipes.
    public var instruments: BackingPlan.Instruments?
    /// 61 · False when the description wants no drums (it names only melodic instruments, or says
    /// "no drums"); nil plays them.
    public var drums: Bool?
    /// 61 · Notes for instruments the library plays with a stand-in (English keys of
    /// `WholeSong.strings`, as `SongFormBrief.skipped` holds its wishes).
    public var standIns: [String]?
    /// 65 · The genre of a description that wants no beat and names none of the builder's grooves
    /// («тихий эмбиент без ударных: живой хэндпан и бансури»: acoustic). The builder then plays it as
    /// the offline composer and Whole Song do (`RulesBackingComposer.defaults(for:)`): the genre's
    /// texture on the bar instead of house stabs, a held bass on the genre's recorded bass (not the
    /// synth preset). Nil plays the style's groove. Absent in older recipes.
    public var beatlessGenre: BeatPreset.Genre?
    /// 66 · How the description wants the style played (`MusicStyleProfile`: London jazz's straight
    /// drums, a handpan picking an ostinato, a bowed cello on the bass line instead of the double
    /// bass); the builder's drums, bass, keys and lead follow it and the draft takes its kit and
    /// space. Nil plays the builder's own grooves. Absent in older recipes.
    public var styleProfile: MusicStyleProfile?
    /// 65 · "Guide vocal (sketch voice)": the draft gets a topline the guide singer sings over the track
    /// (`VocalTopline`, our formant synth on "la" and "loo", not a real singer). Nil (off) leaves the draft as
    /// before. Absent in older recipes.
    public var vocal: Bool?
    /// 84 · What the musician typed or picked by hand of the chords, the key and the tempo; nil where all three were proposed. It is theirs in
    /// the song that is made of the brief (`AppMusic`). Absent in older recipes.
    public var typed: AppMusic.Choices?
    public init() {}

    /// 61 · The stand-in notes in the app's language ("No bansuri in the library — the concert flute plays").
    public var instrumentNotes: [String] { (standIns ?? []).map { InstrumentRequest.note($0) } }

    /// 61 · Reads the instruments a description names and whether it wants drums.
    mutating func readInstruments(_ prompt: String, styled: Bool) -> Bool {
        // 66: with the profile's substitutions ("cello instead of double bass": the cello on the bass).
        let wanted = (styleProfile.map { $0.instruments(in: prompt) } ?? InstrumentRequest.plan(prompt)).map { StyleBand.resolvingBareGuitar($0, words: prompt) }
        if let wanted {
            instruments = wanted
            let ids = Set([wanted.chords, wanted.bass, wanted.melody, wanted.drums].compactMap { $0 })
            let notes = InstrumentRequest.standInKeys(in: prompt, playing: ids)
            standIns = notes.isEmpty ? nil : notes
        }
        if !InstrumentRequest.wantsRhythm(prompt) { drums = false }
        else if wanted != nil || styled { drums = nil }
        beatlessGenre = Self.beatlessGenre(prompt, drums: drums, styled: styled)
        return wanted != nil
    }

    /// 65 · The genre a description that wants no beat and names no groove points to (`beatlessGenre`).
    static func beatlessGenre(_ prompt: String, drums: Bool?, styled: Bool) -> BeatPreset.Genre? {
        guard drums == false, !styled else { return nil }
        // 84: "A minor, piano" and "handpan and flute" name no style: recorded instruments beside them as well, not a house bass and a synth lead.
        let quiet = InstrumentRequest.plan(prompt) != nil && InstrumentRequest.synthsWanted(prompt).isEmpty
        return RulesBackingComposer.genre(for: prompt) ?? (quiet ? .acoustic : nil)
    }

    /// 67 · A key for a draft whose words name none: every root, keys guitars and voices like first.
    static func variedRoot(_ pick: UInt64, minor: Bool) -> Int {
        let roots = minor ? [9, 4, 2, 7, 0, 11, 5, 6, 1, 3, 10, 8] : [0, 7, 2, 5, 9, 4, 10, 3, 11, 8, 6, 1]
        return roots[Int((pick >> 7) % UInt64(roots.count))]
    }

    /// 67 · The style's tempo, moved up to about ±8% by the variation (inside the style's range).
    static func variedTempo(_ tempo: Int, pick: UInt64, range: ClosedRange<Int>?) -> Int {
        let steps = [-8, -5, -3, 0, 2, 4, 6, 8]
        let moved = tempo + tempo * steps[Int((pick >> 17) % UInt64(steps.count))] / 100
        let bounded = range.map { min($0.upperBound, max($0.lowerBound, moved)) } ?? moved
        return min(240, max(40, bounded))
    }

    /// The builder's groove a description names ("lo-fi": hip-hop), or nil.
    static func groove(in text: String) -> SketchStyle? {
        // 84: a whole word the description doesn't refuse ("not house, jazz with piano", "a warehouse", "my old house" ask for no house).
        let words = RulesBackingComposer.positiveGenreWords(text)
        return grooves.first { entry in entry.words.contains { RulesBackingComposer.includes(words, key: $0) } }?.style
    }

    /// 84 · A groove asked for by that name («Чистый грув», "pure groove, 95 BPM") with no style, instrument or chords beside it: drums and bass.
    public static func asksOnlyGroove(_ text: String) -> Bool {
        guard StyleBand.namesGroove(text), StyleBand.exact(RulesBackingComposer.positiveGenreWords(text)) == nil,
              RulesBackingComposer.styleGenre(text) == nil, groove(in: text) == nil else { return false }
        return !InstrumentRequest.readings(InstrumentRequest.words(text)).contains { !$0.negated && !$0.entry.isKit && $0.entry.family != .bass } && WrittenChords.lines(text, root: 0, minor: false).isEmpty
    }

    /// 84 · The composer's genre of a style the builder has no groove of its own for (reggae, funk, trap, drum and bass, techno, rock…).
    static func composerGenre(_ text: String) -> BeatPreset.Genre? {
        let words = RulesBackingComposer.positiveGenreWords(text)
        let genre = StyleBand.exactGenre(words) ?? RulesBackingComposer.styleGenre(text) ?? (asksOnlyGroove(text) ? .funk : nil)
        return genre == .acoustic && StyleBand.exact(words).map({ $0.band.id == "country" || $0.band.id == "folk" }) != true ? nil : genre
    }
    static let grooves: [(style: SketchStyle, words: [String])] = [(.hipHop,["chillhop","chill-hop","чиллхоп","чилл-хоп","hip-hop","hip hop","хип-хоп","хип хоп","хипхоп","lo-fi","lofi","лофай","лоу-фай","boom bap","boom-bap","бум-бэп","west coast","west-coast","g-funk","вест-кост","джи-фанк","рэпкор","рэп-кор","rapcore","rap-core","рэп-рок","rap rock","rap-rock","ню-метал","nu metal","nu-metal"]),(.jazz,["jazz","джаз","swing","свинг"]),(.house,["house","хаус","four on the floor","прямая бочка"])]

    public mutating func usePreset(_ style: SketchStyle) {
        self.style = style
        switch style {
        case .house: tempo = 124; root = 9; minor = true
        case .hipHop: tempo = 84; root = 2; minor = true
        case .jazz: tempo = 106; root = 0; minor = false
        }
        chordText = suggestedChords
    }

    /// 65: one of the style's own progressions (`StyleHarmony`), picked by the variation number, so
    /// "New variation" offers new chords; before, every house brief suggested the same four.
    public var suggestedChords: String { suggestedChords(pick: UInt64(seed)) }

    func suggestedChords(style: SketchStyle? = nil, pick: UInt64) -> String {
        let style = style ?? self.style
        let count = UInt64(StyleHarmony.sketchCount(style, minor: minor))
        return StyleHarmony.sketchBars(style, minor: minor, pick: Int(pick % count))
            .map { Chord(root: (root + $0.0) % 12, quality: $0.1).symbol }.joined(separator: " ")
    }

    public func makeProject(name:String, sourcePrompt: String = "") throws -> Project {
        guard (40...240).contains(tempo) else { throw TrackBriefError.invalidTempo }
        if let songForm {
            guard (0..<12).contains(root) else { throw SketchError.invalidPlan }
            let recipe = try ArrangementRecipe(brief: self, prompt: sourcePrompt)
            var project = songForm.arrangement == .groove
                ? try GrooveArrangement.make(form: songForm, brief: self, name: name, prompt: sourcePrompt)
                : try ExpressiveArrangement.make(form: songForm, brief: self, name: name)
            project.arrangementRecipe = recipe
            return project
        }
        let tokens = try AssistantEngine.chordTokens(chordText)
        guard tokens.count <= bars else { throw TrackBriefError.tooManyChords }
        var chords = try tokens.map { symbol -> Chord in
            do { return try Chord.parse(symbol) }
            catch { throw TrackBriefError.invalidChord(symbol) }
        }
        // 66: the profile's harmonic rhythm: a chord a bar becomes two (slow) or four (still) when
        // the cycle has room and does not already hold its chords.
        if let per = styleProfile?.barsPerChord, per > 1, chords.count * per <= bars,
           !zip(chords, chords.dropFirst()).contains(where: { $0.symbol == $1.symbol }) {
            chords = chords.flatMap { Array(repeating: $0, count: per) }
        }
        let plan = SketchPlan(style:style,bpm:Double(tempo),root:root,minor:minor,bars:bars,seed:seed)
        try plan.validate()
        let project = try ProjectTemplates.make(name:name,bpm:plan.bpm,root:root,minor:minor,bars:bars,template:.empty)
        let progression = SketchComposer.chordSequence(plan, cycle: chords, register: project.bassOctave)
        return try GrooveArrangement.make(from: project, chords: progression, brief: self, prompt: sourcePrompt)
    }

    private static let introPattern = #"\b(?:первые|first|intro(?:\s+of)?|интро)\s*[:—-]?\s*(\d+|один|два|две|четыре|восемь|one|two|four|eight)\b(?:[-\s]+(?:bars?\b|такт[а-я]*))?"#

    /// Local form instructions override Claude's reading and work without a network.
    public func applyingForm(_ prompt: String) throws -> Self {
        try formSettings(prompt).brief
    }

    private func formSettings(_ prompt: String) throws -> (brief: Self, matched: Bool) {
        var result = self
        var matched = false
        let text = prompt.lowercased()
        if ["west coast","west-coast","g-funk","g funk","вест кост","вест-кост","джи-фанк"].contains(where:text.contains) {
            result.style = .hipHop
            result.hipHopFeel = .westCoast
            matched = true
        } else if ["boom bap","boom-bap","бум-бэп","бум бэп"].contains(where:text.contains) {
            result.style = .hipHop
            result.hipHopFeel = .boomBap
            matched = true
        }
        if ["замени только ударные","измени только ударные","замени только барабаны","vary only the drums","change only the drums","new drum variation"].contains(where:text.contains) {
            result.drumVariation &+= 1
            matched = true
        }
        if ["замени только бас","измени только бас","vary only the bass","change only the bass","new bass variation"].contains(where:text.contains) {
            result.bassVariation &+= 1
            matched = true
        }
        if SongFormBrief.straightKeysRequested(in: text) {
            result.laidBackKeys = false
            matched = true
        } else if text.range(of: #"(?:опаздывающ[а-я]*|запаздывающ[а-я]*)\s+(?:пианино|клавиши)|(?:laid[ -]back|late)\s+(?:piano|keys)|(?:piano|keys)\s+behind the beat"#, options: .regularExpression) != nil {
            result.laidBackKeys = true
            matched = true
        }
        let regex = try NSRegularExpression(pattern: Self.introPattern)
        if let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            let words = ["один":1,"one":1,"два":2,"две":2,"two":2,"четыре":4,"four":4,"восемь":8,"eight":8]
            let token = String(text[range])
            if text.contains("интро") || text.contains("intro") ||
                ((text.contains("бас") || text.contains("bass")) && ["барабан","ударн","бит","drum","beat"].contains(where:text.contains)) {
                guard let count = Int(token) ?? words[token], count >= 0, count < bars else { throw TrackBriefError.invalidIntro }
                result.introBars = count
                matched = true
            }
        }
        if ["без вступления","без интро","no intro"].contains(where:text.contains) { result.introBars = 0; matched = true }
        if ["полтакта","половину такта","half a bar","half-bar","half bar"].contains(where:text.contains),
           ["тишин","пауза","паузу","break","silence","rest","silent"].contains(where:text.contains) {
            result.endBreak = true
            matched = true
        }
        if ["без паузы","no break","no rest"].contains(where:text.contains) { result.endBreak = false; matched = true }
        return (result, matched)
    }

    /// Only route requests for new music here. Project edits keep their normal review and Undo.
    /// `seed`: the variation a new idea starts on (67: the app draws one, so typing the same idea twice
    /// does not open on the same key and tempo).
    public static func offlineCreationRequest(_ prompt: String, seed: UInt32 = 1) throws -> Self? {
        var base = Self(); base.seed = seed
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if SongFormBrief.recognizes(prompt) { return try base.suggesting(prompt) }
        guard text.count <= 2000,
              text.range(of: #"^(?:create|make|generate|compose|создай|сделай|сгенерируй|сочини)\s+"#, options: .regularExpression) != nil,
              text.range(of: #"^\S+\s+(?:(?:a|an|the|new|новый|новую)\s+)*(?:song form|section|chorus|verse|bridge|intro|track named|форму|секци[яию]|припев|куплет|бридж|вступление)\b"#, options: .regularExpression) == nil,
              text.range(of: #"\b(?:beat|groove|song|track|instrumental|hip[ -]?hop|jazz|house|boom[ -]bap|бит|грув|трек|инструментал|хип[ -]?хоп|джаз|хаус|бум[ -]бэп)\b"#, options: .regularExpression) != nil
        else { return nil }
        do {
            // 84: "a reggae song in G" was a house sketch in G, because the key was all this reader knew of it. The composer knows the style.
            let read = try base.reading(prompt)
            guard !read.keyOnly, read.styled || (RulesBackingComposer.styleGenre(prompt) == nil && StyleBand.exact(RulesBackingComposer.positiveGenreWords(prompt)) == nil) else { return nil }
            return read.brief
        } catch TrackBriefError.unknownIdea { return nil }
    }

    /// A local starting point for common RU/EN descriptions, on this iPhone and without a network
    /// (also `TrackBriefTask`'s offline plan).
    public func suggesting(_ prompt:String) throws -> Self { try reading(prompt).brief }

    /// 84 · `keyOnly`: the key, or a pace, is all that was understood of the words; "in D minor" is a good answer to the builder's own field and no new song.
    /// `styled`: the words name a style the builder has a groove or an arrangement for.
    private func reading(_ prompt: String) throws -> (brief: Self, keyOnly: Bool, styled: Bool) {
        // 84: "C4-E4-G4 / D4-F#4-A4" and «до мажор, ре мажор» are chords.
        let prompt = WrittenChords.named(prompt), text = prompt.lowercased()
        if SongFormBrief.recognizes(prompt) { return (try SongFormBrief.parse(prompt, base: self), false, true) }
        var result = self, matched = false
        result.songForm = nil
        func group(_ expression:String, in input:String) -> String? {
            guard let regex = try? NSRegularExpression(pattern:expression,options:.caseInsensitive),
                  let match = regex.firstMatch(in:input,range:NSRange(input.startIndex...,in:input)),
                  let range = Range(match.range(at:1),in:input) else { return nil }
            return String(input[range])
        }
        var styled = false
        if let style = Self.groove(in: prompt) { result.usePreset(style); matched = true; styled = true }
        // 66: how the description wants the style played; a sub-family no groove word names
        // ("modern British jazz") plays its groove (London jazz: the jazz style, straight drums).
        result.styleProfile = MusicStyleProfile.resolve(words: prompt)
        if !styled, let groove = result.styleProfile?.sketchStyle { result.usePreset(groove); matched = true; styled = true }
        let grooved = styled
        // 84: a bare style the composer knows ("reggae", «фанк», "drum and bass") plays: its drums and its band are read from the words, its tempo
        // and chords are its own.
        let genre = styled ? nil : Self.composerGenre(prompt), family = genre.map { StyleHarmony.family(for: prompt) ?? StyleHarmony.family(for: $0) }
        if let genre { result.usePreset(QuickTrack.style(for: genre)); matched = true; styled = true }
        // 67: "a light beat" with no groove word plays the hip-hop groove (downtempo), not "try describing a rhythm".
        if !styled, text.range(of: #"(?:^|[^а-яё])бит(?:а|ом|ы|ов|ик)?(?:$|[^а-яё])|\bbeats?\b"#, options: .regularExpression) != nil,
           text.range(of: #"без\s+бит|no\s+beat"#, options: .regularExpression) == nil {
            result.usePreset(.hipHop); matched = true; styled = true
        }
        var keyed = false
        // 65: quiet, ambient and meditative words are calm («тихий эмбиент»), not the 120 BPM default.
        let moods: [(words:[String],tempo:Int,minor:Bool)] = [
            (["ночн","night","тёмн","темн","dark","мрачн"],96,true),
            (["спокойн","мягк","chill","calm","relaxed","dreamy","мечтат","тихий","тихая","тихое","тихую","quiet","ambient","эмбиент","медитат","meditat","чилл","чилаут","космич","space","downtempo","даунтемп","lounge","лаунж"],82,true),
            (["бодр","энергич","энергичн","energetic","upbeat","bright","светл"],128,false)]
        var moody = false
        if let mood = moods.first(where: { $0.words.contains(where:text.contains) }) {
            moody = true
            result.minor = mood.minor; result.tempo = mood.tempo; result.chordText = ""; matched = true
        }
        var tempoGiven = false, paced = false
        if let token = group(#"(?<![\d.,])(\d+)(?:[.,]\d+)?\s*"# + MusicStyleProfile.perMinute,in:text) ?? group(MusicStyleProfile.minuteFirst,in:text) ?? group(#"(?:темп|tempo|bpm|бпм)\s*[:=]?\s*(\d+)"#,in:text) {
            guard let value=Int(token),(40...240).contains(value) else { throw TrackBriefError.invalidTempo }
            result.tempo=value; matched=true; tempoGiven = true
        } else if let value = MusicStyleProfile.spelledTempo(prompt), (40...240).contains(value) {
            // 84: "rock at 100", «темп около 90».
            result.tempo = value; matched = true; tempoGiven = true
        } else if !styled || genre != nil, let choice = StyleTempo.choice(prompt, profile: result.styleProfile, variation: Int((result.seed &- 1) % 8)) {
            // A tempo alone ("a waltz", "a slow song") is no idea this reader has a sketch for.
            result.tempo = choice.tempo; paced = true; tempoGiven = true
            if genre != nil { matched = true }
        } else if let range = result.styleProfile?.tempoRange, !range.contains(result.tempo) {
            // 66: the style's tempo range (London jazz 84–118 BPM).
            result.tempo = min(range.upperBound, max(range.lowerBound, result.tempo)); matched = true
        }
        // 84: «по 2 такта на аккорд» is no length of two bars.
        let perChord = SongFormBrief.matches(SongFormBrief.perChordPattern, text).first.flatMap { $0.range.length > 0 ? $0 : nil }
        let eachBars = perChord.map { SongFormBrief.value($0, in: text as NSString).isEmpty ? 1 : (try? SongFormBrief.duration($0, in: text)) ?? 1 } ?? 1
        let lengthText = text.replacingOccurrences(of: Self.introPattern, with: "", options: .regularExpression).replacingOccurrences(of: SongFormBrief.perChordPattern, with: "", options: .regularExpression)
        if let token = group(#"(\d+)[\s-]*(?:bars?\b|такт)"#,in:lengthText) {
            guard let value=Int(token),[4,8,16].contains(value) else { throw TrackBriefError.invalidLength }
            result.bars=value; matched=true
        }
        // 65: a key word in any case: «в до миноре» is C minor. 84: a mode without a note ("in minor", "in a minor key") leaves the note to the
        // chords the words write, and a kind of chord ("with major sevenths") is no mode.
        let named = NamedKey.first(in: prompt), noted = named != nil
        if let named { result.root = named.root }
        if let minor = named?.minor ?? ChordKeyFinder.mode(in: prompt) { result.minor = minor; result.chordText = ""; keyed = true }
        // 67 · Andrey on build 65: every rapcore, chillout or lo-fi draft opened in the same key at the same
        // tempo (the style's preset: C, Cm, Dm), so the old intro was recognisable by the third second.
        // With no key, tempo or chords in the words, they follow the description and the variation number;
        // the chords below are all written in the new key.
        let labelled = group(#"(?:аккорды|chords)\s*[:=]\s*([^;\n.!?]+)"#, in: prompt) != nil
        // 84: "bossa nova, Am7 D7 Gmaj7" writes them without the word.
        let written = labelled ? nil : WrittenChords.lines(prompt, root: result.root, minor: result.minor).first.flatMap { $0.steps.count <= 16 ? $0 : nil }
        let writesChords = labelled || written != nil
        // Only for a new idea (a style or a mood): "add a sax" keeps the key the musician picked.
        if styled || moody, !writesChords, styled || result.chordText.isEmpty {
            let pick = StyleHarmony.seed(prompt) &+ UInt64(result.seed) &* 0x9E37_79B9
            if !keyed { result.root = Self.variedRoot(pick, minor: result.minor) }
            if !tempoGiven { result.tempo = Self.variedTempo(result.tempo, pick: pick, range: result.styleProfile?.tempoRange) }
        }
        var harmonyStyle: SketchStyle? = styled && !result.chordText.isEmpty ? result.style : nil
        if result.style == .hipHop && ["jazz","jazzy","джаз"].contains(where: text.contains) {
            // Use a jazz turnaround in the requested key over the hip-hop beat.
            var harmony = result
            harmony.style = .jazz
            result.chordText = harmony.suggestedChords
            harmonyStyle = .jazz
        }
        // 65: the style's suggested chords are picked by the description's words, so two different
        // requests in one style don't open on the same four chords (written chords, a key or a mood
        // still clear or replace them below and above).
        if let family {
            result.chordText = MusicStyleProfile.sketchChords(family: family, root: result.root, minor: result.minor, pick: StyleHarmony.seed(prompt) &+ UInt64(result.seed))
        } else if let harmonyStyle { result.chordText = result.suggestedChords(style: harmonyStyle, pick: StyleHarmony.seed(prompt) &+ UInt64(result.seed)) }
        // 66: a sub-family with its own harmony plays its vamps (London jazz: modal minor ninths, no
        // ii–V–I), in its usual mode unless the words spell a key or a mode.
        if let profile = result.styleProfile, let family = profile.harmonyFamily {
            if !keyed, let minor = profile.prefersMinor { result.minor = minor }
            result.chordText = MusicStyleProfile.sketchChords(family: family, root: result.root, minor: result.minor,
                                                              pick: StyleHarmony.seed(prompt) &+ UInt64(result.seed))
            matched = true
        }
        if let progression=group(#"(?:аккорды|chords)\s*[:=]\s*([^;\n.!?]+)"#,in:prompt) {
            let list = progression.replacingOccurrences(of: SongFormBrief.perChordPattern, with: "", options: [.regularExpression, .caseInsensitive])
            var symbols=try AssistantEngine.chordTokens(list)
            // 84: "chords: Am F C G, piano" ends where the words go on.
            if let end = symbols.indices.dropFirst().first(where: { (try? Chord.parse(symbols[$0])) == nil && symbols[$0].first.map { $0.isLowercase || $0 > "z" } == true }) { symbols = Array(symbols[..<end]) }
            for symbol in symbols where (try? Chord.parse(symbol)) == nil { throw TrackBriefError.invalidChord(symbol) }
            result.chordText = list.contains(where: { !$0.isWhitespace }) ? symbols.joined(separator: " ") : list; matched = true
            // 84: «по 2 такта на аккорд»: one chord a bar, so each is written twice.
            if eachBars > 1, let bars = [4, 8, 16].first(where: { $0 >= symbols.count * eachBars }) {
                symbols = symbols.flatMap { Array(repeating: $0, count: eachBars) }
                result.bars = max(result.bars, bars); result.chordText = symbols.joined(separator: " ")
            }
            guard symbols.count<=result.bars else { throw TrackBriefError.tooManyChords }
            // 84: chords without a key are in the key they spell, not in the style's own; in the mode the words name, if they do.
            if !noted, let key = ChordKeyFinder.key(ofSymbols: symbols, mode: ChordKeyFinder.mode(in: text)) { result.root = key.root; result.minor = key.minor }
        }
        if let written {
            var symbols = written.steps.flatMap { Array(repeating: $0.chord.symbol, count: max(1, $0.beats / 4)) }
            if symbols.count > 16 { symbols = written.steps.map(\.chord.symbol) }
            if symbols.count > result.bars, let bars = [4, 8, 16].first(where: { $0 >= symbols.count }) { result.bars = bars }
            result.chordText = symbols.joined(separator: " "); matched = true
            if !noted, let key = ChordKeyFinder.key(ofSymbols: symbols, mode: written.minor ?? ChordKeyFinder.mode(in: text)) { result.root = key.root; result.minor = key.minor }
        }
        if result.readInstruments(prompt, styled: styled) { matched = true }
        if result.introBars >= result.bars { result.introBars = 0 }
        let arranged = try result.formSettings(prompt)
        guard matched || arranged.matched || keyed || paced else { throw TrackBriefError.unknownIdea }
        return (arranged.brief, !matched && !arranged.matched, grooved || arranged.matched)
    }
}

/// Editable musical starting points for the existing three rhythm engines.
public struct GroovePreset: Identifiable, Sendable {
    public let name:String
    public let recipe:TrackBrief
    public var id:String { name }
    private init(_ name:String,_ style:SketchStyle,_ bpm:Int,_ root:Int,_ minor:Bool,_ length:Int,_ seed:UInt32,_ chords:String) {
        self.name=name
        var brief=TrackBrief()
        brief.style=style; brief.tempo=bpm; brief.root=root; brief.minor=minor
        brief.bars=length; brief.seed=seed; brief.chordText=chords
        recipe=brief
    }
    public static let library:[GroovePreset]=[
        .init("Classic house",.house,124,9,true,8,1,"Am F Dm E7"),
        .init("Deep afterhours",.house,116,2,true,16,17,"Dm9 Gm7 Bbmaj7 A7"),
        .init("Sunrise piano",.house,122,5,false,8,63,"Fmaj7 Am7 Bb C"),
        .init("Warehouse drive",.house,132,5,true,8,104,"Fm Db Eb Cm"),
        .init("Disco lift",.house,120,4,true,4,38,"Em7 A7 Dmaj7 B7"),
        .init("Coastal chords",.house,112,7,false,16,29,"Gmaj7 Em7 Am7 D9"),
        .init("Classic hip-hop",.hipHop,84,2,true,8,1,"Dm Bb Gm A7"),
        .init("Dusty boom bap",.hipHop,92,5,true,8,73,"Fm7 Bbm7 Dbmaj7 C7"),
        .init("Rain on tape",.hipHop,72,9,true,8,91,"Am9 Dm7 G7 Cmaj7"),
        .init("Half-time pulse",.hipHop,70,3,true,4,55,"Ebm B Gb Db"),
        .init("Soul loop",.hipHop,88,10,false,8,8,"Bbmaj7 Gm7 Cm7 F7"),
        .init("Late train",.hipHop,97,11,true,16,84,"Bm7 Em9 Gmaj7 F#7"),
        .init("Classic swing",.jazz,106,0,false,8,1,"Dm7 G7 Cmaj7 Am7"),
        .init("Blue hour",.jazz,78,2,true,8,62,"Em7b5 A7 Dm9 Dm7"),
        .init("Bebop turnaround",.jazz,166,5,false,8,31,"Fmaj7 D7 Gm7 C7"),
        .init("Midnight quartet",.jazz,98,7,true,8,45,"Gm9 Cm7 Am7b5 D7"),
        .init("Modal walk",.jazz,118,2,true,16,99,"Dm7 Dm9 Ebm7 Dm7"),
        .init("Sunday trio",.jazz,134,3,false,16,27,"Ebmaj7 Cm7 Fm7 Bb9")
    ]
}
