import Foundation

// MARK: - 65 · Chord progressions by style
//
// A musician tester heard "roughly the same chords" whatever style he asked for. The planners on
// this iPhone wrote one progression family for every request (I–V–vi–IV in major, i–VI–III–VII in
// minor, picked by part role only), and "another version" changed the beat but never the chords.
// This library gives each style family its own idiomatic progressions, a different one for the
// verse, the chorus and the bridge, chosen by the request's words and the variation: different
// requests differ, "Try again" moves on, and the same request gives the same answer (tests).

public enum StyleHarmony {
    /// Families of styles that share their harmony.
    public enum Family: String, CaseIterable, Sendable {
        case pop, rock, jazz, bossa, blues, funk, soul, flamenco, reggae, ambient, lofi, synthwave, electronic, hipHop, chanson, latin, folk, cinematic
        /// 66 · Modal vamps of modern British, minimalist, spiritual and Nordic jazz (Portico Quartet,
        /// GoGo Penguin, Mammal Hands): long minor ninths, Lydian colours, bVI–bVII lifts, no ii–V–I.
        /// No word reaches it here; `MusicStyleProfile` chooses it for those sub-families.
        case modal

        /// The mode a song of this family takes when nothing else says (nil: either).
        public var usualMinor: Bool? {
            switch self {
            case .flamenco, .chanson, .hipHop, .synthwave, .electronic, .cinematic, .funk, .modal: true
            case .blues, .reggae, .folk, .bossa: false
            case .pop, .rock, .jazz, .soul, .ambient, .lofi, .latin: nil
            }
        }
    }

    /// The kinds of part the library writes for.
    public enum PartKind: Sendable { case intro, verse, prechorus, chorus, bridge, outro }

    /// One chord of a progression and how long it sounds.
    public struct Step: Equatable, Sendable {
        public var chord: Chord
        public var beats: Int
        public init(_ chord: Chord, beats: Int) { self.chord = chord; self.beats = beats }
    }

    /// A song's harmony in its key: a progression for each kind of part.
    public struct Song: Equatable, Sendable {
        public var family: Family
        /// Which of the family's progressions it is (for tests and explanations).
        public var index: Int
        public var verse: [Step], prechorus: [Step], chorus: [Step], bridge: [Step], intro: [Step], outro: [Step]

        public func steps(_ kind: PartKind) -> [Step] {
            switch kind {
            case .intro: intro
            case .verse: verse
            case .prechorus: prechorus
            case .chorus: chorus
            case .bridge: bridge
            case .outro: outro
            }
        }

        /// The chords of a part fitted to its bars, as a plan writes them.
        public func plan(_ kind: PartKind, bars: Int) -> [BackingPlan.ChordStep] {
            StyleHarmony.fit(steps(kind), beats: max(1, bars) * 4).map { BackingPlan.ChordStep(symbol: ClaudeBacking.symbol($0.chord), beats: $0.beats) }
        }

        /// The chords of a part fitted to its bars, as the chord track holds them.
        public func slots(_ kind: PartKind, bars: Int) -> [BackingEditor.ChordSlot] {
            StyleHarmony.fit(steps(kind), beats: max(1, bars) * 4).map { BackingEditor.ChordSlot($0.chord, beats: $0.beats) }
        }
    }

    // MARK: Choosing

    /// The family a request's words name (English or Russian), else the family of the genre they
    /// point to, else nil.
    public static func family(for text: String) -> Family? {
        let words = RulesBackingComposer.positiveGenreWords(text)
        guard !words.isEmpty else { return nil }
        for (family, keys) in styleWords where keys.contains(where: { includes(words, key: $0) }) { return family }
        return RulesBackingComposer.genre(for: text).map(family(for:))
    }

    /// The family whose harmony a genre's beats usually carry.
    public static func family(for genre: BeatPreset.Genre) -> Family {
        switch genre {
        case .acoustic: .folk
        case .lofi: .lofi
        case .house, .techno, .garage, .electro, .dnb, .bass, .jersey, .chiptune: .electronic
        case .jazz: .jazz
        case .funk, .afro: .funk
        case .rnb: .soul
        case .pop: .pop
        case .rock: .rock
        case .trap, .drill, .phonk, .boomBap, .westCoast: .hipHop
        case .reggaeton: .latin
        case .synthwave: .synthwave
        case .world: .ambient
        }
    }

    /// The family of a request for a song: its words, else the song's handpan (ambient), else the
    /// genre given, else pop.
    public static func family(request: String, project: Project, genre: BeatPreset.Genre? = nil) -> Family {
        if let named = family(for: request) { return named }
        if project.scale?.layout != nil { return .ambient }
        return genre.map(family(for:)) ?? .pop
    }

    /// The kind of part a name stands for ("Pre-chorus", «Предприпев», "Build-up": the lift).
    public static func kind(of name: String) -> PartKind {
        let text = name.lowercased()
        if text.hasPrefix("pre") || text.contains("prechorus") || text.contains("pre-") || text.contains("пред") || text.contains("build") || text.contains("lift") {
            return .prechorus
        }
        switch RulesBackingComposer.role(of: name) {
        case .intro: return .intro
        case .verse: return .verse
        case .chorus: return .chorus
        case .bridge: return .bridge
        case .outro: return .outro
        }
    }

    /// The kind of part for a whole-song role (intro, verse, prechorus, chorus, bridge, solo, outro).
    public static func kind(role: String) -> PartKind {
        switch role {
        case "intro": .intro
        case "prechorus": .prechorus
        case "chorus": .chorus
        case "bridge": .bridge
        case "outro": .outro
        default: .verse
        }
    }

    /// A stable number from a request's words (case, punctuation and ё do not matter).
    public static func seed(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in RulesBackingComposer.genreWords(text).joined(separator: " ").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        // A final mix so that nearby texts land on different progressions.
        hash = (hash ^ (hash >> 30)) &* 0xbf58_476d_1ce4_e5b9
        hash = (hash ^ (hash >> 27)) &* 0x94d0_49bb_1331_11eb
        return hash ^ (hash >> 31)
    }

