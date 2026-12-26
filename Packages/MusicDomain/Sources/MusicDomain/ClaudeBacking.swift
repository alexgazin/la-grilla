import Foundation

/// 56 · What the musician asks the AI composer for. Claude answers with a `BackingPlan`
/// built from the same templates the tables offer, so everything it makes can be changed
/// by hand afterwards.
public struct BackingBrief: Equatable, Sendable {
    /// How the plan treats the song's parts.
    public enum Form: String, CaseIterable, Sendable {
        /// The same parts and bars; the plan fills them.
        case keep
        /// The song's parts stay as they are; the plan adds parts after them.
        case append
        /// The plan decides the form (up to 8 parts); the music is rewritten.
        case free
    }
    /// Genre or style in any words ("lo-fi", "handpan ambient", "реггетон").
    public var style: String
    /// Mood, story or extra wishes, in any language.
    public var mood: String
    /// 84: both as one text. A line ends the first: "lofi, no vocals" and "piano and cello" refused the piano and the cello.
    public var words: String { style + (style.isEmpty || mood.isEmpty ? " " : "\n") + mood }
    /// Keep the song's key and tempo (otherwise Claude may choose them). 84: two choices; a song tuned to a handpan keeps its key while the
    /// tempo stays free.
    public var keepKeyAndTempo: Bool {
        get { keepsKey && keepsTempo }
        set { keepsKey = newValue; keepsTempo = newValue }
    }
    public var keepsKey: Bool
    public var keepsTempo: Bool
    public var form: Form
    /// Parts whose chords stay exactly as written (by default, every part that has chords).
    public var lockedSections: Set<UUID>
    /// Asks for a different answer to the same request ("Try again").
    public var variation: Int
    /// The musician's usual choices (style memory), when they allowed sending it.
    public var styleSummary: String?
    /// 65: a new form may get the style's lead or counter-line on a new melody track (`StyleBand`);
    /// false where the caller writes the melody and its instrument (the whole song's guide).
    public var addsLead = true
    /// 74: chords, a beat and a quiet background only: no lead, melody, solo or riff on top, whatever Claude's plan writes.
    /// Set by the musician (a switch) or read from the words ("no melody", "chords only", «только аккорды»).
    public var accompanimentOnly = false
    /// 65: the last songs for a similar request (`StyleMemoryProfile.recent(similarTo:)`); a new
    /// form differs from them (`StyleForms`).
    public var recent: [GenerationFingerprint] = []
    /// 67: the packs installed on this iPhone. A pack-only instrument Claude picks from another
    /// pack plays a recorded stand-in (`InstrumentCatalog.Entries.standIn`), not its synth fallback.
    public var installedPacks: Set<String> = []
    public init(style: String = "", mood: String = "", keepKeyAndTempo: Bool = true, form: Form = .keep, lockedSections: Set<UUID> = [], variation: Int = 0, styleSummary: String? = nil) {
        self.style = style; self.mood = mood; keepsKey = keepKeyAndTempo; keepsTempo = keepKeyAndTempo; self.form = form; self.lockedSections = lockedSections; self.variation = variation; self.styleSummary = styleSummary
    }
    /// Locks every part that already has chords.
    public static func lockingWrittenChords(_ project: Project) -> Set<UUID> {
        Set(project.sections.filter { !BackingEditor.chordSlots(project, sectionID: $0.id).isEmpty }.map(\.id))
    }
}

/// Claude's answer: a compact plan the app's engines play.
public struct BackingPlan: Codable, Equatable, Sendable {
    public struct Key: Codable, Equatable, Sendable { public var root: String; public var mode: String }
    public struct ChordStep: Codable, Equatable, Sendable { public var symbol: String; public var beats: Int }
    public struct Part: Codable, Equatable, Sendable {
        public var name: String
        public var bars: Int
        public var chords: [ChordStep]
        public var rhythm: String
        public var bass: String
        public var texture: String
        public var energy: String
        /// 58: none|light|natural|loose. Required in the schema; optional here so plans written
        /// before 58 (fixtures, the offline composer) still read.
        public var feel: String?
        /// 58: tight|normal|lazy, used only with the strum texture.
        public var strumHand: String?
        /// 74: the chord instrument this part plays when it differs from the song's (a catalog id); "" or nil = the
        /// song's. Required in the schema; optional here so plans written before 74 still read.
        public var instrument: String? = nil
    }
    /// 59: catalog ids Claude picked for the song's roles ("strings-section", "brush-kit"…). Plain
    /// strings, repaired through `InstrumentCatalog.search` within the family; unknown ones are
    /// dropped and noted. Optional so plans written before 59 still read.
    public struct Instruments: Codable, Equatable, Sendable {
        public var chords: String?
        public var bass: String?
        public var melody: String?
        public var drums: String?
        public init(chords: String? = nil, bass: String? = nil, melody: String? = nil, drums: String? = nil) {
            self.chords = chords; self.bass = bass; self.melody = melody; self.drums = drums
        }
    }
    public var title: String
    public var tempo: Int
    public var key: Key
    public var sections: [Part]
    public var explanation: String
    public var instruments: Instruments? = nil
    /// 66 · How the style is played (`StyleProfilePlan`: sub-family, feel, kit, space, density,
    /// harmonic rhythm, substitutions, techniques). Required in the schema; optional here so plans
    /// written before 66 still read.
    public var styleProfile: StyleProfilePlan? = nil
    /// 67 · The song's own riff or hook, written note for note (`HookPlan`). Optional so plans
    /// written before 67 (fixtures, the offline composer) still read.
    public var hook: HookPlan? = nil
    /// 67 · The parts' own melody and bass lines (`HookPlan`, up to 8 bars since 68) and drum fills
    /// (`FillPlan`), written note for note. Optional for older plans.
    public var lines: [HookPlan]? = nil
    public var fills: [FillPlan]? = nil
}

public enum ClaudeBacking {
    static let roots = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    public static let maxParts = 8, maxBars = 64

    /// The backing task's own instructions (the catalogs are in `ClaudePrimer`).
    public static let instructions = """
    TASK: ARRANGE A BACKING
    Write a plan for the song's backing: parts (name, bars), chords with beats, and for each part a rhythm id, a bass \
    style, a texture and an energy, from the lists in the primer.
    - Chords: the beats of a part should add up to bars × 4; a shorter list repeats to fill the part.
    - rhythm: a ready drum beat id, or none for no drums. The song keeps its own tempo.
    - Respect the key, tempo, parts and chords the musician keeps: copy kept chords exactly.
    - Harmony as in HARMONY: the style's own progressions, a different one for verse, chorus and bridge. Stay \
    mostly in the key or scale; borrowed chords are fine when they serve the mood.
    - Variety (every backing is new): unless the musician names or keeps a key, choose one that suits the style and \
    the instruments, not C major or A minor by habit; open on an idea of the song's own (a riff, a drum pickup, a held \
    pad, a bass figure, a break), not the style's usual first chords; avoid the most worn four-chord loops unless \
    the style is built on one.
    - hook: write the song's own idea note for note, a bass riff (track bass) or a lead hook (track lead) of 1 or 2 \
    bars that people would hum: notes of the key that fit the chords of the parts it plays in (or ride over every \
    chord of a loop), a rhythm of its own with rests and syncopation, 4 to 16 notes, in the style's register (bass \
    E1–G3, lead G3–C6). parts: where it plays, usually the intro and the choruses (it opens the song). none only \
    when the musician wants no riff or the style has no lines (a pad drone). A refusal of melody, lead or solo, or chords only, means hook none, lines [] and no melody instrument.
    - lines: the song's other written lines, note for note like the hook, 1 to 8 bars each, at most 6: a melody \
    for the verse and another for the chorus (track lead) and a bass line of the style for the verse and the chorus \
    (track bass) where a backing style would only hold roots. Write a lead as a singer or a soloist phrases it, \
    over 8 bars (4 in a short part): a motif (bars 1–2), its answer (3–4), the motif again changed in pitch or \
    rhythm (5–6) and a cadence that comes home on a long note (7–8); mostly steps with a few leaps that resolve, \
    long notes on strong beats, rests to breathe, one high point near the end. Never the same bar four times, \
    never even runs of eighths like a game tune. Each fits the chords of the parts it names; the chorus \
    line differs from the verse line in rhythm and range. A line given for a part replaces the hook there. [] when \
    the musician keeps the song's lines or the style plays no lines.
    - fills: drum fills the drummer of this style would play into the next part, at most 4, mostly at the end of the \
    part before a chorus or a bridge: lanes of 8 steps (half a bar) or 16 steps (a bar) of 16ths, e.g. \
    "snare:....x.x.XxXx2222" with "tomHigh:", "tomMid:", "tomLow:", "kick:", "crash:" lanes; varied from song to \
    song (toms, snare rolls, a kick-snare unison, a stop with a pickup). [] for parts without drums.
    - Give the song a shape: intros and outros calm, choruses denser than verses, a bridge contrasts.
    - Choose one rhythm family for the song; parts may switch beats within the style. A named artist or song means its \
    drums too, also when the musician lists only melodic instruments: none in every part only for music without a beat.
    - Prefer textures and basses that suit the style (handpan or ambient: handpan, pad, arpeggio, ostinato; funk: \
    syncopated, offbeat; house: pulse or offbeat with octaves; ballads: broken or held with held or rootFifth).
    - feel: from the FEEL list for every part (electronic styles light or none, bands natural, lo-fi, jazz and \
    acoustic loose); strumHand matters only with the strum texture.
    - a part's instrument: "" unless the chord instrument must change between parts (an intro on one instrument, the \
    band after it); then an id from INSTRUMENTS, the instruments the musician names first.
    - instruments: ids from INSTRUMENTS for the chords, bass and melody tracks and a drumKit or percussion id for \
    drums: choose the band that plays the style (bossa nova: nylon guitar, upright bass, flute, hand percussion; \
    jazz trio: piano, upright bass, brushes; ambient: a pad or strings, a soft bass; funk: rhodes or clavinet, slap \
    bass; folk: banjo, steel guitar or kalimba, upright bass; lo-fi: rhodes, a mellow bass; rock: electric guitar, \
    bass guitar, rock kit), a different band each time: not the piano and not a guitar for every style, and not the \
    instruments of the recent songs. The instruments the musician names come first; "only piano" or "no drums" leave the others out. "" \
    keeps a track's sound (a melody "" adds no lead line); electronic styles may answer "" to keep their synths and \
    drum machines.
    - an instrument the musician names that INSTRUMENTS does not list (a kanun, a sitar, a theremin): pick the nearest id \
    and say in the explanation what is missing and what plays instead.
    - styleProfile: as in STYLE PROFILE; the parts follow it (its feel picks the rhythms, its voices the textures and basses), and a substitution's instrument goes on the replaced instrument's track.
    - explanation: one or two short sentences on the main idea.
    """

