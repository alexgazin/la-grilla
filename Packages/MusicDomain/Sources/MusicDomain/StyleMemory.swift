import Foundation

/// 57 · "Like I usually do": what the musician tends to choose, learned on the device from the
/// songs they apply. Older habits fade (each new song weighs more). It can be read, edited and
/// cleared, and is sent to Claude only as a short summary when the musician allows it.
public struct StyleMemoryProfile: Codable, Equatable, Sendable {
    public enum Category: String, Codable, CaseIterable, Sendable {
        case tempo, key, genre, texture, bass, form, progression, transition
        /// 58: how the parts are played ("Loose", "lazy strum").
        case feel
        case word
        /// English heading; the app localizes it.
        public var title: String {
            switch self {
            case .tempo: "Tempo"
            case .key: "Keys and scales"
            case .genre: "Beats"
            case .texture: "Chord textures"
            case .bass: "Bass styles"
            case .form: "Song forms"
            case .progression: "Chord moves"
            case .transition: "Transitions"
            case .feel: "Feel"
            case .word: "Words you use"
            }
        }
    }
    public var songs: Int = 0
    public var weights: [Category: [String: Double]] = [:]
    /// 65: the fingerprints of the last songs, newest last (`GenerationFingerprint`). Optional, so
    /// profiles saved before 65 still read.
    public var recent: [GenerationFingerprint]?
    public static let decay = 0.9
    /// 65: how many fingerprints the profile keeps.
    public static let recentLimit = 12

    public init() {}

    /// Learns from one song (call when an edit is applied). Older weights fade by `decay`.
    public mutating func observe(_ project: Project) {
        for category in Category.allCases { weights[category] = weights[category]?.mapValues { $0 * Self.decay }.filter { $0.value > 0.05 } }
        songs += 1
        let bpm = Int(project.bpm.rounded()) / 10 * 10
        add(.tempo, "\(bpm)–\(bpm + 9) BPM")
        let root = ClaudeBacking.roots[project.keyRoot]
        add(.key, project.scale.map { "\(root) \(ScaleCatalog.kind($0.kind)?.name ?? $0.kind)" } ?? "\(root) \(project.minor ? "minor" : "major")")
        for section in project.sections {
            if let rhythm = section.backing?.rhythm, let preset = BeatPreset.preset(rhythm) { add(.genre, preset.genre.title, 1.0 / Double(project.sections.count)) }
            if let texture = section.backing?.texture { add(.texture, texture.title, 1.0 / Double(project.sections.count)) }
            if let bass = section.backing?.bass { add(.bass, bass.title, 1.0 / Double(project.sections.count)) }
            if let transition = section.transition { add(.transition, transition.summary, 1.0 / Double(project.sections.count)) }
            // 58: the feel a part plays with and, on a strum, the hand ("Loose", "lazy strum").
            let feel = project.resolvedFeel(for: section)
            if feel != FeelLevel.none { add(.feel, feel.title, 1.0 / Double(project.sections.count)) }
            if section.backing?.resolvedTexture == .strum, let hand = section.backing?.strumHand { add(.feel, "\(hand.rawValue) strum", 1.0 / Double(project.sections.count)) }
        }
        let form = project.sections.prefix(6).map { RulesBackingComposer.role(of: $0.name) }.map(roleName).joined(separator: "–")
        if !form.isEmpty { add(.form, form) }
        var moves: [String: Int] = [:]
        for section in project.sections {
            let chords = BackingEditor.chordSlots(project, sectionID: section.id).map { degree($0.chord, project: project) }
            for (a, b) in zip(chords, chords.dropFirst()) where a != b { moves["\(a)→\(b)", default: 0] += 1 }
        }
        for (move, count) in moves.sorted(by: { $0.value > $1.value }).prefix(6) { add(.progression, move, min(1, Double(count) / 4)) }
        remember(GenerationFingerprint(project: project))
    }

    /// 65 · Keeps a song's fingerprint. The same song applied again after an edit (same form,
    /// progression and groove) replaces its earlier fingerprint instead of pushing older songs out.
    public mutating func remember(_ fingerprint: GenerationFingerprint) {
        var list = recent ?? []
        if let last = list.last, last.form == fingerprint.form, last.progression == fingerprint.progression, last.groove == fingerprint.groove {
            list[list.count - 1] = fingerprint
        } else {
            list.append(fingerprint)
        }
        recent = Array(list.suffix(Self.recentLimit))
    }