    /// The song's harmony: one of the family's progressions in the song's mode, picked by `seed`;
    /// each variation moves on to the next one. In a song with a scale (a handpan) the chords keep
    /// to it: progressions whose roots the scale has come first, and every chord is moved into the
    /// scale (`ScaleChords.nearest`). `verseBars` prefers progressions that fill a verse of that
    /// length evenly (a 12-bar blues for 12 bars, an 8-bar blues for 8).
    public static func song(_ family: Family, project: Project, seed: UInt64, variation: Int, verseBars: Int? = nil) -> Song {
        let all = entries[family] ?? []
        var pool = all.filter { $0.minor == project.minor }
        // A family without this mode plays in the relative key (flamenco in C major on A).
        var shift = 0
        if pool.isEmpty { pool = all; shift = project.minor ? 3 : 9 }
        if project.scale != nil {
            let fitting = pool.filter { entry in entry.roots.allSatisfy { project.pitchClasses.contains((project.keyRoot + shift + $0) % 12) } }
            if !fitting.isEmpty { pool = fitting }
        }
        if let bars = verseBars, bars > 0 {
            let even = pool.filter { bars * 4 % max(1, beats($0.verse)) == 0 }
            if !even.isEmpty { pool = even }
        }
        guard !pool.isEmpty else { return fallback(family, project: project) }
        let start = Int(seed % UInt64(pool.count)) + max(0, variation)
        var first: Song?
        for offset in 0..<pool.count {
            let entry = pool[(start + offset) % pool.count]
            let song = build(entry, family: family, index: all.firstIndex(of: entry) ?? 0, project: project, shift: shift)
            // A scale can fold the chorus onto the verse; then the next progression is tried.
            if chords(song.verse) != chords(song.chorus) { return song }
            if first == nil { first = song }
        }
        return first ?? fallback(family, project: project)
    }

    /// The song's harmony for a request (its words choose the family and the progression).
    public static func song(request: String, project: Project, genre: BeatPreset.Genre? = nil, variation: Int, verseBars: Int? = nil) -> Song {
        song(family(request: request, project: project, genre: genre), project: project, seed: seed(request), variation: variation, verseBars: verseBars)
    }

    /// The four-bar progression the local sketcher plays for a style (one chord per bar, as degrees
    /// and qualities above the key root), picked by `pick`; `part: .chorus` gives the same
    /// harmony's chorus (a quick track's second section).
    static func sketchBars(_ style: SketchStyle, minor: Bool, pick: Int, part: PartKind = .verse) -> [(Int, Quality)] {
        let (pool, shift) = sketchPool(style, minor: minor)
        guard !pool.isEmpty else { return [(0, minor ? .minor : .major)] }
        let entry = pool[((pick % pool.count) + pool.count) % pool.count]
        let tokens = switch part { case .chorus: entry.chorus; case .bridge: entry.bridge; case .prechorus: entry.lift; default: entry.verse }
        // The chord sounding on each downbeat.
        var bars: [(Int, Quality)] = []
        var beat = 0
        for token in tokens {
            let end = beat + token.beats
            while bars.count * 4 < end { bars.append(((token.degree + shift) % 12, token.quality)) }
            beat = end
        }
        return bars.isEmpty ? [(0, minor ? .minor : .major)] : bars
    }

    /// How many sketch progressions a style has in a mode (the sketcher's seed picks one).
    static func sketchCount(_ style: SketchStyle, minor: Bool) -> Int { max(1, sketchPool(style, minor: minor).entries.count) }

    /// 66 · The four-bar (or longer) progression of a family the sketcher plays, one chord a bar
    /// (a style profile's modal vamp for the track builder), picked by `pick`.
    static func sketchBars(family: Family, minor: Bool, pick: Int) -> [(Int, Quality)] {
        let all = (entries[family] ?? []).filter { $0.verse.allSatisfy { $0.beats % 4 == 0 } }
        let matching = all.filter { $0.minor == minor }
        let pool = matching.isEmpty ? all : matching
        let shift = matching.isEmpty ? (minor ? 3 : 9) : 0
        guard !pool.isEmpty else { return [(0, minor ? .minor : .major)] }
        let entry = pool[((pick % pool.count) + pool.count) % pool.count]
        var bars: [(Int, Quality)] = []
        var beat = 0
        for token in entry.verse {
            let end = beat + token.beats
            while bars.count * 4 < end { bars.append(((token.degree + shift) % 12, token.quality)) }
            beat = end
        }
        return bars.isEmpty ? [(0, minor ? .minor : .major)] : bars
    }

    /// The verses the sketcher can play for a style in a mode: whole-bar chords only (it writes one
    /// chord a bar), in the relative key when the family has none in this mode.
    static func sketchPool(_ style: SketchStyle, minor: Bool) -> (entries: [Entry], shift: Int) {
        let family: Family = switch style { case .house: .electronic; case .hipHop: .hipHop; case .jazz: .jazz }
        let all = (entries[family] ?? []).filter { $0.verse.allSatisfy { $0.beats % 4 == 0 } }
        let matching = all.filter { $0.minor == minor }
        return matching.isEmpty ? (all, minor ? 3 : 9) : (matching, 0)
    }

    // MARK: Fitting

    /// Steps that fill `beats` evenly: a loop longer than the part is compressed (halved while it
    /// can be) or cut; a loop that does not divide the part stretches its last chord, so a plan
    /// written here never needs a repair.
    public static func fit(_ steps: [Step], beats total: Int) -> [Step] {
        var steps = steps.filter { $0.beats > 0 }
        guard !steps.isEmpty, total > 0 else { return steps }
        var loop = beats(steps)
        while loop > total, steps.allSatisfy({ $0.beats >= 2 && $0.beats % 2 == 0 }) {
            steps = steps.map { Step($0.chord, beats: $0.beats / 2) }
            loop /= 2
        }
        if loop > total {
            var kept: [Step] = [], used = 0
            for step in steps where used < total {
                kept.append(Step(step.chord, beats: min(step.beats, total - used)))
                used += kept[kept.count - 1].beats
            }
            return kept
        }
        if total % loop != 0 {
            let target = (loop...total).first { total % $0 == 0 } ?? total
            steps[steps.count - 1].beats += target - loop
        }
        return steps
    }