    /// The safety preamble, primer and instructions together (what the system prompt holds).
    public static var system: String { ClaudePipeline.systemText(BackingTask.self) }

    /// The plan's schema as a Sendable value.
    public static var planSchema: JSONValue {
        let chord = Schema.object(["symbol": Schema.string("Chord symbol such as Am, F#m7, Bbmaj7, Dsus4, G7, C/E"),
                                   "beats": Schema.int("Length in beats; 4 beats = 1 bar")])
        let part = Schema.object([
            "name": Schema.string(), "bars": Schema.int(), "chords": Schema.array(chord),
            "rhythm": Schema.oneOf(BeatPreset.library.map(\.id) + ["none"]),
            "bass": Schema.oneOf(BassStyle.allCases.map(\.rawValue)),
            "texture": Schema.oneOf(ChordTexture.allCases.map(\.rawValue)),
            "energy": Schema.oneOf(SectionEnergy.allCases.map(\.rawValue)),
            "feel": Schema.oneOf(FeelLevel.allCases.map(\.rawValue), description: "How freely the part is played; none is exactly on the grid"),
            "strumHand": Schema.oneOf(StrumHand.allCases.map(\.rawValue), description: "The strumming hand; only the strum texture uses it"),
            "instrument": Schema.string("An id from INSTRUMENTS for the chords of this part when it differs from the song's chord instrument, or \"\""),
        ])
        // 59: plain strings, not a 100-value enum, to keep the schema small; the app checks them
        // against the catalog and repairs or drops unknown ids.
        let instrument = "An id from INSTRUMENTS that suits the style, or \"\" to keep the track's sound"
        let instruments = Schema.object(["chords": Schema.string(instrument), "bass": Schema.string(instrument),
                                         "melody": Schema.string(instrument), "drums": Schema.string("A drumKit or percussion id from INSTRUMENTS, or \"\"")],
                                        description: "Recorded instruments for the song's tracks")
        return Schema.object([
            "title": Schema.string(), "tempo": Schema.int(),
            "key": Schema.object(["root": Schema.oneOf(roots), "mode": Schema.oneOf(["major", "minor"])]),
            "sections": Schema.array(part),
            "explanation": Schema.string("One or two sentences in the musician's language"),
            "instruments": instruments,
            "styleProfile": StyleProfilePlan.schema,
            "hook": HookPlan.schema,
            "lines": Schema.array(HookPlan.lineSchema, description: "The parts' own melody and bass lines (0 to 6)"),
            "fills": Schema.array(FillPlan.schema, description: "Drum fills at the ends of parts (0 to 4)"),
        ])
    }

    /// 67 · A key to suggest for a new song: from the request and the variation, not one the recent
    /// songs played.
    static func freshKey(_ brief: BackingBrief) -> String {
        let used = Set(brief.recent.suffix(4).map(\.key))  // 74: the form planner's window stays four; sounds read all (`Variety`)
        let minor = (StyleHarmony.family(for: brief.words)?.usualMinor) ?? true
        let seed = StyleHarmony.seed(brief.words) &+ UInt64(max(0, brief.variation)) &* 7919 &+ UInt64(min(4, brief.recent.count)) &* 104_729
        for step in 0..<12 {
            let root = roots[Int((seed &+ UInt64(step) &* 5) % 12)]
            let name = root + (minor ? " minor" : " major")
            if !used.contains(name) { return name }
        }
        return roots[Int(seed % 12)] + (minor ? " minor" : " major")
    }

    /// The musician's request with the current song, as the user turn. Lyrics, audio and the
    /// project's name are never sent.
    public static func userMessage(_ brief: BackingBrief, project: Project) -> String {
        var lines: [String] = []
        // 84: a new song is not told the last one's instruments and parts (both are the app's own).
        let last = project
        let cleared = brief.form == .free ? AppMusic.cleared(project, words: brief.words) : project
        let brief = brief.fitting(cleared), project = brief.tuned(cleared), held = brief.form == .free ? HeldTracks(project) : HeldTracks()
        let overOwnSong = brief.form == .free && last.appMusic != nil && !AppMusic.hasOwn(last) && held.isEmpty
        let key = roots[project.keyRoot] + (project.minor ? " minor" : " major")
        // 74 · Said before the wishes: nothing may hide it.
        if brief.accompanimentOnly || InstrumentRequest.asksAccompanimentOnly(brief.words) {
            lines.append("Accompaniment only: no melody, no solo, no lead, no riff. hook none, lines [], instruments.melody \"\", bass plain roots. Write the chords, a beat and a quiet background (a pad or soft texture) only.")
        }
        let style = MusicianWords.sent(brief.style), wishes = MusicianWords.sent(brief.mood)
        lines.append("Style: " + (style.isEmpty ? "your choice" : style))
        if !wishes.isEmpty { lines.append("Wishes: " + wishes) }
        lines += DrumWish.of(brief.words).lines   // 84: also what they say about single parts
        lines += OwnInstrument.lines(brief.words)   // 84: the instrument the musician plays over the song
        if brief.keepKeyAndTempo {
            lines.append("Keep the key \(key) and the tempo \(Int(project.bpm.rounded())) BPM.")
        } else if brief.form == .free {
            // 67: a new song's key was the project's placeholder, and plans kept it (every song in C). 84: one of the two may be the musician's.
            let bpm = Int(project.bpm.rounded()), fresh = "Unless the words name a key, prefer \(freshKey(brief)) or another key none of the recent songs used."
            lines.append(brief.keepsKey ? "Keep the key \(key). The song's \(bpm) BPM is a placeholder: choose the tempo the request suits."
                         : brief.keepsTempo ? "Keep the tempo \(bpm) BPM. The song's \(key) is a placeholder: choose the key the request suits. " + fresh
                         : "The song's \(key) and \(bpm) BPM are placeholders: choose the key and tempo the request suits. " + fresh)
        } else {
            let bpm = Int(project.bpm.rounded())
            lines.append(brief.keepsKey ? "Keep the key \(key). The tempo is \(bpm) BPM; you may change it."
                         : brief.keepsTempo ? "Keep the tempo \(bpm) BPM. The key is \(key); you may change it."
                         : "Current key \(key), tempo \(bpm) BPM; you may change them.")
        }
        if let scale = project.scale, let kind = ScaleCatalog.kind(scale.kind) {
            let notes = project.scaleIntervals.map { roots[($0 + project.keyRoot) % 12] }.joined(separator: " ")
            lines.append("Scale: \(roots[project.keyRoot]) \(kind.name) (\(scale.kind)); use only chords made of these notes: \(notes)\(project.instrumentPitches != nil ? " (a handpan: every note must be playable)" : "").")
        } else if let scale = project.scale, scale.kind == "custom" {
            // 76 · The player's own pan: the notes are exactly the fields they typed in.
            let notes = project.scaleIntervals.map { roots[($0 + project.keyRoot) % 12] }.joined(separator: " ")
            lines.append("Scale: the player's own handpan, ding \(roots[project.keyRoot]); use only chords made of these notes: \(notes) (every note must be playable on that pan).")
        }
        if let usual = brief.styleSummary { lines.append("Musician usually: " + usual) }
        if let now = instrumentsLine(project) { lines.append(now) }
        switch brief.form {
        case .keep: lines.append("Keep these parts in this order with these bars (answer with exactly \(project.sections.count) parts):")
        case .append: lines.append("These parts stay as they are. Answer with only NEW parts to add after them (1–\(max(1, min(maxParts, maximumSections - project.sections.count))) parts, at most \(max(1, maxBars - project.length / barTicks)) bars in total):")
        case .free: lines.append(!held.isEmpty ? held.request(project) : overOwnSong ? "Plan a form of up to \(maxParts) parts." : "Current parts (plan a new form of up to \(maxParts) parts; the music will be rewritten):")
        }
        for section in project.sections where !overOwnSong {
            let slots = BackingEditor.chordSlots(project, sectionID: section.id)
            let chords = slots.map { "\(symbol($0.chord)) \($0.beats)" }.joined(separator: ", ")
            var line = "- \(section.name): \(section.length / barTicks) bars"
            // 65: a new form is a new song, so the old chords stay out of it: sent as "chords now",
            // they pulled every new style back to the last song's loop.
            if !slots.isEmpty {
                switch brief.form {
                case .keep: line += brief.lockedSections.contains(section.id) ? "; keep chords exactly: \(chords)" : "; chords now (yours to change): \(chords)"
                case .append: line += "; chords: \(chords)"
                case .free: if held.pitched { line += "; keep chords exactly: \(chords)" }
                }
            }
            lines.append(line)
        }
        // The header already asks for a different answer; this says what should change.
        if brief.variation > 0 { lines.append("Other progressions than in the earlier answers.") }
        return lines.joined(separator: "\n")
    }

    /// A chord as an ASCII symbol Claude reads reliably.
    static func symbol(_ chord: Chord) -> String {
        chord.symbol.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
    }

    /// The request body for `ClaudeTransport`.
    public static func requestBody(_ brief: BackingBrief, project: Project, model: ClaudeModelChoice, language: String = "en") throws -> Data {
        try ClaudePipeline.body(BackingTask.self, input: BackingTask.Input(brief: brief, project: project, language: language), model: model)
    }