    /// 65 · The last songs for a request like `words`: those of the family its words or its genre
    /// name (a handpan request matches the acoustic beats it got), newest last, at most six (74: and the last two of any style; the weighting in `Variety` counts the newest three most).
    public func recent(similarTo words: String) -> [GenerationFingerprint] {
        let genre = RulesBackingComposer.genre(for: words) ?? StyleBand.fallbackGenre(for: words)
        var families = Set([StyleHarmony.family(for: words), genre.map(StyleHarmony.family(for:))].compactMap { $0 }.map(\.rawValue))
        // 66: a style profile's songs play its own beats (London jazz: acoustic and world grooves).
        if let profile = MusicStyleProfile.resolve(words: words) {
            families.formUnion(profile.curatedBeats.compactMap(BeatPreset.preset).map { StyleHarmony.family(for: $0.genre).rawValue })
        }
        let similar = (recent ?? []).filter { families.isEmpty ? $0.family.isEmpty : families.contains($0.family) }.suffix(6)
        // 67: and the last two songs of any style, so a chillout after a rapcore does not repeat it.
        var list = Array(similar)
        for song in (recent ?? []).suffix(2) where !list.contains(song) { list.append(song) }
        return Array(list.suffix(8))
    }

    /// Learns the style words of a request ("handpan", "лофи"…).
    public mutating func observe(words text: String) {
        let stop: Set<String> = ["the", "and", "with", "for", "a", "an", "и", "в", "на", "с", "под", "для", "как", "это"]
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "-" }).map(String.init) where word.count >= 3 && !stop.contains(word) {
            add(.word, word, 0.5)
        }
    }

    mutating func add(_ category: Category, _ key: String, _ amount: Double = 1) {
        guard !key.isEmpty else { return }
        weights[category, default: [:]][key, default: 0] += amount
    }

    public func top(_ category: Category, _ count: Int = 3) -> [String] {
        (weights[category] ?? [:]).sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(count).map(\.key)
    }

    /// Everything remembered, strongest first, for the "Your style" screen.
    public var items: [(category: Category, key: String, weight: Double)] {
        Category.allCases.flatMap { category in (weights[category] ?? [:]).map { (category, $0.key, $0.value) } }
            .sorted { $0.weight > $1.weight }
    }

    public mutating func remove(_ category: Category, _ key: String) { weights[category]?[key] = nil }

    /// 65 · What the request line leaves out: the chord moves and keys learned from earlier songs.
    /// Sent with every request, they pulled each new song back to the last one's chords (the songs
    /// the app wrote taught their own i–VI–III–VII back to it); the request decides the harmony.
    /// They stay on the "Your style" screen.
    public static let harmonyCategories: Set<Category> = [.progression, .key]
    /// 65 · The forms learned from earlier songs stay out of the request line too: they were the
    /// app's own forms, and sent back they asked for the same form again. The next song is asked to
    /// differ from the last ones instead (`StyleForms.avoidLine`).
    public static let repeatCategories: Set<Category> = [.form]

    /// One short line for requests (≤500 characters), or nil when there's too little to say:
    /// tempo, beats, textures, basses, transitions, feel and words, never chords, keys or forms.
    public var summary: String? {
        guard songs >= 2 else { return nil }
        var parts: [String] = []
        for category in Category.allCases where !Self.harmonyCategories.contains(category) && !Self.repeatCategories.contains(category) {
            // A chord name the musician typed in a request is harmony too.
            let top = (weights[category] ?? [:]).filter { category != .word || (try? Chord.parse($0.key)) == nil }
                .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(3).map(\.key)
            if !top.isEmpty { parts.append("\(category.title.lowercased()): \(top.joined(separator: ", "))") }
        }
        let text = parts.joined(separator: "; ")
        return text.isEmpty ? nil : String(text.prefix(500))
    }

    /// The genre the musician picks most, for rules-based defaults.
    public var usualGenre: BeatPreset.Genre? { top(.genre, 1).first.flatMap { title in BeatPreset.Genre.allCases.first { $0.title == title } } }

    func roleName(_ role: RulesBackingComposer.Role) -> String {
        switch role { case .intro: "Intro"; case .verse: "Verse"; case .chorus: "Chorus"; case .bridge: "Bridge"; case .outro: "Outro" }
    }
    func degree(_ chord: Chord, project: Project) -> String {
        let numerals = ["I", "♭II", "II", "♭III", "III", "IV", "♯IV", "V", "♭VI", "VI", "♭VII", "VII"]
        let numeral = numerals[(chord.root - project.keyRoot + 12) % 12]
        let minorish = [Quality.minor, .m7, .dim, .m6, .m9].contains(chord.quality)
        return minorish ? numeral.lowercased() : numeral
    }
}