    // MARK: Building

    struct Token: Equatable, Sendable {
        var degree: Int
        var quality: Quality
        var beats: Int
    }

    struct Entry: Equatable, Sendable {
        var minor: Bool
        var verse: [Token], chorus: [Token], bridge: [Token], lift: [Token]
        /// Every root (semitones above the key) the progression uses.
        var roots: Set<Int> { Set((verse + chorus + bridge).map(\.degree)) }
    }

    static func beats(_ tokens: [Token]) -> Int { tokens.reduce(0) { $0 + $1.beats } }
    static func beats(_ steps: [Step]) -> Int { steps.reduce(0) { $0 + $1.beats } }
    static func chords(_ steps: [Step]) -> [String] { steps.map(\.chord.symbol) }

    static func build(_ entry: Entry, family: Family, index: Int, project: Project, shift: Int) -> Song {
        func steps(_ tokens: [Token]) -> [Step] {
            tokens.map { token in
                let chord = Chord(root: (project.keyRoot + shift + token.degree) % 12, quality: token.quality)
                return Step(ScaleChords.nearest(chord, in: project), beats: token.beats)
            }
        }
        let verse = steps(entry.verse), chorus = steps(entry.chorus), bridge = steps(entry.bridge), lift = steps(entry.lift)
        // The home chord in the progression's own colour (Imaj7, i9, I7…), else the plain triad.
        let home = (entry.verse + entry.chorus).first { $0.degree == 0 }
            .map { steps([$0])[0].chord } ?? ScaleChords.nearest(Chord(root: (project.keyRoot + shift) % 12, quality: entry.minor ? .minor : .major), in: project)
        // Intro: the verse's first two chords, slowly; outro: the chorus's last move away from home, then home.
        var opening: [Chord] = []
        for step in verse where !opening.contains(step.chord) && opening.count < 2 { opening.append(step.chord) }
        let away = chorus.reversed().first { $0.chord.root != home.root }?.chord ?? verse.first { $0.chord.root != home.root }?.chord
        let intro = opening.map { Step($0, beats: 8) }
        let outro = ([away].compactMap { $0 } + [home]).map { Step($0, beats: 8) }
        return Song(family: family, index: index, verse: verse, prechorus: lift, chorus: chorus, bridge: bridge, intro: intro, outro: outro)
    }

    /// Only when a family has no progressions at all (never with the tables below).
    static func fallback(_ family: Family, project: Project) -> Song {
        let chords = (project.minor ? [0, 5, 2, 6] : [0, 4, 5, 3]).map { Step(ScaleChords.degree($0, in: project), beats: 4) }
        return Song(family: family, index: 0, verse: chords, prechorus: Array(chords.suffix(2)), chorus: Array(chords.reversed()), bridge: chords,
                    intro: Array(chords.prefix(2)).map { Step($0.chord, beats: 8) }, outro: [Step(chords[0].chord, beats: 8)])
    }

    // MARK: Words

    /// Style words per family, most specific first. A key's last word of three letters or more may
    /// start a longer word («джазовый», "chillout") unless it is in `wholeWords`.
    static let styleWords: [(Family, [String])] = [
        (.soul, ["soul", "соул", "неосоул", "r&b", "rnb", "ритм н блюз", "ритм энд блюз", "gospel", "госпел", "motown"]),
        (.chanson, ["chanson", "шансон", "bard", "бард", "бардовск", "авторск", "романс", "дворов", "блатн", "цыган"]),
        (.bossa, ["bossa", "босса", "босанов", "samba", "самба"]),
        (.flamenco, ["flamenco", "фламенко", "spanish", "испанск", "andalus", "андалус"]),
        (.reggae, ["reggae", "регги", "рэгги", "ska", "ска", "dub", "даб", "dancehall", "дэнсхолл", "rocksteady"]),
        (.blues, ["blues", "блюз", "boogie", "буги"]),
        (.lofi, ["lofi", "lo fi", "лофи", "лоуфай", "лоу фай", "chillhop", "чиллхоп", "chill", "чилл", "чил"]),
        (.jazz, ["jazz", "джаз", "swing", "свинг", "bebop", "бибоп", "бебоп", "эстрадный оркестр"]),
        (.funk, ["funk", "фанк", "disco", "диско", "afrobeat", "афробит"]),
        (.synthwave, ["synthwave", "синтвейв", "retrowave", "ретровейв", "outrun", "vaporwave", "вейпорвейв", "synthpop", "синтипоп", "80s", "80 х", "восьмидесят"]),
        (.hipHop, ["hip hop", "хип хоп", "хипхоп", "rap", "рэп", "trap", "трэп", "треп", "drill", "дрилл", "boom bap", "бум бэп", "phonk", "фонк", "grime"]),
        (.electronic, ["house", "хаус", "techno", "техно", "trance", "транс", "edm", "eurodance", "евродэнс", "garage", "гараж", "dnb", "drum and bass",
                       "драм н бейс", "драм энд бейс", "dubstep", "дабстеп", "electro", "электро", "club", "клуб", "dance", "танц"]),
        (.latin, ["latin", "латин", "salsa", "сальса", "reggaeton", "реггетон", "cumbia", "кумбия", "bachata", "бачата", "tango", "танго"]),
        (.cinematic, ["cinematic", "кинематограф", "film", "фильм", "кино", "epic", "эпик", "эпич", "orchestral", "оркестров", "trailer", "трейлер",
                      "soundtrack", "саундтрек"]),
        (.ambient, ["ambient", "эмбиент", "эмбиэнт", "drone", "дроун", "meditat", "медитат", "медитац", "handpan", "hand pan", "хэндпан", "хендпан", "хэнд пан", "ханг", "hang", "hangdrum", "new age",
                    "нью эйдж", "space", "космич", "yoga", "йога", "relax", "релакс"]),
        (.folk, ["folk", "фолк", "country", "кантри", "bluegrass", "блюграсс", "acoustic", "акуст", "celtic", "кельт", "irish", "ирланд"]),
        (.rock, ["rock", "рок", "punk", "панк", "metal", "метал", "grunge", "гранж", "alternative", "альтернатив"]),
        (.pop, ["pop", "поп", "попс", "ballad", "баллад"]),
        // 84: beside a named style an orchestra leaves it its chords and its drums («рок с оркестром»); alone it is its own music.
        (.cinematic, ["orchestra", "оркестр", "symphon", "симфон", "brass band", "wind band", "marching band", "military band", "брасс бэнд"]),
    ]