    /// Reads Claude's answer. Throws when it is not a usable plan.
    public static func plan(from response: Data) throws -> (plan: BackingPlan, usage: ClaudeUsage) {
        let (json, usage) = try ClaudeComposerResponse.parse(response)
        do { return (try JSONDecoder().decode(BackingPlan.self, from: json), usage) }
        catch { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("unexpected answer format", comment: "AI composer")) }
    }

    // MARK: Applying

    /// What changed, for the preview list.
    public struct Change: Equatable, Sendable {
        public var sectionID: UUID
        public var part: String
        public var chords: String
        public var rhythm: String
        public var bass: BassStyle
        public var texture: ChordTexture
        public var energy: SectionEnergy
        public var keptChords: Bool
        /// 58: how the part plays (resolved: its own feel, else the song's).
        public var feel: FeelLevel = .none
        /// 58: the strumming hand, only for the strum texture.
        public var strumHand: StrumHand? = nil

        /// "Loose, lazy strum", "Natural" (English; `localizedFeel` for the app).
        public var feelLine: String {
            [feel.title, strumHand.map { "\($0.rawValue) strum" }].compactMap { $0 }.joined(separator: ", ")
        }
        /// The feel for a preview row in the app's language: «Свободно, бой лениво».
        public var localizedFeel: String {
            let title = NSLocalizedString(feel.titleKey, comment: "Feel")
            guard let hand = strumHand else { return title }
            return title + ", " + NSLocalizedString("\(hand.rawValue) strum", comment: "Strum hand")
        }
    }

    /// 59 · An instrument the plan put on a track ("Chords → String ensemble"), for the preview.
    public struct InstrumentChange: Equatable, Sendable {
        public var trackID: UUID
        public var role: TrackRole
        /// The catalog id the track plays now.
        public var id: String
        /// What Claude asked for when it had to be repaired ("celesta"); nil when it named the id.
        public var asked: String?
    }

    public struct Result: Sendable {
        public var project: Project
        public var changes: [Change]
        /// Every correction made to the answer, for the preview (English; the app localizes).
        public var repairs: [String]
        /// 59: the instruments the plan chose, one per track.
        public var instruments: [InstrumentChange] = []
        /// 68: tracks that play a recorded stand-in until the chosen instrument's pack is installed
        /// (the app downloads it and then puts the chosen instrument back, `PackUpgrade.apply`).
        public var upgrades: [PackUpgrade] = []
        /// 84: the song's own tracks whose faders its automatic levels leave where they are (`AutoLevels`).
        public var held: Set<UUID> = []
    }

    /// 84 · An answer without a beat for words that bring one when the app writes the song itself: world music and a dance get it ("Arabic music",
    /// «танец живота»); a ballad, a backing for a handpan, an ambient or a film piece and words that name no style may do without, and a note says so.
    static func withStyleBeat(_ parts: [BackingPlan.Part], brief: BackingBrief, project: Project, repairs: inout [String]) -> [BackingPlan.Part] {
        let words = brief.words, band = StyleBand.band(for: words)
        guard parts.count > 1, parts.allSatisfy({ $0.rhythm == "none" || $0.rhythm.isEmpty }), !words.allSatisfy(\.isWhitespace) else { return parts }
        let rules = RulesBackingComposer.plan(brief, project: project).sections.filter { $0.rhythm != "none" && !$0.rhythm.isEmpty }
        guard !rules.isEmpty else { return parts }
        let still = RulesBackingComposer.styleGenre(words) == .acoustic || band.map { ["acoustic", "ambient", "cinematic", "classical"].contains($0.id) || $0.id.hasSuffix("ballad") } ?? true
        guard !still || InstrumentRequest.namesDance(words) else {
            repairs.append(NSLocalizedString("The answer has no beat, so there are no drums; write “with drums” to get them.", comment: "AI repair"))
            return parts
        }
        var parts = parts
        for index in parts.indices where index > 0 && (index < parts.count - 1 || parts.count == 2) {
            let chorus = RulesBackingComposer.role(of: parts[index].name) == .chorus
            parts[index].rhythm = (rules.first { (RulesBackingComposer.role(of: $0.name) == .chorus) == chorus } ?? rules[0]).rhythm
        }
        repairs.append(NSLocalizedString("The answer had no beat, so the parts after the intro got one that suits the request.", comment: "AI repair"))
        return parts
    }

    /// 77 · The latest second at which the first beat may come in, when the song has one.
    static let beatByLatestSeconds = 20.0

    /// Shortens a drumless opening part so the beat can come in within `beatByLatestSeconds` (whole pairs of bars, at least 2).
    /// Only the first part is cut, and only when the song has a beat later; a beat from the first bar, no beat at all, or a
    /// later quiet part (an outro) is the plan's own and stays. 84: a second calm part held the beat back as well ("Intro 8, Verse 8": the
    /// first hit after 38 seconds), so the part that would pass the limit gets the beat it leads to; not in a `still` style.
    static func capSilentOpening(_ parts: [BackingPlan.Part], bpm: Double, still: Bool = false, repairs: inout [String]) -> [BackingPlan.Part] {
        func silent(_ part: BackingPlan.Part) -> Bool { part.rhythm == "none" || part.rhythm.isEmpty }
        guard let first = parts.first, silent(first), let entrance = parts.first(where: { !silent($0) }) else { return parts }
        let barSeconds = 240.0 / max(40, bpm)
        var parts = parts
        if Double(first.bars) * barSeconds > beatByLatestSeconds {
            let bars = min(first.bars, max(2, Int((beatByLatestSeconds / barSeconds).rounded(.down)) / 2 * 2))
            if bars < first.bars {
                repairs.append(String(format: NSLocalizedString("%@ was shortened to %d bars so the beat starts within 20 seconds.", comment: "AI repair"), first.name, bars))
                parts[0].bars = bars
            }
        }
        guard !still else { return parts }
        var seconds = 0.0
        for index in parts.indices {
            guard silent(parts[index]) else { break }
            seconds += Double(parts[index].bars) * barSeconds
            guard index > 0, seconds > beatByLatestSeconds else { continue }
            parts[index].rhythm = entrance.rhythm
            repairs.append(String(format: NSLocalizedString("%@ has the beat too, so it starts within 20 seconds.", comment: "AI repair"), parts[index].name))
            break
        }
        return parts
    }

    /// The song with the plan applied. Chords the musician keeps are never replaced, whatever
    /// the answer says; unknown names fall back to safe choices, and each fix is listed.
    public static func candidate(_ plan: BackingPlan, brief: BackingBrief, project: Project) throws -> Result {
        // 84: the key and the chords the words write (`WrittenChords.kept`).
        let (plan, moved) = WrittenChords.kept(plan, brief: brief, project: brief.form == .free ? AppMusic.cleared(project, words: brief.words) : project)
        var result = try written(plan, brief: brief, project: project)
        if let moved { result.repairs.insert(moved, at: 0) }
        return result
    }

    private static func written(_ plan: BackingPlan, brief: BackingBrief, project: Project) throws -> Result {
        try project.validate()
        // 84: a new song does not start on the last one's band, balance and master.
        let last = project
        let cleared = brief.form == .free ? AppMusic.cleared(project, words: brief.words) : project
        let brief = brief.fitting(cleared)
        var project = brief.tuned(cleared)
        var result = project
        if brief.form == .free { AutoMaster.forget(&result) }
        var repairs: [String] = []
        let drumWish = DrumWish.of(brief.words)
        // 66: how the style is played: the words first, then the plan's styleProfile, then defaults.
        let style = MusicStyleProfile.resolve(words: brief.words, plan: plan.styleProfile, repairs: &repairs)
        func tune() {
            if !brief.keepsTempo {
                let tempo = min(220, max(50, style?.tempo(claude: plan.tempo, repairs: &repairs) ?? plan.tempo))
                // 84: a tempo moved to fit the style has a note of its own.
                if !(50...220).contains(plan.tempo) { repairs.append(String(format: NSLocalizedString("Tempo %d BPM was moved into 50–220.", comment: "AI repair"), plan.tempo)) }
                result.bpm = Double(tempo)
            }
            if !brief.keepsKey {
                // Any spelling of the key (D♭, G#, Db, “E flat”) is read, not only the schema's twelve names.
                if let root = roots.firstIndex(of: plan.key.root) ?? ChordPhotoTask.pitchClass(plan.key.root) {
                    result.keyRoot = root
                    result.minor = plan.key.mode == "minor"
                }
            }
        }
        tune()
        var parts = Array(plan.sections.prefix(maxParts))
        if plan.sections.count > maxParts { repairs.append(String(format: NSLocalizedString("Only the first %d parts were used.", comment: "AI repair"), maxParts)) }
        guard !parts.isEmpty else { throw ClaudeComposerError.invalidAnswer(NSLocalizedString("no parts", comment: "AI composer")) }
        // 84: what is locked plays on in the next song, with the parts it lies on (`HeldTracks`).
        let held = brief.form == .free ? HeldTracks(project) : HeldTracks()
        if !held.isEmpty {
            result = held.emptied(result); parts = held.parts(parts, in: result)
            repairs.append(NSLocalizedString("The locked tracks and the song's parts stay; new music plays around them.", comment: "AI repair"))
        }
        func noteWords() {
            repairs += brief.unmet(brief.words, in: project)
            if !brief.keepsKey, let note = NamedKey.note(brief.words) { repairs.append(note) }
            repairs += PlainRequest.respelled(brief.words).map { String(format: NSLocalizedString("“%@” was read as %@.", comment: "AI repair"), $0.typed, $0.name) }
        }
        noteWords()
        var targets: [Int] = []
        // 84: a function of its own, as its steps would lie on the stack for the whole song (a background thread has 512 KB).
        func writeForm() throws {
            var total = brief.form == .append ? result.length / barTicks : 0
            let room = brief.form == .append ? maximumSections - result.sections.count : maxParts
            // 80 · A tabla in the words: every part that has a beat plays a tabla cycle, not the answer's drum-kit beat.
            if HandDrums.asksForTabla(brief.words) {
                for index in parts.indices where parts[index].rhythm != "none" && !parts[index].rhythm.isEmpty && !parts[index].rhythm.hasPrefix("tabla-") {
                    parts[index].rhythm = BeatPreset.tabla(part: index, bpm: result.bpm)
                }
            }
            // 84 · "16 bars", "three parts", "no intro", "verse chorus verse chorus": the words write the form.
            if brief.form == .free { parts = AskedForm(brief.words).fitted(parts, bpm: result.bpm, limit: maxParts, most: maxBars) }
            // 78 · The words ask for a beat or a groove and the answer gave none to any part ("Pure groove", a plan that wrote rhythm none
            // everywhere): the rules' beats come in from the second part to the one before the last. 84 · The same where the words name an
            // artist, a song or a style that stands on its beat (`NamedMusic`).
            if brief.form == .free { parts = withStyleBeat(NamedMusic.withBeat(parts, brief: brief, project: project, repairs: &repairs), brief: brief, project: project, repairs: &repairs) }
            // 84 · "No drums in the intro", "drums from bar 1", "the beat enters at bar 9": the words say which parts have a beat.
            parts = drumWish.placing(parts, opening: brief.form == .free) {
                RulesBackingComposer.plan(brief, project: project).sections.map(\.rhythm).first { $0 != "none" && !$0.isEmpty }
            }
            // 77 · A long drumless opening ("beat never started"): the beat comes in within `beatByLatestSeconds`. 84: one the words ask for stays.
            if brief.form == .free, !drumWish.refused, !drumWish.silentParts(DrumWish.form(parts)).contains(0) {
                parts = capSilentOpening(parts, bpm: result.bpm, still: NamedMusic.isStill(brief.words), repairs: &repairs)
            }
            parts = Array(parts.prefix(max(0, room))).compactMap { part in
                var part = part
                let bars = min(16, max(1, part.bars))
                if bars != part.bars { repairs.append(String(format: NSLocalizedString("%@ was given %d bars.", comment: "AI repair"), part.name, bars)) }
                part.bars = bars
                guard total + bars <= maxBars else { return nil }
                total += bars
                return part
            }
            guard !parts.isEmpty else { throw BackingEditor.BackingError.tooLong }
            if brief.form == .free {
                try rebuildForm(parts, in: &result)
                targets = Array(result.sections.indices)
            } else {
                let first = result.sections.count
                for part in parts {
                    let name = part.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    try SectionEditing.append(name: String((name.isEmpty ? "Part" : name).prefix(60)), bars: part.bars, to: &result)
                }
                targets = Array(first..<result.sections.count)
            }
        }
        func keepForm() {
            if parts.count != result.sections.count { repairs.append(NSLocalizedString("The answer had a different number of parts; your parts were kept.", comment: "AI repair")) }
            parts = result.sections.indices.map { index in
                var part = index < parts.count ? parts[index] : parts[index % parts.count]
                part.name = result.sections[index].name; part.bars = result.sections[index].length / barTicks
                return part
            }
            targets = Array(result.sections.indices)
        }
        switch held.isEmpty ? brief.form : .keep {
        case .keep:
            keepForm()
        case .append, .free: try writeForm()
        }
        var changes: [Change] = []
        var partInstruments: [PartInstruments.Wish] = []
        var feels: [(id: UUID, feel: FeelLevel)] = []
        // 65: the band the style asks for fills the tracks the plan leaves "" (bossa nova: nylon
        // guitar, upright bass, a flute line, hand percussion), so a backing is no longer the new
        // song's piano and the classic bass under every style; the musician's words win.
        let words = brief.words
        // 74 · Accompaniment only: the chords, a beat and a quiet bed. Nothing on top of them is written, whatever the plan says.
        let accompanimentOnly = brief.accompanimentOnly || InstrumentRequest.asksAccompanimentOnly(words)
        // 73 · "Start with a handpan, then a rock band": that instrument plays the intro (`IntroLead`) and no other part,
        // so the band is read without it and the plan's pick of it for the whole song is left out.
        let intro = brief.form == .keep ? nil : IntroLead.parse(words)
        var lineupPlan = plan.instruments
        if accompanimentOnly, var picks = lineupPlan { picks.melody = ""; lineupPlan = picks }
        if let intro, !intro.stays, var picks = lineupPlan {
            func same(_ value: String?, _ role: TrackRole) -> Bool {
                guard let value, !value.isEmpty else { return false }
                return InstrumentCatalog.repair(value, role: role)?.entry.id == intro.id
            }
            if same(picks.chords, .harmony) { picks.chords = "" }
            if same(picks.melody, .melody) { picks.melody = "" }
            lineupPlan = picks
        }
        let bandWords = intro.map { $0.stays ? words : IntroLead.removing($0, from: words) } ?? words
        // 84 · «Поздний канун», "the flute enters late": it waits for the second half of the song, wherever the answer put it (`NamedPlayers`).
        let late = brief.form == .free ? NamedPlayers.late(words) : []
        parts = NamedPlayers.withoutEarly(parts, late: late)
        // 84: no beat is named after drums the words leave out ("no cajon": no "Cajon Pop").
        let refusals = InstrumentRequest.Refusals(words), wordList = InstrumentRequest.words(words)
        func spareBeats(_ parts: inout [BackingPlan.Part]) { for index in parts.indices { parts[index].rhythm = RecordedKits.spared(rhythm: parts[index].rhythm, refusals, words: wordList) } }
        spareBeats(&parts)
        func band() -> StyleBand.Lineup {
            StyleBand.lineup(words: bandWords, plan: lineupPlan, project: result,
                             lead: !brief.addsLead || accompanimentOnly ? .elsewhere : brief.form != .keep ? .newTrack : .none, profile: style,
                             variation: UInt64(max(0, brief.variation)) &+ UInt64(min(4, brief.recent.count)), recent: brief.recent,
                             unnamedBand: brief.form == .free, inParts: brief.form == .keep ? [] : parts.compactMap(\.instrument))
        }
        var lineup = band()
        // 84 · A sound picked by hand comes before the band of the style, and gives way to what the words name (`KeptSounds`).
        let sounds = KeptSounds(words: words, lineup: lineup, form: brief.form, leads: brief.addsLead && !accompanimentOnly, project: project)
        if sounds.leave(&project) { sounds.leave(&result); lineup = band() }
        // 84 · «Только бас и барабаны», "drums only", "no chords" (`RhythmOnly`).
        // "Only sax": what leads and plays no chords is alone, whatever the answer put beside it.
        let asked = lineup.only ? InstrumentRequest.plan(bandWords) ?? lineup.instruments : nil
        let rhythmOnly = RhythmOnly(words).leaving(alone: asked.map { $0.chords == nil && $0.melody != nil } ?? false)
        // 77 · "No GM / synth drums": the sampled lo-fi kit is a machine's sound too; a real kit plays instead. 84: also in a style that
        // plays a drum machine (house, trap), but not one the words name.
        if InstrumentRequest.refusesSyntheticDrums(words), !RecordedKits.namesMachine(words), !lineup.refusesDrums, RecordedKits.isMachine(RecordedKits.backingWish(plan: lineup.instruments.drums, words: words)) {
            lineup.instruments.drums = "kit-studio"
        }
        let plan = sounds.settle(plan, lineup: &lineup)
        // 84 · The soft beats of hands bring their kit where nobody names one (`SoftBeats`).
        let softBeats = SoftBeats.written(in: plan, words: words, handpan: SoftBeats.hasHandpan(words, in: result, band: lineup.instruments), brief: brief, project: project)
        let softKit = lineup.refusesDrums ? nil : SoftBeats.kit(for: parts, written: softBeats, band: lineup.instruments, plan: plan, words: words, brief: brief, project: result)
        if let softKit { lineup.instruments.drums = softKit }
        // 84 · "Percussion and piano": where the words name no style, their own drums before the kit of the band the app picked.
        func kitOfWords() {
            if softKit == nil, !lineup.refusesDrums, StyleBand.band(for: words) == nil, RecordedKits.planWish(plan.instruments?.drums) == nil,
               case .kit(let id)? = RecordedKits.soundWish(in: words) { lineup.instruments.drums = id }
            // 84 · "No drum kit, only percussion": the sticks' kit gives way to hands (a hand kit the words or the answer name stays).
            if drumWish.handsOnly, !lineup.refusesDrums, RecordedKits.isPlayedWithSticks(RecordedKits.backingWish(plan: lineup.instruments.drums, words: words)) {
                lineup.instruments.drums = RecordedKits.handKit(in: words)
            }
        }
        kitOfWords()
        // 84 · A solo goes on, on its own drums, while the words for the same song name nobody else ("a little faster", a next part).
        let goesOn = brief.form != .free && !lineup.refusesDrums && AppMusic.soloGoesOn(project, words: words)
        if goesOn, lineup.instruments.drums == nil { lineup.instruments.drums = HandDrums.kit(of: project) }
        // 84 · Hand drums the words name (or the answer picked) play on their own kit, in cycles of their own (`HandDrums`).
        let handDrums = lineup.refusesDrums ? nil : HandDrums.wish(words: words, picked: lineup.instruments.drums, rhythms: parts.map(\.rhythm))
        if let handDrums { lineup.instruments.drums = handDrums.kit }
        // 64: the drums' kit as asked (the plan's, the request's words, the style's or genre's kit);
        // nil leaves it to each beat.
        let kitWish = RecordedKits.backingWish(plan: lineup.instruments.drums, words: words)
        // 65: the parts' drums are grooves of the library in the words' feel (`GrooveBacking`).
        var grooves = GrooveBacking(plan: plan, brief: brief, words: words, lineup: lineup, project: project, profile: style)
        if handDrums == nil, let softKit { grooves?.chosen = .recorded(softKit) }
        // 65: "no drums" / «без ударных» leaves no beat in the parts the plan writes, whatever the
        // answer says: a kept form took the song's beat along under a calm handpan backing. Only a
        // locked drum track keeps its drums. "only piano" leaves them out too.
        let noDrums = InstrumentRequest.refusesRhythm(words) || lineup.refusesDrums || rhythmOnly.muted.contains(.drums)
        if noDrums, result.tracks[1].locked == true {
            repairs.append(NSLocalizedString("The drums track is locked, so the drums stay as they are.", comment: "AI repair"))
        }
        func followStyle() {
            if let style {
                // 84: the app's own plan is no answer whose beat had to be changed, nor is the beat it gave an answer without one.
                let answered = plan.sections.map(\.rhythm)
                func isAnswers() -> Bool { answered.contains { $0 != "none" && !$0.isEmpty } && RulesBackingComposer.plan(brief, project: project).sections.map(\.rhythm) != answered }
                parts = MusicStyleProfile.align(parts, style: style, words: words, bpm: result.bpm, chords: lineup.instruments.chords, namesBeats: isAnswers(), repairs: &repairs)
                spareBeats(&parts)
            }
        }
        followStyle()
        // 84 · "Solo tabla": the drums play every part, and nothing else sounds (`HandDrums.leaveAlone`).
        let asksAlone = brief.form == .free && !noDrums && HandDrums.alone(words), alone = !noDrums && (goesOn || (asksAlone && result.tracks[1].locked != true))
        if asksAlone, !alone { repairs.append(NSLocalizedString("The drums track is locked, so the drums stay as they are.", comment: "AI repair")) }
        if alone { HandDrums.everywhere(&parts) }
        if let handDrums {
            HandDrums.write(handDrums, in: &parts, bpm: result.bpm, variation: brief.variation)
            spareBeats(&parts)
        }
        // 84 · The parts the words leave without drums, whatever the style made of them above.
        let silent: Set<Int> = noDrums || alone ? [] : drumWish.silentParts(DrumWish.form(parts))
        if !silent.isEmpty, !asksAlone, result.tracks[1].locked == true {
            repairs.append(NSLocalizedString("The drums track is locked, so the drums stay as they are.", comment: "AI repair"))
        }
        // 84: a part that names the answer's own chord instrument plays with the song, also where the style's guitar took that everyday piano's
        // place; one that the words name stays.
        func isAnswersOwnChords(_ asked: String) -> Bool {
            guard let own = plan.instruments?.chords.flatMap({ InstrumentCatalog.repair($0, role: .harmony)?.entry.id }),
                  InstrumentCatalog.repair(asked, role: .harmony)?.entry.id == own else { return false }
            return !InstrumentRequest.readings(wordList).contains { !$0.negated && $0.entry.id == own }
        }
        func write(_ part: BackingPlan.Part, number: Int, index: Int) throws {
            let section = result.sections[index]
            let existing = BackingEditor.chordSlots(result, sectionID: section.id)
            let locked = result.tracks[0].locked == true
            let keep = ((held.pitched || (brief.form == .keep && brief.lockedSections.contains(section.id))) && !existing.isEmpty) || locked
            if locked && index == targets.first { repairs.append(NSLocalizedString("The chords track is locked, so the chords stay as they are.", comment: "AI repair")) }
            // 74: the chord instrument this part plays when it is not the song's (a free or appended form only).
            if brief.form != .keep, !locked, let asked = part.instrument, !asked.trimmingCharacters(in: .whitespaces).isEmpty,
               !isAnswersOwnChords(asked) {
                partInstruments.append(.init(sectionID: section.id, asked: asked))
            }
            if !keep {
                var slots: [BackingEditor.ChordSlot] = []
                for step in part.chords.prefix(64) {
                    let beats = min(64, max(1, step.beats))
                    if let parsed = try? Chord.parse(step.symbol) {
                        let chord = ScaleChords.nearest(parsed, in: result)
                        if chord != parsed { repairs.append(String(format: NSLocalizedString("%@: %@ is outside the scale and became %@.", comment: "AI repair"), section.name, step.symbol, chord.symbol)) }
                        slots.append(.init(chord, beats: beats))
                    }
                    else if let previous = slots.last { slots.append(.init(previous.chord, beats: beats)); repairs.append(String(format: NSLocalizedString("%@: the chord %@ was not understood and holds the previous chord.", comment: "AI repair"), section.name, step.symbol)) }
                    else { repairs.append(String(format: NSLocalizedString("%@: the chord %@ was not understood.", comment: "AI repair"), section.name, step.symbol)) }
                }
                if slots.isEmpty {
                    slots = [.init(SongFormBrief.diatonic(keyRoot: result.keyRoot, minor: result.minor)[0], beats: 4)]
                    repairs.append(String(format: NSLocalizedString("%@ had no chords and plays the key's home chord.", comment: "AI repair"), section.name))
                }
                let beats = BackingEditor.beats(slots), wanted = section.length / barTicks * 4
                // A shorter loop repeating is the plan's own shorthand; only a cut is a repair.
                if beats > wanted || wanted % max(1, beats) != 0 { repairs.append(String(format: NSLocalizedString("%@: the chords were cut at the end of the part.", comment: "AI repair"), section.name)) }
                try BackingEditor.writeChords(slots, sectionID: section.id, fill: true, in: &result)
            }
            var rhythmTitle = ""
            if noDrums || silent.contains(number) {
                if BackingEditor.removeDrums(sectionID: section.id, in: &result).handMade {
                    repairs.append(String(format: NSLocalizedString("%@: your own drums were taken out, as asked.", comment: "AI repair"), section.name))
                }
            } else if let preset = BeatPreset.library.first(where: { $0.id == part.rhythm }) {
                // Drums you played or programmed stay; only empty parts and template beats change.
                if BackingEditor.hasHandMadeDrums(result, sectionID: section.id) {
                    repairs.append(String(format: NSLocalizedString("%@: your own drums were kept.", comment: "AI repair"), section.name))
                } else if result.tracks[1].locked != true, var groove = grooves, !BeatPreset.live.contains(where: { $0.id == preset.id }),
                          !HandDrums.isOwn(preset.id), !FilmBeats.ids.contains(preset.id), handDrums == nil || !HandDrums.isCycle(preset.id) {
                    // 67: a beat drummers played (`BeatPreset.live`) plays its own notes; the library
                    // groove of the same feel would put a programmed pattern in its place.
                    rhythmTitle = try groove.place(preset, part: part, section: section, in: &result)
                    grooves = groove
                } else if result.tracks[1].locked != true {
                    try BackingEditor.placeRhythm(preset, at: .init(sectionID: section.id), in: &result, wish: kitWish)
                    rhythmTitle = preset.title
                }
            } else if part.rhythm != "none" {
                repairs.append(String(format: NSLocalizedString("%@: unknown beat, the drums stay as they are.", comment: "AI repair"), section.name))
            }
            let bass = BassStyle(rawValue: part.bass) ?? .held
            let texture = ChordTexture(rawValue: part.texture) ?? .sustain
            let energy = SectionEnergy(rawValue: part.energy) ?? .normal
            let hand = strumHand(part, texture: texture, section: section.name, repairs: &repairs)
            try BackingEditor.update([section.id], in: &result) {
                $0.bass = bass; $0.texture = texture == .sustain ? nil : texture; $0.energy = energy == .normal ? nil : energy
                if part.strumHand != nil || texture != .strum { $0.strumHand = hand }
            }
            if let wanted = feel(part, section: section.name, brief: brief, repairs: &repairs) { feels.append((section.id, wanted)) }
            let written = BackingEditor.chordSlots(result, sectionID: section.id)
            changes.append(Change(sectionID: section.id, part: section.name, chords: written.prefix(8).map { $0.chord.symbol }.joined(separator: " "),
                                  rhythm: rhythmTitle, bass: bass, texture: texture, energy: energy, keptChords: keep))
        }
        for (number, (part, index)) in zip(parts, targets).enumerated() where index < result.sections.count { try write(part, number: number, index: index) }
        try applyFeels(feels, songWide: brief.form != .append, to: &result)
        // 84: which figures each part plays, before the lines are written over them (`SongFinish`).
        try SongFinish.mark(&result, words: words, variation: brief.variation, sections: changes.map(\.sectionID))
        func noteFeels() {
            for index in changes.indices {
                guard let section = result.sections.first(where: { $0.id == changes[index].sectionID }) else { continue }
                changes[index].feel = result.resolvedFeel(for: section)
                changes[index].strumHand = changes[index].texture == .strum ? section.backing?.strumHand : nil
            }
        }
        noteFeels()
        // 59: the instruments the plan picked (ids only), checked against the catalog; 65: with the
        // style's band on the tracks it left alone, and the band's built-in synths.
        var wanted = lineup.instruments
        grooves?.instruments(&wanted)
        if noDrums { wanted.drums = nil }
        var instruments = applyInstruments(wanted, to: &result, repairs: &repairs)
        StyleBand.applySynths(lineup.synths, to: &result)
        if !lineup.only { sounds.writeLead(lineup, in: &result) }
        // 84 · "Handpan, cello, flute", «уд, виолончель, флейта»: the instruments the words name beside the chords and the lead get tracks of their
        // own, in the place of the layer the app would add. Strings that find no track are that layer.
        let background = BackgroundWish(words), players = brief.addsLead && !accompanimentOnly ? NamedPlayers.wanted(words, profile: style, refused: refusals) : []
        let elsewhere = partInstruments.compactMap { InstrumentCatalog.repair($0.asked, role: .harmony)?.entry.id } + (intro.map { [$0.id] } ?? [])
        func unplayed(_ song: Project, also: [String] = []) -> [InstrumentEntry] { NamedPlayers.missing(players, among: song.tracks.compactMap(\.studioSound) + elsewhere + also, words: words) }
        let seated = NamedPlayers.seat(unplayed(result).filter { $0.id != "strings-ensemble" || background.named != .strings }, in: &result,
                                       room: Set(elsewhere).count + (background.asked ? 1 : 0), seed: StyleHarmony.seed(words + " players") &+ UInt64(max(0, brief.variation)))
        instruments += seated
        // 65: "no bass" / "only piano": the parts written here play no bass line. 84: nor does the bass track the song had.
        func fitForm() throws {
            if lineup.refusesBass {
                try BackingEditor.update(changes.map(\.sectionID), in: &result) { $0.bass = nil }
                StyleBand.removeBass(before: project, newForm: brief.form == .free, in: &result)
                if result.tracks.contains(where: { $0.role == .bass && $0.locked == true }) {
                    repairs.append(NSLocalizedString("The bass track is locked, so the bass keeps playing.", comment: "AI repair"))
                }
            }
            // 64: the beats placed here play on the kit the drums end up with (the plan's may replace one).
            if RecordedKits.enabled {
                let earlier = Set(project.patterns.map(\.id))
                RecordedKits.fit(&result, patterns: Set(result.patterns.filter { !earlier.contains($0.id) && $0.template != nil }.map(\.id)))
            }
            // 77 · Whatever beat was placed, "no GM / synth drums" leaves the sampled lo-fi kit off the drum track (a real kit plays).
            if InstrumentRequest.refusesSyntheticDrums(words), let drums = result.tracks.firstIndex(where: { $0.role == .drums && $0.locked != true }),
               result.tracks[drums].studioSound == "kit-lofi" {
                result.tracks[drums].studioSound = "kit-studio"
            }
            // 65: a new form's resting layers and a transition at every new boundary (`StyleForms`); first,
            // so the groove library's transitions and the texture's swell into a chorus fill only the
            // boundaries the form leaves open.
            if StyleForms.enabled { StyleForms.dress(&result, brief: brief, before: project, changed: changes.map(\.sectionID)) }
            if lineup.refusesBass { StyleBand.restBass(in: &result, sections: Set(changes.map(\.sectionID))) }
        }
        try fitForm()
        let dressed = Set(result.tracks.map(\.id))
        grooves?.finish(&result)
        // 65 · R: the style's texture on what this backing wrote (`Texture.arrange`): voicings, a bed,
        // horn voices, chorus octaves, the arc and, for a new form, pans and the room. 66: shaped by
        // the style profile (`MusicStyleProfile.textureSpec`).
        var texture = TextureSpec.preset(words: words)
        texture = style?.textureSpec(texture, words: words) ?? texture
        if !seated.isEmpty, !background.asked { texture.bed = .none }
        Texture.arrange(&result, words: words, before: project, written: changes.map(\.sectionID), kept: Set(changes.filter(\.keptChords).map(\.sectionID)),
                        form: brief.form, addsLead: brief.addsLead, accompanimentOnly: accompanimentOnly, spec: texture)
        // 65: a bed the texture added rests where the form rests a new lead.
        if StyleForms.enabled { StyleForms.restAdded(&result, brief: brief, since: dressed) }
        // 80 · Indian music: a tanpura hums the tonic under it.
        // 84: a solo that goes on without one gets none.
        if !goesOn { TanpuraDrone.perform(&result, words: words, sections: Set(changes.map(\.sectionID))) }
        else if brief.form == .append { TanpuraDrone.goOn(&result, sections: Set(changes.map(\.sectionID))) }
        // 84: a held layer the app adds by itself is named in the notes; one the words (or the switch) ask for needs no note.
        let layers = result.tracks.filter { !dressed.contains($0.id) && Texture.isBed($0) }
        for layer in layers where !(layer.studioSound == TanpuraDrone.sound ? TanpuraDrone.isNamed(words) : background.asked || brief.accompanimentOnly) {
            repairs.append(Texture.note(for: layer))
        }
        // 74: a part's own chord instrument (a handpan intro, then the band) on a track of its own. 84: never one the words refuse.
        let own = OwnInstrument.kin(in: words)
        partInstruments.removeAll { wish in InstrumentCatalog.repair(wish.asked, role: .harmony).map { refusals.covers($0.entry) || own.contains($0.entry.id) } ?? false }
        let ofParts = PartInstruments.perform(&result, wishes: partInstruments, repairs: &repairs)
        // 65: the bass the parts play, and the tracks this backing added or gave an instrument, are
        // heard (a stand-in synth where nothing else would play; an upright bass chosen here gets its
        // phone lift). The tracks whose sound this backing chose (added, an instrument, the band's
        // synth, a stand-in) are level-matched when the song's chords play at a recording's level (an
        // older song on the built-in voice keeps every voice at its own); only added tracks take the
        // generated-song levels (those for voices at their own level in such a song), the musician's
        // own keep theirs.
        let added = AudibleArrangement.added(result, since: project)
        let basses = lineup.refusesBass ? [] : result.tracks.filter { $0.role == .bass }.map(\.id)
        var matched = false
        func voiceTracks() {
            AudibleArrangement.voice(&result, tracks: added.union(basses).union(instruments.map(\.trackID)))
            // 66: an acoustic style plays recorded instruments on those tracks, not stand-in synths.
            // 84: a synth pad asked for by name stays one, also over an acoustic guitar.
            // So does a recording: its synth is only what plays until its pack arrives, not a stand-in (a chosen instrument was replaced by it).
            // And a synthesizer the words name ("jazz with a synth bass").
            let named = InstrumentRequest.synthsWanted(words)
            let recorded = result.tracks.filter { track in
                InstrumentCatalog.entry(track.studioSound) != nil || (track.synth != nil && ((track.role == .bass && named.contains(.bass)) || (track.role == .harmony && named.contains(.chords)) || (track.role == .melody && named.contains(.lead))))
            }.map(\.id)
            style?.finish(&result, tracks: added.union(basses).union(instruments.map(\.trackID)).subtracting(background.named == .pad ? layers.map(\.id) : []).subtracting(recorded), words: words)
            // 84: so does a song whose words refuse synths; the ones the musician chose stay.
            let synths = Dictionary(project.tracks.map { ($0.id, $0.synth) }, uniquingKeysWith: { first, _ in first })
            MusicStyleProfile.finishWithoutSynths(&result, tracks: Set(result.tracks.filter { $0.synth != nil && synths[$0.id] != .some($0.synth) }.map(\.id)), words: words)
            AudibleArrangement.present(&result, tracks: added.union(instruments.map(\.trackID)))
            let before = Dictionary(project.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let chosen = Set(result.tracks.filter { track in
                before[track.id].map { $0.studioSound != track.studioSound || $0.synth != track.synth } ?? true
            }.map(\.id))
            matched = AudibleArrangement.playsAtRecordingLevel(result)
            if matched { AudibleArrangement.match(&result, tracks: chosen) }
            AudibleArrangement.balance(&result, tracks: added, matched: matched)
        }
        voiceTracks()
        // 84: they take turns with the lead, so they play at its level.
        func levelPlayers() {
            for index in result.tracks.indices where seated.contains(where: { $0.trackID == result.tracks[index].id }) {
                result.tracks[index].gain = (matched ? AudibleArrangement.levels : AudibleArrangement.nativeLevels)[.lead] ?? result.tracks[index].gain
            }
            // 61: an instrument the library plays with a stand-in says so ("No bansuri in the library — …").
            for note in InstrumentRequest.standInNotes(in: brief.words, project: result) where !repairs.contains(note) {
                repairs.append(note)
            }
        }
        levelPlayers()
        // 67 · The song's own riff, as Claude wrote it, in the parts it names (form free only: a kept
        // song keeps its lines).
        let written = Set(targets.filter { result.sections.indices.contains($0) }.map { result.sections[$0].id }).subtracting(brief.lockedSections)
        let quiet = Set(silent.compactMap { targets.indices.contains($0) && result.sections.indices.contains(targets[$0]) ? targets[$0] : nil })
        let drummed = written.subtracting(quiet.map { result.sections[$0].id })
        var linePatterns = Set<UUID>()
        // A lead line only where the words leave room for one ("only piano", "no melody" keep none).
        // 84: nor over the musician's own playing, unless the answer picked an instrument for one.
        let writesLead = brief.addsLead && !accompanimentOnly && !(lineup.instruments.melody == nil && (lineup.only || OwnInstrument.leads(words)))
        // 84: a melody the answer wrote plays on the first lead of its style where the band has none; it was thrown away.
        if brief.form != .keep, writesLead, !lineup.only, ([plan.hook].compactMap { $0 } + (plan.lines ?? [])).contains(where: { $0.track != "none" && $0.track != "bass" && $0.events() != nil }) {
            StyleBand.addLead(for: words, variation: brief.variation, in: &result, repairs: &repairs)
        }
        func playLines() {
            if brief.form != .keep, !accompanimentOnly, let hook = plan.hook {
                linePatterns.formUnion(HookPlan.place(hook, in: &result, sections: written, lead: writesLead, bass: !lineup.refusesBass, repairs: &repairs))
            }
            // 67 · The parts' own lines and fills, as Claude wrote them (a line for a part replaces the
            // hook there; the fills end the new beats before LiveGroove plays them).
            if brief.form != .keep {
                for line in (accompanimentOnly ? [] : (plan.lines ?? [])).prefix(6) { linePatterns.formUnion(HookPlan.place(line, in: &result, sections: written, lead: writesLead, bass: !lineup.refusesBass, repairs: &repairs)) }
            }
            // 68 · A guitar on the chords comps like a studio guitarist: real GuitarSet cells on the parts'
            // chords (`GuitarPhrases`), on their own track, played as recorded (LiveLines leaves them alone).
            GuitarPhrases.perform(&result, style: words, seed: StyleHarmony.seed(words + " guitar") &+ UInt64(max(0, brief.variation)), only: Set(changes.map(\.sectionID)),
                                  recentPlayers: Variety.recentValues(.guitarPlayer, in: brief.recent))
            // 73 · A distorted guitar plays power chords and palm-muted chugs, not full chords (`DistortedGuitar`).
            // 80: with the amplifier and the tuning of the style (`DistortedGuitar.Voice`).
            DistortedGuitar.perform(&result, seed: StyleHarmony.seed(words + " distortion") &+ UInt64(max(0, brief.variation)), only: Set(changes.map(\.sectionID)),
                                    sampled: DistortedGuitar.sampledPowerChords(installed: brief.installedPacks), voice: DistortedGuitar.voice(for: words))
            // 73 · The intro the words ask for plays on the instrument they name, the band resting in it.
            // 84: one that nobody relieves goes on after the intro.
            if let intro, intro.stays { IntroLead.openAlone(&result, request: intro, only: Set(changes.map(\.sectionID))) }
            else if let intro { IntroLead.perform(&result, request: intro, only: Set(changes.map(\.sectionID)), seed: StyleHarmony.seed(words + " intro") &+ UInt64(max(0, brief.variation))) }
        }
        playLines()
        // 84 · Several leads take turns, a late one waits for the second half, and every line lies where its instrument was recorded.
        let owned = AppMusic.ownTracks(project)
        func takeTurns() {
            let lateSounds = Set(InstrumentRequest.wantedKin(words).filter { late.contains($0.key) }.flatMap(\.value))
            let waiting = Set(result.tracks.filter { track in
                track.role == .melody && track.locked != true && !owned.contains(track.id) && !ofParts.contains(track.id) && track.studioSound.map(lateSounds.contains) == true
            }.map(\.id))
            if !seated.isEmpty {
                let lead = instruments.first { $0.role == .melody }?.trackID, voices = [lead].compactMap { $0 } + seated.map(\.trackID).filter { $0 != lead }
                NamedPlayers.takeTurns(&result, voices: voices.filter { !waiting.contains($0) && !owned.contains($0) }, sections: written, patterns: linePatterns)
            }
            NamedPlayers.enterLate(&result, tracks: waiting)
        }
        takeTurns()
        let genre = result.sections.compactMap { $0.backing?.rhythm }.compactMap(BeatPreset.preset).first?.genre
            ?? RulesBackingComposer.genre(for: words) ?? StyleBand.fallbackGenre(for: words)
        // 68 · The parts' drums played by a real drummer (`DrumPhrases`): one Groove MIDI Dataset drummer's
        // own phrases and fills, as recorded, in the parts whose beat is of a band style (rock, punk and
        // metal, funk, soul and R&B, hip-hop with boom bap, lo-fi and neo-soul, jazz, latin, afro-cuban,
        // afrobeat, reggae, pop, country, gospel, New Orleans, blues). Machine styles (trap, house,
        // techno, drum'n'bass, drill, phonk, reggaeton…) and hand drums keep their beats. A part Claude
        // wrote a fill for ends with Claude's fill (written over the phrases below).
        var phrasePatterns = Set<UUID>(), handPatterns = Set<UUID>()
        func playDrums() throws {
            if !noDrums {
                let fills = (plan.fills ?? []).prefix(4).filter { $0.hits() != nil }
                let claudeFills = Set(result.sections.filter { section in drummed.contains(section.id) && fills.contains { HookPlan.names([$0.part], section.name) } }.map(\.id))
                if alone, brief.form != .append { try HandDrums.wake(&result, beats: parts.map(\.rhythm)) }
                // 84 · The hand drums and the tabla play their cycles by hand, with turns of their own.
                let byHand = handDrums.map { HandDrums.perform(&result, drums: $0.drums, sections: drummed, seed: StyleHarmony.seed(words + " hands") &+ UInt64(max(0, brief.variation)), alone: alone) } ?? .init()
                handPatterns = byHand.patterns
                // 84: the drums of film music play what is written for them, no drummer's kit.
                let film = Set(result.sections.filter { FilmBeats.ids.contains($0.backing?.rhythm ?? "") }.map(\.id))
                phrasePatterns = DrumPhrases.perform(&result, words: words, sections: drummed.subtracting(byHand.sections).subtracting(film), claudeFills: claudeFills,
                                                     seed: StyleHarmony.seed(words + " drummer") &+ UInt64(max(0, brief.variation)), genre: genre,
                                                     recentDrummers: Variety.recentValues(.drummer, in: brief.recent), softBeats: softBeats)
                handPatterns.formUnion(SoftBeats.perform(&result, words: words, beats: softBeats, sections: drummed.subtracting(byHand.sections), seed: StyleHarmony.seed(words + " soft") &+ UInt64(max(0, brief.variation))))
                // 84: the list of changes names such a beat, not the groove whose place it took.
                for index in changes.indices where !changes[index].rhythm.isEmpty && !byHand.sections.contains(changes[index].sectionID) {
                    guard let rhythm = result.sections.first(where: { $0.id == changes[index].sectionID })?.backing?.rhythm, softBeats.contains(rhythm), let preset = BeatPreset.preset(rhythm) else { continue }
                    changes[index].rhythm = preset.title
                }
                for fill in fills { FillPlan.apply(fill, to: &result, sections: drummed.subtracting(byHand.sections)) }
                // 84: the parts without drums have no fill, and no crash from the part before; the pads the words refuse are muted.
                DrumWish.hush(quiet, in: &result)
                drumWish.mutePads(in: &result)
            }
        }
        try playDrums()
        // 67 · The backing's other new drums played the way human drummers play its style (`LiveGroove`);
        // 68: never the drummers' phrases, which are already played (`LiveGroove` leaves them).
        let oldPatterns = Set(project.patterns.map(\.id))
        // The live latin beats are filed under world music; they play with the latin drummers' timing.
        let latinBeat = result.sections.contains { $0.backing?.rhythm?.hasPrefix("live-latin") == true }
        // 74 · A programmed beat the words ask for (chillhop, lo-fi, boom bap, a drum machine) stays on its own swing.
        let programmedBeat = !latinBeat && DrumPhrases.keepsProgrammedBeat(words: words, genre: genre)
        // 80 · The tabla cycles are written stroke by stroke: a soul drummer's accents would fall on the wrong ones (84: so do the darbuka's).
        let tablaPatterns = handPatterns.union(result.patterns.filter { $0.template.map(HandDrums.isOwn) == true }.map(\.id))
        func playLive() {
            if let genre, !programmedBeat, let drummers = latinBeat ? "latin" : LiveGroove.style(words: words, genre: genre) {
                LiveGroove.perform(&result, style: drummers, seed: StyleHarmony.seed(words) &+ UInt64(max(0, brief.variation)),
                                   only: Set(result.patterns.map(\.id)).subtracting(oldPatterns).subtracting(phrasePatterns).subtracting(tablaPatterns))
            }
            // 67 · Claude's lines played the way a player of the style leans on them (`LiveLines`); a
            // style the words do not place plays like pop, a machine style stays on the grid.
            if !linePatterns.isEmpty {
                LiveLines.perform(&result, style: latinBeat ? "latin" : genre.map { LiveGroove.style(words: words, genre: $0) } ?? "pop",
                                  seed: StyleHarmony.seed(words + " lines") &+ UInt64(max(0, brief.variation)), only: linePatterns)
            }
        }
        playLive()
        // 67 · An instrument whose pack is not on this iPhone would play its synth fallback (the
        // "Dendy" sound): the closest recorded one plays instead, on every track this answer set.
        var playing = instruments
        var upgrades: [PackUpgrade] = []
        var heavy = false
        func amplify() {
            let heard = RulesBackingComposer.positiveGenreWords(words).joined(separator: " ")   // 84: "not heavy, not metal" is no heavy song
            heavy = ["metal", "металл", "метал", "heavy", "тяжёл", "тяжел", "hard rock", "хард", "рэпкор", "рэп-кор", "rapcore", "nu metal",
                         "ню-метал", "punk", "панк", "grunge", "гранж", "distortion", "дисторшн", "перегруз"].contains { heard.contains($0) }
            // 68 · The DI guitar is recorded straight from the pickups, for an amp the app does not have: in a
            // heavy song (metal, punk, rapcore…) it played clean and thin, so the overdriven guitar plays the
            // parts it was chosen for.
            if heavy {
                for index in result.tracks.indices where result.tracks[index].locked != true && result.tracks[index].studioSound == "electric-di"
                    && project.tracks.first(where: { $0.id == result.tracks[index].id })?.studioSound != "electric-di" {
                    result.tracks[index].studioSound = "electric-overdrive"
                    for change in playing.indices where playing[change].trackID == result.tracks[index].id { playing[change].id = "electric-overdrive" }
                }
            }
        }
        amplify()
        func standIn() {
            for index in result.tracks.indices where result.tracks[index].locked != true {
                let track = result.tracks[index]
                guard let entry = InstrumentCatalog.entry(track.studioSound), entry.isPackOnly, let pack = entry.full?.packID,
                      !brief.installedPacks.contains(pack),
                      project.tracks.first(where: { $0.id == track.id })?.studioSound != track.studioSound,
                      let standIn = InstrumentCatalog.current.standIn(for: entry, prefer: heavy && entry.family == .guitar ? ["distortion", "overdrive"] : []) else { continue }
                result.tracks[index].studioSound = standIn.id
                upgrades.append(PackUpgrade(trackID: track.id, standIn: standIn.id, wanted: entry.id, packID: pack))
                for change in playing.indices where playing[change].trackID == track.id { playing[change].id = standIn.id }
                let note = WholeSongStrings.t("%@ comes with its pack; %@ plays until it is downloaded.", entry.title, standIn.title)
                if !repairs.contains(note) { repairs.append(note) }
            }
        }
        standIn()
        func finish() {
            RecordedRange.fit(&result, since: Set(project.patterns.map(\.id)), changed: brief.form == .keep ? Set(playing.filter { $0.role == .melody }.map(\.trackID)).subtracting(owned) : [])
            // 84: the band swings with its drummer, and a whole song has an end.
            if !alone {
                SongFinish.swing(&result, words: words, sections: Set(changes.map(\.sectionID)), before: project)
                SongFinish.mergeStrokes(&result, before: project)
                if brief.form == .free { SongFinish.close(&result, before: project, kept: linePatterns) }
            }
            // 84: "solo tabla", then "add a flute and a bass": the band it was muted under comes back.
            if brief.form != .free, !alone { AppMusic.wake(&result, before: project, words: words) }
            if alone { HandDrums.leaveAlone(&result, drone: goesOn || InstrumentRequest.instruments(in: words).contains { $0.id == TanpuraDrone.sound }, own: AppMusic.ownTracks(project), repairs: &repairs) }
            else { rhythmOnly.apply(to: &result, before: project, repairs: &repairs) }
        }
        finish()
        // 84: what the musician plays over it is named, so nobody looks for it in the mixer.
        func nameLeftOut() {
            let left = OwnInstrument.instruments(in: words).filter { entry in !result.tracks.contains { $0.studioSound == entry.id } }
            if !left.isEmpty {
                repairs.append(String(format: NSLocalizedString("You play this yourself, so the song leaves it out: %@.", comment: "AI repair"), left.map(\.localizedTitle).joined(separator: ", ")))
            }
            // 84: nothing the words name goes missing without a word: a player without a track, a second kind of drums.
            if !alone, !rhythmOnly.only {
                repairs += unplayed(result, also: upgrades.map(\.wanted)).map { String(format: NSLocalizedString("The song has no room for another track, so %@ is not played.", comment: "AI repair"), $0.localizedTitle) }.filter { !repairs.contains($0) }
            }
            let lost = noDrums ? [] : HandDrums.unheard(words, kit: result.tracks[1].studioSound)
            if !lost.isEmpty { repairs.append(String(format: NSLocalizedString("The song has one drum track, so this is not played: %@.", comment: "AI repair"), lost.joined(separator: ", "))) }
        }
        nameLeftOut()
        result.removeUnusedPatterns()
        func keepTheRest() {
            // 84: what is locked, what is picked by hand and, where parts are added, the parts that are there are as they were.
            sounds.restore(in: &result)
            HeldTracks.restore(project, last: last, in: &result, form: brief.form, changes: &changes)
            if brief.form == .append {
                AddedParts.restore(project, in: &result, without: sounds.refused, instruments: &playing, upgrades: &upgrades, repairs: &repairs)
                NamedPlayers.playAdded(players, words: words, before: project, in: &result)
            }
            // 85: a new song's drums get the touch of its style and its words; one that goes on keeps its own unless the words name another. Drums
            // locked for the next song play on as they were.
            if held.ids.contains(result.tracks[1].id) || !(brief.form == .free || brief.form == .keep && brief.lockedSections.isEmpty && project.drumTouch == nil && !drummed.isEmpty) {
                result.drumTouch = last.drumTouch
                DrumTouch.change(&result, words: words)
            } else { DrumTouch.give(to: &result, words: words, genre: genre) }
            AppMusic.record(&result, since: project, chose: .free(brief, over: last), given: .given(by: words, in: result), voiced: sounds.chosenByApp(lineup, in: result))
        }
        keepTheRest()
        try result.validate()
        return Result(project: result, changes: changes, repairs: repairs, instruments: playing, upgrades: upgrades,
                      held: brief.form == .free ? held.ids : AutoLevels.held(before: project, after: result))
    }

    // MARK: 59 · Instruments

    /// "Instruments now: chords piano-v2; drums kit-brushes" for a song whose tracks play catalog
    /// instruments; nil for a classic song (its request stays as before).
    static func instrumentsLine(_ project: Project) -> String? {
        let named = InstrumentTargets.roleNames(project).compactMap { name, index -> String? in
            guard let id = project.tracks[index].studioSound, InstrumentCatalog.entry(id) != nil else { return nil }
            return name + " " + id
        }
        return named.isEmpty ? nil : "Instruments now: " + named.joined(separator: "; ")
    }

    /// Puts the plan's instruments on the song's tracks. An id the catalog lacks is repaired to the
    /// closest instrument the track can play (and listed), or dropped (and listed); locked tracks
    /// and roles the song has no track for are left alone. 61: a melody instrument for a song with
    /// no melody track gets a new, empty melody track (up to the 8-track limit).
    static func applyInstruments(_ wanted: BackingPlan.Instruments, to project: inout Project, repairs: inout [String]) -> [InstrumentChange] {
        let slots: [(String?, TrackRole)] = [(wanted.chords, .harmony), (wanted.bass, .bass), (wanted.melody, .melody), (wanted.drums, .drums)]
        var changes: [InstrumentChange] = []
        for (value, role) in slots {
            let asked = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !asked.isEmpty, asked.lowercased() != "none" else { continue }
            var target = InstrumentTargets.track(for: role, in: project)
            var added = false
            if target == nil, role == .melody, project.tracks.count < 8, let melodic = InstrumentCatalog.repair(asked, role: .melody), !melodic.entry.isKit {
                var grown = project
                if (try? grown.addMelody()) != nil { project = grown; target = project.tracks.count - 1; added = true }
            }
            guard let index = target else { continue }
            guard let found = InstrumentCatalog.repair(asked, role: role) else {
                repairs.append(String(format: NSLocalizedString("Claude suggested “%@”; there isn’t one, so the track keeps its sound.", comment: "AI repair"), asked))
                continue
            }
            if project.tracks[index].studioSound == found.entry.id { continue }
            do {
                if role == .drums { try project.setKit(found.entry.id) } else { try project.setInstrument(found.entry.id, track: index) }
            } catch {
                repairs.append(String(format: NSLocalizedString("Skipped: %@", comment: "AI repair"), found.entry.localizedTitle))
                continue
            }
            if found.repaired {
                // 61: a stand-in says so honestly ("No bansuri in the library — the concert flute plays").
                if let note = InstrumentRequest.standInNote(forAsked: asked, id: found.entry.id) {
                    if !repairs.contains(note) { repairs.append(note) }
                } else {
                    repairs.append(String(format: NSLocalizedString("Claude suggested “%@”; there isn’t one, so it used %@.", comment: "AI repair"), asked, found.entry.localizedTitle))
                }
            }
            // 63: the melody track added for it gets a calm line over the song's chords, so the
            // instrument asked for is heard in the preview (an existing track keeps its notes).
            if added { MelodyWriting.fillSilent(index, in: &project) }
            changes.append(InstrumentChange(trackID: project.tracks[index].id, role: role, id: found.entry.id, asked: found.repaired ? asked : nil))
        }
        return changes
    }

    // MARK: 58 · Feel

    /// The feel a part asks for: nil when the plan has none (written before 58: feels stay as
    /// they are); an unknown word becomes the genre's usual feel and is listed as a repair.
    static func feel(_ part: BackingPlan.Part, section: String, brief: BackingBrief, repairs: inout [String]) -> FeelLevel? {
        guard let raw = part.feel else { return nil }
        if let level = FeelLevel(rawValue: raw) { return level }
        let genre = BeatPreset.preset(part.rhythm)?.genre ?? RulesBackingComposer.genre(for: brief.words) ?? .pop
        let preset = RulesBackingComposer.feel(for: genre)
        repairs.append(String(format: NSLocalizedString("%@: the feel “%@” is unknown and became %@.", comment: "AI repair"), section, raw, NSLocalizedString(preset.titleKey, comment: "Feel")))
        return preset
    }

    /// The strumming hand a part keeps: only the strum texture uses one; anywhere else it is
    /// dropped and listed. Normal is stored as nil.
    static func strumHand(_ part: BackingPlan.Part, texture: ChordTexture, section: String, repairs: inout [String]) -> StrumHand? {
        guard let raw = part.strumHand else { return nil }
        // 67: Claude fills the hand for every part; off the strum texture it is simply not used (no
        // note: it listed the same line for every part and hid the notes that matter).
        guard texture == .strum else { return nil }
        guard let hand = StrumHand(rawValue: raw) else {
            repairs.append(String(format: NSLocalizedString("%@: the strumming hand “%@” is unknown; the hand plays normally.", comment: "AI repair"), section, raw))
            return nil
        }
        return hand == .normal ? nil : hand
    }

    /// Writes the plan's feels: the song takes the most common one and a part stores its own only
    /// where it differs. When parts are only added (`songWide == false`), the song's feel stays and
    /// the new parts store theirs where they differ from it.
    static func applyFeels(_ feels: [(id: UUID, feel: FeelLevel)], songWide: Bool, to project: inout Project) throws {
        guard !feels.isEmpty else { return }
        if songWide {
            var counts: [FeelLevel: Int] = [:]
            for item in feels { counts[item.feel, default: 0] += 1 }
            // The most common feel; a tie goes to the one the plan names first.
            let best = counts.values.max() ?? 0
            let common = feels.first { counts[$0.feel] == best }?.feel ?? FeelLevel.none
            project.feel = common == FeelLevel.none ? nil : common
        }
        let song = project.feel ?? FeelLevel.none
        for item in feels {
            try BackingEditor.update([item.id], in: &project) { $0.feel = item.feel == song ? nil : item.feel }
        }
    }

    /// Replaces the parts with the plan's form; tracks and sounds stay, music is rewritten.
    static func rebuildForm(_ parts: [BackingPlan.Part], in project: inout Project) throws {
        var fresh = Project(name: project.name, bars: parts[0].bars)
        fresh.id = project.id; fresh.revision = project.revision; fresh.bpm = project.bpm; fresh.keyRoot = project.keyRoot; fresh.minor = project.minor
        fresh.tracks = project.tracks.enumerated().map { index, track in
            var kept = track
            if index < 2 { kept.clips = fresh.tracks[index].clips }
            else if track.role == .bass { kept.clips = [] }
            else {
                let pattern = Pattern(length: fresh.sections[0].length)
                fresh.patterns.append(pattern)
                kept.clips = [Clip(patternID: pattern.id, start: 0, length: pattern.length)]
            }
            return kept
        }
        fresh.sections[0].name = String(parts[0].name.prefix(60))
        for part in parts.dropFirst() {
            let name = part.name.trimmingCharacters(in: .whitespacesAndNewlines)
            try SectionEditing.append(name: String((name.isEmpty ? "Part" : name).prefix(60)), bars: part.bars, to: &fresh)
        }
        var kept = project
        kept.sections = fresh.sections; kept.patterns = fresh.patterns; kept.tracks = fresh.tracks
        kept.markers = nil
        project = kept
    }
}


/// 59 · Which track a role's instrument goes to, and the ids song actions use for them
/// ("chords", "bass", "drums", "melody", "melody 2"…), shared by Claude's plans, song actions and
/// typed edits.
public enum InstrumentTargets {
    /// The chord track, the bass (the derived bass, else the 808 or a melody track named bass), the
    /// first melody that is not a bass, or the drum track.
    public static func track(for role: TrackRole, in project: Project) -> Int? {
        switch role {
        case .harmony: return project.tracks.firstIndex { $0.role == .harmony }
        case .drums: return project.tracks.firstIndex { $0.role == .drums }
        case .bass:
            return project.tracks.firstIndex { $0.role == .bass } ?? BeatMachine.bassTrack(in: project)
                ?? project.tracks.firstIndex { $0.role == .melody && SongEditParser.isBassName($0.name) }
        case .melody: return melodies(project).first
        }
    }

    /// Melody tracks that are not a bass line, in track order.
    public static func melodies(_ project: Project) -> [Int] {
        project.tracks.indices.filter { index in
            let track = project.tracks[index]
            return track.role == .melody && track.name != BeatMachine.bassTrackName && !SongEditParser.isBassName(track.name) && !Texture.isBed(track)
        }
    }

    /// The song-action id of a track ("chords", "bass", "drums", "melody 2"); nil for a track the
    /// ids cannot name.
    public static func actionID(of index: Int, in project: Project) -> String? {
        guard project.tracks.indices.contains(index) else { return nil }
        switch project.tracks[index].role {
        case .harmony: return index == track(for: .harmony, in: project) ? "chords" : nil
        case .drums: return index == track(for: .drums, in: project) ? "drums" : nil
        case .bass: return index == track(for: .bass, in: project) ? "bass" : nil
        case .melody:
            if index == track(for: .bass, in: project) { return "bass" }
            let all = project.tracks.indices.filter { project.tracks[$0].role == .melody }
            return all.firstIndex(of: index).map { "melody \($0 + 1)" }
        }
    }