    /// Keys only a whole word matches ("skate" is no ska, «сказка» no ska, «трансформер» no trance).
    static let wholeWords: Set<String> = ["ska", "ска", "dub", "даб", "rap", "транс", "drill", "чил", "club", "клуб", "кино", "hang", "pop", "поп",
                                          "space", "film", "trap", "трэп", "треп", "edm", "dnb", "rnb", "bard", "бард", "рок", "rock", "folk", "фолк"]

    static func includes(_ words: [String], key: String) -> Bool {
        let parts = RulesBackingComposer.genreWords(key)
        guard !parts.isEmpty, words.count >= parts.count else { return false }
        for start in 0...(words.count - parts.count) {
            let fits = parts.indices.allSatisfy { offset in
                let word = words[start + offset], part = parts[offset]
                if word == part { return true }
                return offset == parts.count - 1 && part.count >= 3 && !wholeWords.contains(part) && word.hasPrefix(part)
            }
            if fits { return true }
        }
        return false
    }

    // MARK: Progressions
    //
    // One line per song harmony: "M|" (major key) or "m|" (minor key), then the verse, the chorus
    // and the bridge. Roman numerals count from the key root on the major scale (b and # move them);
    // upper case builds on a major triad (I, I7, Imaj7, I9, I13, I6, I69, Iadd9, Isus2, Isus4, I7sus4,
    // I9sus4, I7b9, I7#9, I+, Imaj7#11), lower case on a minor one (i, i7, i9, i11, i6, iadd9, io,
    // io7, ih7 = m7b5, imaj7). A chord lasts a bar; "*n" makes it n bars, ":n" n beats.