    /// Every nameable track as (id, index), chords first.
    static func roleNames(_ project: Project) -> [(String, Int)] {
        project.tracks.indices.compactMap { index in actionID(of: index, in: project).map { ($0, index) } }
    }
}

/// 68 · A track that plays a recorded stand-in (`standIn`) until the pack of the instrument Claude
/// chose (`wanted`) is installed. The app downloads the pack and then calls `apply`.
public struct PackUpgrade: Codable, Equatable, Hashable, Sendable {
    public var trackID: UUID
    public var standIn: String
    public var wanted: String
    public var packID: String
    public init(trackID: UUID, standIn: String, wanted: String, packID: String) {
        self.trackID = trackID; self.standIn = standIn; self.wanted = wanted; self.packID = packID
    }

    /// Puts the chosen instruments back on the tracks whose packs now play, where the track still
    /// plays the stand-in and is not locked (a musician's own change stays). Returns the upgrades done.
    @discardableResult
    public static func apply(_ upgrades: [PackUpgrade], playing packs: Set<String>, to project: inout Project) -> [PackUpgrade] {
        var done: [PackUpgrade] = []
        let before = project
        for upgrade in upgrades where packs.contains(upgrade.packID) {
            // The track by id; a song copied into a new project (Whole song) has new ids, so there
            // every track still on the stand-in takes the chosen instrument.
            let byID = project.tracks.indices.filter { project.tracks[$0].id == upgrade.trackID }
            let indices = byID.isEmpty ? project.tracks.indices.filter { project.tracks[$0].studioSound == upgrade.standIn } : byID
            var changed = false
            for index in indices where project.tracks[index].studioSound == upgrade.standIn && project.tracks[index].locked != true {
                project.tracks[index].studioSound = upgrade.wanted
                changed = true
            }
            if changed { done.append(upgrade) }
        }
        // 84: the instrument the app chose for its own track, not one the musician picked.
        if !done.isEmpty, before.appMusic != nil { AppMusic.record(&project, since: before) }
        return done
    }
}