    static let table: [Family: (lift: (major: String, minor: String), lines: [String])] = [
        .pop: (("IV V", "bVI bVII"), [
            "M| I V vi IV | vi IV I V | ii iii IV V",
            "M| I iii IV V | IV V iii vi | vi iii IV V",
            "M| vi IV I V | I V IV IV | iii vi ii V",
            "M| I IV vi V | IV I ii V | bVI bVII I I",
            "M| Imaj7 iii7 vi7 IVmaj7 | IV V I vi | ii7 V7 iii7 vi7",
            "M| I Isus4 IV I | vi V IV I | IV iv I I",
            "m| i bVI bIII bVII | bVI bVII i i | iv i bVI V",
            "m| i iv bVI bVII | bIII bVII iv bVI | bVI bVII bIII V",
            "m| i bVII bVI bVII | bIII bVII i bVI | iv v bVI bVII",
            "m| i v bVI iv | bVI bIII bVII i | iv bVII bIII bVI",
            "m| i bIII bVII iv | bVI bIII bVII bVII | iv i iv V",
            "m| i iv v i | bVI bVII bIII bIII | iv bVI bVII V",
        ]),
        .rock: (("IV V", "bVI bVII"), [
            "M| I bVII IV I | IV V I I | bVI bVII I I",
            "M| I IV I V | IV I V V | vi IV V V",
            "M| I V IV IV | bVII IV I I | vi V IV V",
            "M| I bIII IV I | bVI bVII I I | IV bVII bIII bVI",
            "M| I I bVII IV | IV I bVII V | ii IV V V",
            "M| Isus4 I IV IV | V IV I I | bVII bVII IV IV",
            "m| i bVII bVI bVII | bVI bVII i i | iv bVI bVII V",
            "m| i bIII bVII iv | bVI bIII bVII i | bVI bVII V V",
            "m| i i bVI bVII | bIII bVII bVI bVII | iv v bVI V",
            "m| i bVI bVII i | bIII bVII i i | bII bVII i i",
            "m| i iv bVII bIII | bVI iv bVII i | v bVI v bVII",
            "m| i bVII i bVI | i bVII bVI V | iv iv bVI bVII",
        ]),
        .jazz: (("ii7 V7", "iih7 V7b9"), [
            "M| ii7 V7 Imaj7 VI7 | Imaj7 vi7 ii7 V7 | IVmaj7 iv7 iii7 VI7",
            "M| Imaj7 VI7 ii7 V7 | iii7 VI7 ii7 V7 | III7*2 VI7*2 II7*2 V7*2",
            "M| Imaj9 IV9 iii7 VI7b9 | ii9 V13 Imaj9 Imaj9 | vi7 II7 ii7 V7",
            "M| ii7:2 V7:2 Imaj7 ii7:2 V7:2 Imaj7 | iii7 VI7 ii7 V7 | iv7 bVII7 Imaj7 Imaj7",
            "M| Imaj7 biiio7 ii7 V7 | IVmaj7 #ivh7 iii7 VI7 | ii7 bII7 Imaj7 Imaj7",
            "M| ii7 V7 Imaj7 IVmaj7 | viih7 III7 vi7 vi7 | ii7 V7 iii7 VI7",
            "m| iih7 V7b9 i7 i7 | iv7 bVII7 bIIImaj7 bVImaj7 | iih7 V7b9 i6 i6",
            "m| i7 iv7 bVII7 bIIImaj7 | bVImaj7 iih7 V7b9 i7 | bVImaj7 bII7 i7 i7",
            "m| i6 i6 iih7 V7b9 | iv7 V7b9 i6 bVI7 | iih7 V7 i7 IV7",
            "m| i7*2 iv7*2 | bii7*2 i7*2 | iih7*2 V7#9*2",
            "m| i7 bVI7 iih7 V7b9 | iv7 bVII7 bIIImaj7 bVImaj7 | iih7 V7b9 i7 i7",
            "m| i7 i6 iv7 bVII7 | bIIImaj7 bVImaj7 iih7 V7b9 | iv9 V7#9 i9 i9",
        ]),
        .bossa: (("ii7 V7", "iih7 V7b9"), [
            "M| Imaj7*2 II7*2 | ii7 bII7 Imaj7 Imaj7 | iv7 bVII7 iii7 VI7",
            "M| Imaj7 VI7b9 ii7 V7 | iii7 VI7b9 ii9 bII7 | IVmaj7 iv6 iii7 biiio7",
            "M| Imaj9 bVII9 IVmaj7 iv6 | ii9 V13 Imaj9 VI7b9 | II7*2 ii7 V7",
            "M| Imaj7 #ivh7 IV6 iv6 | iii7 VI7b9 ii7 V7 | bIIImaj7 bVImaj7 bIImaj7 V7",
            "m| i7*2 iv7*2 | iih7 V7b9 i7*2 | biii7 bVI7 bIImaj7*2",
            "m| i6 iih7 V7b9 i6 | iv7 bVII7 bIIImaj7 bVImaj7 | iih7 V7b9 i6 i6",
            "m| i7 bII7 i7 bII7 | iv7 bVII9 bIIImaj7 bVImaj7 | iih7 V7#9 i7 i7",
        ]),
        .blues: (("IV7 V7", "iv7 V7"), [
            "M| I7*4 IV7*2 I7*2 V7 IV7 I7 V7 | I7 IV7 I7*2 IV7*2 I7*2 V7 IV7 I7 V7 | IV7*2 I7*2 IV7*2 V7*2",
            "M| I9 IV9 I9*2 IV9*2 I9*2 V9 IV9 I9 V9 | I7*4 IV7*2 I7*2 V7*2 I7 V7 | IV9*2 I9*2 II7*2 V7*2",
            "M| I7 IV7 I7 v7:2 I7:2 IV7 #ivo7 I7 VI7 ii7 V7 I7:2 VI7:2 ii7:2 V7:2 | I7*4 IV7*2 I7*2 ii7 V7 I7 V7 | IV7*2 #ivo7*2 I7 VI7 ii7 V7",
            "M| I7 V7 IV7 IV7 I7 V7 I7 V7 | I7 I7 IV7 iv6 I7 V7 I7 V7 | IV7 IV7 I7 I7 II7 II7 V7 V7",
            "M| I7*2 IV7*2 I7 V7 I7 V7 | I7 IV7 I7 I7 V7 IV7 I7 V7 | VI7*2 II7*2 V7*2 I7 V7",
            "M| I9 IV9 I9 VI7 ii7 V7 I9 V7 | I9 IV9 I9 I9 IV9 #ivo7 I9 V7 | IV7 #ivo7 I7 VI7 II7 V7 I7 V7",
            "m| i7*4 iv7*2 i7*2 bVI7 V7 i7 V7 | i7 iv7 i7*2 iv7*2 i7*2 bVI7 V7#9 i7 V7#9 | iv7*2 i7*2 bVI7*2 V7*2",
            "m| i7*2 iv7*2 i7 V7 i7 V7 | i7 iv7 i7 i7 bVI7 V7 i7 V7 | bVI7*2 V7*2 iv7 iv7 bVI7 V7",
            "m| i9*4 iv9*2 i9*2 bVI9 V7#9 i9 V7#9 | i9 iv9 i9*2 iv9*2 i9 bIII7 iih7 V7#9 i9 V7#9 | bVI9*2 V7#9*2 iv9*2 V7#9*2",
            "m| i7 iv7 i7*2 iv7*2 i7*2 iih7 V7 i7 V7 | i7*4 iv7*2 i7*2 V7 iv7 i7 V7 | iv7*2 bIII7*2 iih7*2 V7*2",
            "m| i7*2 i7*2 iv7*2 i7*2 V7 iv7 i7*2 | i7 iv7 i7 i7 iv7*2 i7 bVI7 iih7 V7 i7 V7 | bVI7*2 i7*2 iih7*2 V7*2",
            "m| i6*4 iv7*2 i6*2 bVI7 V7 i6 V7 | i6 V7 i6*2 iv7 bVII7 i6*2 bVI7 V7 i6 V7 | iv7*2 i6*2 bVI7*2 V7*2",
            "m| i7 V7 i7 i7 iv7 iv7 i7 V7 | iv7*2 i7*2 bVI7 V7 i7 V7 | bIII7*2 bVI7*2 iih7 V7 i7 V7",
        ]),
        .funk: (("IV9 V9", "iv9 V7#9"), [
            "M| I9*4 | IV9*2 I9*2 | bVII9*2 IV9*2",
            "M| I7#9*2 IV9*2 | bIII9 IV9 I7#9 I7#9 | ii7 V9 ii7 V9",
            "M| I9 bVII9 I9 bVII9 | IV9*2 I9*2 | bVI9 bVII9 I9 I9",
            "m| i7*4 | i7*2 IV9*2 | bVI7*2 V7#9*2",
            "m| i7 IV9 i7 IV9 | bVII9*2 i7*2 | bVI9 V7#9 bVI9 V7#9",
            "m| i11*2 bVII9*2 | iv9*2 i11*2 | bVImaj7 bVII9 i11 i11",
            "m| i9*4 | iv9*2 bVII9*2 | bIII7 bII7 i9 i9",
            "m| i9 bIII9 IV9 i9 | iv9 bVII9 bIIImaj7 bVImaj7 | iih7 V7#9 i9 i9",
            "m| i7 iv9 bVII9 bIIImaj7 | bVImaj7 bVII9 i7 i7 | iv7 V7#9 i7 i7",
        ]),
        .soul: (("ii9 V9sus4", "iv9 V7#9"), [
            "M| IVmaj7 iii7 ii7 Imaj7 | IVmaj9 V7sus4 iii7 vi9 | bVImaj7 bVII9 Imaj7 Imaj7",
            "M| Imaj9 vi9 ii9 V9sus4 | IVmaj7 V7sus4 iii7 VI7b9 | ii9 iii7 IVmaj7 V7sus4",
            "M| I IV I IV | vi ii V I | IV iv I VI7",
            "M| ii9 V13 Imaj9 VI7b9 | ii9 V13 iii7 VI7 | IVmaj7 #ivo7 Imaj7 VI7",
            "M| Imaj7 IVmaj7 iii7 vi7 | ii7 V7sus4 Imaj7 Imaj7 | iv7 bVII9 Imaj7 Imaj7",
            "M| I69 iii7 IVmaj9 V9sus4 | vi9 V13 IVmaj9 IVmaj9 | ii7 iii7 IVmaj7 bVII9",
            "m| i9 iv9 i9 iv9 | bVImaj7 V7#9 i9 i9 | bIIImaj7 bVImaj7 iih7 V7b9",
            "m| i7 bVII9 bVImaj7 V7#9 | iv7 bVII9 bIIImaj7 bVImaj7 | iih7 V7b9 i7 i7",
            "m| i9*2 bVII9*2 | bVImaj7*2 V7#9*2 | iv9 bVII13 bIIImaj9 V7#9",
            "m| i11 iv9 bVImaj7 V7sus4 | bIIImaj7 bVImaj7 iv9 V7#9 | bVImaj7 bVII9 i11 i11",
        ]),
        .flamenco: (("bVI V", "bVI V"), [
            "m| i bVII bVI V | iv bVII bIII bVI | bII bII V V",
            "m| V bVI bVII bVI | i bVII bVI V | iv V bVI V",
            "m| i iv V7 i | bVI bII V7 V7 | iv i V7 i",
            "m| iv i bII V | bVI V bVI V | i bVII bVI V",
            "m| i bII i bII | bVII bVI V V | iv bVI bII V",
            "m| i bVII bVI V7 | bVI bVII i i | iv7 V7 bVI V7",
        ]),
        .reggae: (("IV V", "iv bVII"), [
            "M| I IV I IV | I V IV IV | vi IV V V",
            "M| I V vi IV | IV I V V | ii V ii V",
            "M| I ii I ii | IV V I I | IV IV I vi",
            "M| I vi IV V | ii V I I | IV iv I I",
            "m| i iv i iv | bVI bVII i i | iv iv v v",
            "m| i bVII i bVII | iv bVII i i | bVI bVII bIII bVI",
            "m| i7 iv7 i7 v7 | bVI bVII i i | iv7 v7 iv7 bVII",
        ]),
        .ambient: (("IVmaj7 Vsus4", "bVI bVIIsus4"), [
            "M| Imaj7*2 II*2 | Isus2*2 IVmaj7*2 | vi9*2 IVmaj7#11*2",
            "M| Isus2*4 | IVadd9*2 Isus2*2 | vi7*2 Vsus4*2",
            "M| Iadd9*2 vi7*2 | IVmaj9*2 Iadd9*2 | bVIImaj7*2 IVadd9*2",
            "M| I*2 bVII*2 | IV*2 I*2 | ii7*2 IVsus2*2",
            "M| Imaj9*4 | IVmaj9*4 | vi9*2 Vsus4*2",
            "m| i9*2 IV*2 | bVII*2 i9*2 | bVImaj7*2 bVIIsus2*2",
            "m| i*4 | bVI*2 bVII*2 | iv9*2 i*2",
            "m| i*2 bVII*2 | bVI*2 bVII*2 | iv7*2 bIIImaj7*2",
            "m| iadd9*2 bIIImaj7*2 | bVImaj7*2 bVIIsus2*2 | iv9*2 i9*2",
            "m| i*2 bII*2 | bVII*2 i*2 | iv*2 bII*2",
            "m| i9*4 | iv9*4 | bVImaj9*2 bVIIsus4*2",
            "m| i9*2 bIIImaj7*2 | bVII*2 i9*2 | v7*2 bVIIsus2*2",
        ]),
        .lofi: (("ii9 V13", "iv9 V7b9"), [
            "M| Imaj7 vi7 ii7 V7 | IVmaj7 iii7 ii7 Imaj7 | iv7 bVII9 Imaj7 VI7b9",
            "M| IVmaj7 III7 vi7 I7 | ii7 V9 Imaj7 VI7 | IVmaj7 iv6 iii7 VI7",
            "M| Imaj9 IVmaj9 Imaj9 IVmaj9 | iii7 vi7 ii9 V13 | IVmaj7 V7sus4 iii7 vi7",
            "M| ii9 V13 Imaj9 Imaj9 | IVmaj7 iv7 iii7 VI7b9 | ii9 bII7 Imaj7 Imaj7",
            "M| Imaj7 iii7 IVmaj7 iv6 | ii7 V7 iii7 VI7 | bVImaj7 bVII9 Imaj7 Imaj7",
            "M| vi9 ii9 V13 Imaj9 | IVmaj9 iii7 vi9 vi9 | ii9 V9sus4 Imaj7 Imaj7",
            "m| i9 iv9 bVII9 bIIImaj7 | bVImaj7 iih7 V7b9 i9 | iv9 v7 bVImaj7 bVII9",
            "m| i7 iv7 i7 iv7 | bVImaj7 bVII7 i7 i7 | bIIImaj7 bVImaj7 iih7 V7b9",
            "m| iv9 bVII13 bIIImaj9 bVImaj7 | iih7 V7#9 i9 i9 | bVImaj7 V7b9 i9 iv9",
            "m| i9 bVImaj7 iv9 V7b9 | bIIImaj7 bVII9 iv9 iv9 | bVImaj7 bVII9 i9 i9",
            "m| i11*2 iv9*2 | bVImaj7*2 V7#9*2 | bIIImaj7 bVII9 bVImaj7 iih7",
            "m| i7 i6 bVImaj7 V7 | iv9 bVII9 bIIImaj7 bIIImaj7 | iih7 V7b9 i7 iv7",
        ]),
        .synthwave: (("IV V", "bVI bVII"), [
            "M| vi IV I V | IV V vi vi | ii IV V V",
            "M| I V vi iii | IV I IV V | vi V IV V",
            "M| IVmaj7 V iii vi | IV V I I | ii iii IV V",
            "M| I bVII IV I | vi IV I V | bVI bVII I I",
            "m| i bVI bIII bVII | bVI bVII i i | iv bVI bVII bVII",
            "m| i bVII bVI bVII | bIII bVII bVI bVI | iv v bVI bVII",
            "m| i bVI iv bVII | bIII bVII bVI V | bVI bVI bVII bVII",
            "m| i iv bVI bVII | bVI bIII bVII i | iv iv bVI V",
            "m| iadd9 bVImaj7 bIII bVII | bVI bVII bIII i | iv7 bVImaj7 bVII bVII",
            "m| i bIII bVI bVII | iv bVI bIII bVII | bVI bVII i i",
        ]),
        .electronic: (("IV Vsus4", "bVI bVIIsus4"), [
            "M| I V vi IV | vi IV I V | ii IV V V",
            "M| Imaj7 IVmaj7 Imaj7 IVmaj7 | vi7 IVmaj7 I V | ii7 iii7 IVmaj7 V",
            "M| vi IV I V | IV V vi vi | IV V iii vi",
            "M| Iadd9 iii7 vi7 IVmaj7 | IV I V vi | IVmaj7 IVmaj7 Vsus4 V",
            "m| i7*2 iv7*2 | bVImaj7 bVII i7 i7 | bIIImaj7*2 bVImaj7*2",
            "m| i9 bVII bVImaj7 bVII | bIII bVII i i | iv9 iv9 bVII9 bVII9",
            "m| i bVI bIII bVII | bVI bIII bVII bVII | iv i bVI bVII",
            "m| i*2 bVII*2 | bVI*2 bVII*2 | iv*2 v*2",
            "m| isus2 bVIadd9 bIIIadd9 bVIIsus4 | bVIadd9 bVII isus2 isus2 | ivadd9 ivadd9 bVIadd9 bVIIsus4",
            "m| i7 iv7 i7 bVII7 | bVImaj7 bVII7 i7 i7 | bIIImaj7 bVImaj7 iv7 bVII7",
        ]),
        .hipHop: (("ii7 V7", "bVI V"), [
            "M| IVmaj7 iii7 vi7 vi7 | ii7 V7 Imaj7 Imaj7 | IVmaj7 V iii vi",
            "M| Imaj7 IVmaj7 Imaj7 IVmaj7 | vi7 ii7 V7 V7 | IVmaj7 iii7 ii7 Imaj7",
            "M| I vi IV V | ii V I I | IV iv I I",
            "m| i*2 bVI*2 | iv*2 bVI*2 | bII*2 i*2",
            "m| i7 iv7 bVII7 bIIImaj7 | bVImaj7 iih7 V7 i7 | iv7 iv7 bVImaj7 V7b9",
            "m| i bVI bVII i | iv bVI V V | bVI bVII bIII bVI",
            "m| i iv i V | bVI iv i V | bII bVI i i",
            "m| i7*2 bVImaj7*2 | iv7*2 V7b9*2 | bIIImaj7 bVII7 bVImaj7 V7",
            "m| i bII i bVII | bVI V i i | iv bII bVI V",
        ]),
        .chanson: (("ii V7", "iv V7"), [
            "M| I IV V7 I | vi ii V7 I | III7 vi II7 V7",
            "M| I vi ii V7 | IV I V7 I | I7 IV iv I",
            "M| I I7 IV iv | I V7 I I | vi II7 V7 V7",
            "m| i iv V7 i | iv i V7 i | bVI bIII iv V7",
            "m| i iv bVII bIII | bVI iih7 V7 i | iv i V7 i",
            "m| i I7 iv iv | V7 V7 i i | bVI bIII V7 V7",
            "m| i V7 i iv | bVII bIII V7 i | iv i V7 i",
            "m| i bVI iv V7 | i iv V7 i | bIII bVII bVI V7",
            "m| i bVII bVI V7 | iv i V7 i | I7 iv bVII bIII",
        ]),
        .latin: (("IV V7", "iv V7"), [
            "M| I IV V7 IV | I IV V7 V7 | ii V7 I I",
            "M| I V7 V7 I | IV I V7 I | vi ii V7 V7",
            "M| ii7 V7 Imaj7 Imaj7 | IV V7 iii vi | ii V7 I I",
            "M| I vi ii V7 | IV V7 I I | vi iii IV V7",
            "M| IV I V7 I | I IV V7 I | iii vi ii V7",
            "M| I I IV V7 | vi ii V7 I | IV iv I V7",
            "M| Imaj7 vi7 ii7 V7 | IVmaj7 V7 iii7 vi7 | ii7 V7 Imaj7 VI7",
            "M| I ii V7 I | IV V7 vi vi | bVII IV I V7",
            "m| i bVI bIII bVII | bVI bVII i i | iv bVII bIII V7",
            "m| i iv V7 i | i iv bVII bIII | bVI V7 i i",
            "m| iv V7 i i | bVI bVII i i | iih7 V7 i V7",
            "m| i7 iv7 i7 iv7 | bVII7 bIIImaj7 bVImaj7 V7 | iih7 V7b9 i7 i7",
            "m| i V7 V7 i | iv i V7 i | bVI bIII iih7 V7",
            "m| i bVII bVI V7 | iv bVII bIII bVI | iih7 V7 i i",
            "m| i iv i V7 | bVI iv V7 i | bIII bVII iv V7",
            "m| i6 iih7 V7 i6 | iv6 i6 iih7 V7 | bVI7 V7 i6 i6",
        ]),
        .folk: (("IV V", "bVI bVII"), [
            "M| I IV I V | IV I V I | vi IV I V",
            "M| I I IV I | V IV I I | ii V I I",
            "M| I V vi IV | IV I V V | ii IV I V",
            "M| I iii IV I | vi V IV I | IV V vi V",
            "M| Isus2 IV I V | vi IV I V | II7 II7 IV V",
            "M| I IV vi V | IV V I I | vi iii IV V",
            "m| i bVII bVI bVII | bIII bVII i i | iv i bVII i",
            "m| i bVII i bVII | bIII bVII i i | bVI bIII bVII i",
            "m| i iv i bVII | bVI bVII i i | bIII bVII iv i",
            "m| i IV i IV | bIII bVII i i | bVI bVII i i",
        ]),
        .cinematic: (("IV V", "bVI V"), [
            "M| I bVI bVII I | IV bVI I I | vi IV bVII V",
            "M| I iii IV iv | I V vi IV | bVI bVII I I",
            "M| I V vi iii | IV I IV V | bVI bIII bVII IV",
            "M| Iadd9 V vi IV | IV V iii vi | ii IV bVI bVII",
            "M| I IV vi V | bVI bVII I I | iv I iv V",
            "M| I bIII IV I | bVI bIII bVII V | vi iii IV V",
            "M| vi IV I V | I V IV iv | ii vi IV V",
            "M| I II IV I | bVI IV I V | vi II IV V",
            "m| i bVI bIII bVII | iv bVI i bVII | bVI bVII bIII bIII",
            "m| i*2 bVI*2 | bIII*2 bVII*2 | iv*2 bVI*2",
            "m| i bVI iv V | bVI bVII i i | bII bII bVI V",
            "m| i bVII bVI V | bVI bIII bVII i | iv iv bVI V",
        ]),
        .modal: (("IVmaj7#11 Vsus4", "bVImaj7 bVIIsus4"), [
            "m| i9*2 IV*2 | bVImaj7*2 bVIIsus4*2 | iv9*2 i9*2",
            "m| i9*4 | bVImaj7*2 bVII*2 | bIIImaj7*2 iv9*2",
            "m| i9*2 bIIImaj7*2 | bVImaj7#11*2 bVII*2 | iv9*2 v7*2",
            "m| i9 i9 bII bII | bVII*2 i9*2 | ivadd9*2 bVImaj7*2",
            "m| iadd9*2 bVII*2 | bVImaj7*2 iv9*2 | bIIImaj7*2 i11*2",
            "M| Imaj7#11*2 II*2 | Imaj7#11*2 vi9*2 | IVmaj7*2 Vsus4*2",
            "M| Isus2*2 bVII*2 | IVadd9*2 Isus2*2 | vi9*2 IVmaj7*2",
            "M| Imaj9*2 iii7*2 | IVmaj7#11*2 Imaj9*2 | vi9*2 Vsus4*2",
        ]),
    ]

    /// The tables, read once. A line that does not read is left out (tests check that none is).
    static let entries: [Family: [Entry]] = {
        var result: [Family: [Entry]] = [:]
        for (family, value) in table {
            result[family] = value.lines.compactMap { entry($0, lift: value.lift) }
        }
        return result
    }()

    static func entry(_ line: String, lift: (major: String, minor: String)) -> Entry? {
        let fields = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count == 4, fields[0] == "M" || fields[0] == "m",
              let verse = progression(fields[1]), let chorus = progression(fields[2]), let bridge = progression(fields[3]) else { return nil }
        let minor = fields[0] == "m"
        guard let rise = progression(minor ? lift.minor : lift.major) else { return nil }
        return Entry(minor: minor, verse: verse, chorus: chorus, bridge: bridge, lift: rise)
    }

    /// "ii7 V7 Imaj7*2" as tokens; nil when a token does not read.
    static func progression(_ text: String) -> [Token]? {
        let tokens = text.split(separator: " ").map { token(String($0)) }
        guard !tokens.isEmpty, tokens.allSatisfy({ $0 != nil }) else { return nil }
        return tokens.compactMap { $0 }
    }

    static let numerals: [(String, Int)] = [("VII", 11), ("III", 4), ("IV", 5), ("VI", 9), ("II", 2), ("V", 7), ("I", 0)]
    static let majorQualities: [String: Quality] = [
        "": .major, "7": .seventh, "maj7": .maj7, "maj9": .maj9, "9": .ninth, "13": .thirteenth, "6": .sixth, "69": .sixNine, "add9": .add9,
        "sus2": .sus2, "sus4": .sus4, "7sus4": .sevenSus4, "9sus4": .nineSus4, "7b9": .flat9, "7#9": .sharp9, "+": .aug, "maj7#11": .major7Sharp11,
    ]
    static let minorQualities: [String: Quality] = [
        "": .minor, "7": .m7, "9": .m9, "11": .m11, "6": .m6, "add9": .minorAdd9, "o": .dim, "o7": .diminished7, "h7": .m7b5, "maj7": .minorMajor7,
        "sus2": .sus2, "sus4": .sus4,
    ]

    /// One token: an optional b or #, a numeral, a quality and an optional length.
    static func token(_ raw: String) -> Token? {
        var text = Substring(raw)
        var beats = 4
        if let star = text.firstIndex(of: "*") {
            guard let bars = Int(text[text.index(after: star)...]), bars > 0 else { return nil }
            beats = bars * 4; text = text[..<star]
        } else if let colon = text.firstIndex(of: ":") {
            guard let count = Int(text[text.index(after: colon)...]), count > 0 else { return nil }
            beats = count; text = text[..<colon]
        }
        var offset = 0
        if text.hasPrefix("b") && text.dropFirst().first.map({ "IVXivx".contains($0) }) == true { offset = -1; text = text.dropFirst() }
        else if text.hasPrefix("#") { offset = 1; text = text.dropFirst() }
        for (numeral, degree) in numerals {
            for (spelling, qualities) in [(numeral, majorQualities), (numeral.lowercased(), minorQualities)] where text.hasPrefix(spelling) {
                guard let quality = qualities[String(text.dropFirst(spelling.count))] else { continue }
                return Token(degree: (degree + offset + 12) % 12, quality: quality, beats: beats)
            }
        }
        return nil
    }
}
