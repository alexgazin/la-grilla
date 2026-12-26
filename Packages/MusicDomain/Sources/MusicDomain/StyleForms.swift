import Foundation

// MARK: - 65 · Forms by style, transitions between parts, variety between songs

/// 65 · How a generated song is laid out. Every style family has several forms: intros and outros
/// of different lengths, parts of 2, 4, 6, 12 and 16 bars as well as 8, a solo, a breakdown or a
/// build. British jazz grows out of a piano ostinato (the band joins, a climax, a sparse outro);
/// minimalism adds one layer per part and thins out at the end. A seed picks the form and skips
/// the forms of the last songs for a similar request, so the same request and seed always give the
/// same form, and the next song for it gets another one.
///
/// The input is plain (`Request`: family, sub-family, energy, density, seed, the forms to avoid),
/// so a style profile can choose for itself what to pass.
public enum StyleForms {
    /// New forms, generated transitions and resting layers follow the build-59 launch gate: UI
    /// tests (`--uitesting`) keep the forms they know.
    public static var enabled: Bool { Build59Launch.current.genreInstruments }

    /// Sub-families with a form of their own.
    public enum Sub: String, Codable, CaseIterable, Sendable { case britishJazz, minimalism }

    /// How the instruments come in: a band plays from the start (the lead may wait for the first
    /// verse); an ostinato style starts with the chords alone and the band joins in the next part;
    /// a build adds one layer per part, then thins out after its peak.
    public enum Shape: String, Sendable { case band, ostinato, build }

    /// The layers of an arrangement, in the order a build adds them.
    public enum Layer: String, CaseIterable, Sendable { case chords, bass, drums, lead }

    /// What the form is chosen from.
    public struct Request: Equatable, Sendable {
        public var family: StyleHarmony.Family
        public var sub: Sub?
        /// 0 calm … 1 driving: a calm song keeps one peak, a driving one makes every chorus dense.
        public var energy: Double
        /// 0 sparse … 1 busy: a sparse song starts without drums.
        public var density: Double
        public var seed: UInt64
        /// "Try again": the next form in the family's list.
        public var variation: Int
        /// The last songs for a similar request; their forms are skipped while another is left.
        public var avoid: [GenerationFingerprint]
        public var maxBars: Int
        /// A sung song: only forms with a verse and a chorus or bridge to sing (the family's own
        /// first, then song forms when it has fewer than two).
        public var sung: Bool

        public init(family: StyleHarmony.Family, sub: Sub? = nil, energy: Double = 0.5, density: Double = 0.5, seed: UInt64, variation: Int = 0,
                    avoid: [GenerationFingerprint] = [], maxBars: Int = ClaudeBacking.maxBars, sung: Bool = false) {
            self.family = family; self.sub = sub; self.energy = energy; self.density = density; self.seed = seed
            self.variation = variation; self.avoid = avoid; self.maxBars = maxBars; self.sung = sung
        }

        /// A request read from words: the sub-family, energy and density they name, seeded by them.
        public init(words: String, family: StyleHarmony.Family, variation: Int = 0, avoid: [GenerationFingerprint] = [], sung: Bool = false) {
            self.init(family: family, sub: StyleForms.sub(for: words), energy: StyleForms.energy(for: words), density: StyleForms.density(for: words),
                      seed: StyleHarmony.seed(words), variation: variation, avoid: avoid, sung: sung)
        }
    }

    /// One part of a form.
    public struct Part: Equatable, Sendable {
        public var name: String
        public var kind: StyleHarmony.PartKind
        public var bars: Int
        public var energy: SectionEnergy
        /// The layers that play in it (the others rest).
        public var layers: Set<Layer>
    }

    /// The form chosen for a request.
    public struct Plan: Equatable, Sendable {
        /// The template's id ("jazz-shout").
        public var id: String
        public var shape: Shape
        public var parts: [Part]
        /// Kinds and bars ("i4 v8 c8 o4"), as fingerprints store a song's form.
        public var signature: String { StyleForms.signature(parts.map { ($0.name, $0.bars) }) }
        public var bars: Int { parts.reduce(0) { $0 + $1.bars } }

        /// The form for a prompt: "Intro 4 (calm; chords only), Theme 8 (no lead), Solo 16 (dense)".
        public var line: String {
            parts.map { part in
                var notes: [String] = []
                if part.energy != .normal { notes.append(part.energy.rawValue) }
                let missing = Layer.allCases.filter { !part.layers.contains($0) }
                if part.layers == [.chords] { notes.append("chords only") }
                else if !missing.isEmpty { notes.append("no " + missing.map(\.rawValue).joined(separator: " or ")) }
                return "\(part.name) \(part.bars)" + (notes.isEmpty ? "" : " (" + notes.joined(separator: "; ") + ")")
            }.joined(separator: ", ")
        }
    }

    // MARK: Choosing a form

    /// The form for a request: the family's (or sub-family's) templates in a seeded order, the
    /// first one the last songs did not use; when they used them all, the one used longest ago.
    public static func plan(_ request: Request) -> Plan {
        var all = templates(request.family, sub: request.sub)
        if request.sung {
            let songs = { (list: [Template]) in list.filter { $0.parts.contains { letter($0.name) == "v" } && $0.parts.contains { ["c", "b"].contains(letter($0.name)) } } }
            all = songs(all)
            if all.count < 2 { all += popForms.filter { candidate in !all.contains { $0.id == candidate.id } } }
        }
        let pool = all.filter { $0.bars <= request.maxBars }
        let list = pool.isEmpty ? [all.min { $0.bars < $1.bars }!] : pool
        let used = request.avoid.map(\.form)
        let start = Int(request.seed % UInt64(list.count)) + max(0, request.variation)
        let ordered = (0..<list.count).map { list[(start + $0) % list.count] }
        let template = ordered.first { !used.contains($0.signature) }
            ?? ordered.min { (used.lastIndex(of: $0.signature) ?? -1) < (used.lastIndex(of: $1.signature) ?? -1) }!
        var parts = template.parts
        shiftEnergy(&parts, energy: request.energy, shape: template.shape)
        let layers = Self.layers(parts.map { ($0.kind, $0.energy) }, shape: template.shape, density: request.density)
        for index in parts.indices { parts[index].layers = layers[index] }
        return Plan(id: template.id, shape: template.shape, parts: parts)
    }

    /// A calm request keeps one peak (its last dense part); a driving one makes every chorus dense
    /// and starts at once.
    static func shiftEnergy(_ parts: inout [Part], energy: Double, shape: Shape) {
        if energy < 0.34, let peak = parts.lastIndex(where: { $0.energy == .dense }) {
            for index in parts.indices where index != peak && parts[index].energy == .dense { parts[index].energy = .normal }
        } else if energy > 0.66 {
            for index in parts.indices where parts[index].kind == .chorus { parts[index].energy = .dense }
            if shape == .band, parts.first?.kind == .intro, parts[0].energy == .calm { parts[0].energy = .normal }
        }
    }

    /// The layers of each part. A band plays everywhere, the lead resting in a calm intro (and, in
    /// a sparse song, the drums too); an ostinato style starts with the chords alone, the bass and
    /// drums join in the first full part and the outro keeps chords and bass; a build adds chords,
    /// bass, drums and lead one part at a time (the bass by the first full part), and after its
    /// last peak lets the drums, then the lead, then the bass go.
    public static func layers(_ parts: [(kind: StyleHarmony.PartKind, energy: SectionEnergy)], shape: Shape, density: Double = 0.5) -> [Set<Layer>] {
        let all = Set(Layer.allCases)
        var result = Array(repeating: all, count: parts.count)
        let intro = parts.first?.kind == .intro
        switch shape {
        case .band:
            for index in parts.indices where parts[index].kind == .intro {
                if parts[index].energy == .calm { result[index].remove(.lead) }
                if density < 0.34 { result[index].remove(.drums) }
            }
        case .ostinato:
            let first = intro ? 1 : 0
            for index in parts.indices {
                if index < first { result[index] = [.chords] }
                else if index == first { result[index] = [.chords, .bass, .drums] }
                else if index == parts.count - 1, parts[index].kind == .outro { result[index] = [.chords, .bass] }
            }
        case .build:
            let order: [Layer] = [.chords, .bass, .drums, .lead]
            let peak = parts.lastIndex { $0.energy == .dense } ?? parts.count - 1
            for index in parts.indices {
                var layers = Set(order.prefix(index + (intro ? 1 : 2)))
                if index > peak { for layer in [Layer.drums, .lead, .bass].prefix(index - peak) { layers.remove(layer) } }
                result[index] = layers
            }
        }
        return result
    }

    /// A form's signature: each part's letter and bars ("i4 v8 p4 c8 s16 k4 b8 o4").
    public static func signature(_ parts: [(name: String, bars: Int)]) -> String {
        parts.map { letter($0.name) + String($0.bars) }.joined(separator: " ")
    }

    /// The letter of a part's name: i intro, v verse, p pre-chorus or build, c chorus, b bridge,
    /// k break, s solo, o outro.
    static func letter(_ name: String) -> String {
        let text = name.lowercased()
        if text.contains("solo") || text.contains("соло") { return "s" }
        if text.contains("break") || text.contains("брейк") { return "k" }
        switch StyleHarmony.kind(of: name) {
        case .intro: return "i"
        case .verse: return "v"
        case .prechorus: return "p"
        case .chorus: return "c"
        case .bridge: return "b"
        case .outro: return "o"
        }
    }

    /// A part's whole-song role (intro, verse, prechorus, chorus, bridge, solo, outro).
    static func role(_ part: Part) -> String {
        if letter(part.name) == "s" { return "solo" }
        switch part.kind {
        case .intro: return "intro"
        case .verse: return "verse"
        case .prechorus: return "prechorus"
        case .chorus: return "chorus"
        case .bridge: return "bridge"
        case .outro: return "outro"
        }
    }

    // MARK: Reading the words

    /// The sub-family the words name: British (UK, London) jazz or its bands; minimalism,
    /// minimal music or an ostinato piece.
    /// 66: a style profile's sub-family decides first (London and Nordic jazz: British jazz's forms,
    /// so «современный джаз, минимализм» grows out of an ostinato as GoGo Penguin does).
    public static func sub(for words: String) -> Sub? {
        if let sub = MusicStyleProfile.resolve(words: words)?.formSub { return sub }
        let list = RulesBackingComposer.positiveGenreWords(words)
        func has(_ keys: [String]) -> Bool { keys.contains { RulesBackingComposer.includes(list, key: $0) } }
        let jazz = has(["jazz", "джаз"])
        if has(["gogo penguin", "go go penguin", "portico quartet", "mammal hands", "neil cowley", "ezra collective", "shabaka", "british jazz", "uk jazz",
                "london jazz", "британск джаз", "британский джаз", "английск джаз", "лондонск джаз"]) || (jazz && has(["british", "english", "london", "uk", "британ", "англ", "лондон"])) {
            return .britishJazz
        }
        if has(["minimalism", "minimalist", "minimal", "минимализм", "минималист", "минимал", "steve reich", "philip glass", "ostinato", "остинато"]) { return .minimalism }
        return nil
    }

    static let calmWords = ["calm", "chill", "relax", "soft", "gentle", "quiet", "ballad", "dreamy", "sad", "slow", "lullaby",
                            "спокой", "мягк", "нежн", "тих", "медлен", "грустн", "мечтат", "релакс", "баллад", "колыбел"]
    static let driveWords = ["energetic", "energy", "drive", "driving", "party", "dance", "club", "hard", "fast", "powerful", "aggressive", "banger",
                             "энерг", "драйв", "танц", "клуб", "быстр", "мощн", "жестк", "жёстк", "вечерин"]
    static let sparseWords = ["sparse", "minimal", "space", "spacious", "airy", "breath", "breathing", "open", "intimate",
                              "простор", "воздух", "дыхан", "дыш", "минимал", "пространств", "камерн"]
    static let denseWords = ["dense", "busy", "full", "thick", "lush", "плотн", "насыщен", "густ", "пышн"]

    /// 0 calm … 1 driving, from the words (0.5 when they say neither).
    public static func energy(for words: String) -> Double {
        let list = RulesBackingComposer.positiveGenreWords(words)
        let calm = calmWords.contains { RulesBackingComposer.includes(list, key: $0) }
        let drive = driveWords.contains { RulesBackingComposer.includes(list, key: $0) }
        return MusicStyleProfile.resolve(words: words)?.formEnergy(0.5 + (drive ? 0.3 : 0) - (calm ? 0.3 : 0)) ?? 0.5 + (drive ? 0.3 : 0) - (calm ? 0.3 : 0)
    }

    /// 0 sparse … 1 busy, from the words (0.5 when they say neither).
    public static func density(for words: String) -> Double {
        let list = RulesBackingComposer.positiveGenreWords(words)
        let sparse = sparseWords.contains { RulesBackingComposer.includes(list, key: $0) }
        let dense = denseWords.contains { RulesBackingComposer.includes(list, key: $0) }
        return MusicStyleProfile.resolve(words: words)?.formDensity(0.5 - (sparse ? 0.3 : 0) + (dense ? 0.3 : 0)) ?? 0.5 - (sparse ? 0.3 : 0) + (dense ? 0.3 : 0)
    }

    // MARK: Templates

    struct Template {
        let id: String
        let shape: Shape
        let parts: [Part]
        var bars: Int { parts.reduce(0) { $0 + $1.bars } }
        var signature: String { StyleForms.signature(parts.map { ($0.name, $0.bars) }) }

        /// "Intro i4c, Verse v8n, Chorus c8d": a name, then the kind's letter, the bars and the
        /// energy's letter (c calm, n normal, d dense). A solo (s) is a verse, a break (k) a bridge.
        init(_ id: String, _ text: String, shape: Shape = .band) {
            self.id = id; self.shape = shape
            parts = text.components(separatedBy: ", ").map { item in
                var words = item.split(separator: " ").map(String.init)
                let code = Array(words.removeLast())
                let kind: StyleHarmony.PartKind = switch code.first {
                case "i": .intro
                case "p": .prechorus
                case "c": .chorus
                case "b", "k": .bridge
                case "o": .outro
                default: .verse
                }
                let energy: SectionEnergy = code.last == "c" ? .calm : code.last == "d" ? .dense : .normal
                let bars = Int(String(code.dropFirst().dropLast())) ?? 8
                return Part(name: words.joined(separator: " "), kind: kind, bars: bars, energy: energy, layers: Set(Layer.allCases))
            }
        }
    }

    static let popForms = [
        Template("pop-prechorus", "Intro i4c, Verse v8n, Pre-chorus p4n, Chorus c8d, Verse v8n, Pre-chorus p4n, Chorus c8d, Outro o4c"),
        Template("pop-bridge", "Intro i4n, Verse v8n, Chorus c8d, Verse v8n, Chorus c8d, Bridge b8c, Chorus c12d, Outro o4c"),
        Template("pop-hook-first", "Chorus c8d, Verse v8n, Chorus c8d, Verse v8n, Bridge b4c, Chorus c8d, Outro o4c"),
        Template("pop-break", "Intro i2n, Verse v12n, Chorus c8d, Break k4c, Verse v8n, Chorus c8d, Outro o6c"),
    ]
    static let rockForms = [
        Template("rock-solo", "Intro i4n, Verse v8n, Chorus c8d, Verse v8n, Chorus c8d, Solo s8d, Chorus c8d, Outro o4n"),
        Template("rock-riff", "Intro i8n, Verse v8n, Chorus c8d, Verse v8n, Chorus c8d, Bridge b8c, Chorus c8d, Outro o4n"),
        Template("rock-prechorus", "Intro i4c, Verse v8n, Pre-chorus p4n, Chorus c8d, Verse v8n, Pre-chorus p4n, Chorus c16d, Outro o4n"),
        popForms[2],
    ]
    static let grooveForms = [
        Template("funk-groove", "Intro i2n, Groove v8n, Hook c8d, Groove v8n, Hook c8d, Breakdown k8c, Hook c12d, Outro o4n"),
        Template("funk-vamp", "Intro i4n, Verse v8n, Chorus c8d, Verse v8n, Chorus c8d, Break k4c, Chorus c8d, Outro o4n"),
        Template("soul-ballad", "Intro i4c, Verse v8n, Verse v8n, Chorus c8d, Bridge b6c, Chorus c8d, Outro o4c"),
        rockForms[0],
    ]
    static let hipHopForms = [
        Template("hiphop-16", "Intro i4c, Verse v16n, Hook c8d, Verse v16n, Hook c8d, Outro o4c"),
        Template("hiphop-hook-first", "Intro i2c, Hook c8d, Verse v16n, Hook c8d, Verse v12n, Hook c8d, Outro o4c"),
        Template("hiphop-bridge", "Verse v8n, Hook c8d, Verse v8n, Hook c8d, Bridge b8c, Hook c8d, Outro o4c"),
    ]
    static let lofiForms = [
        Template("lofi-break", "Intro i4c, Verse v8n, Chorus c8n, Break k4c, Verse v8n, Chorus c8n, Outro o4c"),
        Template("lofi-short", "Intro i2c, Verse v8n, Verse v8n, Break k4c, Verse v8n, Outro o8c"),
        Template("lofi-tape", "Verse v8n, Chorus c8n, Verse v8n, Chorus c8n, Outro o8c"),
    ]
    static let jazzForms = [
        Template("jazz-aaba", "Intro i4c, Head v8n, Head v8n, Bridge b8n, Head v8n, Solo s16d, Head v8n, Outro o4c"),
        Template("jazz-shout", "Intro i4n, Head v8n, Shout chorus c8d, Solo s16d, Shout chorus c8d, Head v8n, Outro o4c"),
        Template("jazz-solos", "Intro i4c, Head v12n, Solo s12d, Solo s12n, Head v12n, Outro o4c"),
        Template("jazz-tag", "Head v8n, Bridge b8c, Head v8n, Solo s16n, Head v8n, Outro o6c"),
    ]
    static let bluesForms = [
        Template("blues-solo", "Intro i4n, Verse v12n, Verse v12n, Solo s12d, Verse v12n, Outro o4c"),
        Template("blues-chorus", "Verse v12n, Chorus c12d, Verse v12n, Chorus c12d, Outro o4c"),
        Template("blues-turnaround", "Intro i2c, Verse v12n, Solo s12d, Verse v12n, Chorus c12d, Outro o2n"),
    ]
    static let bossaForms = [
        Template("bossa-aaba", "Intro i4c, Verse v8n, Verse v8n, Bridge b8n, Verse v8n, Solo s16n, Outro o4c"),
        Template("bossa-long", "Intro i2c, Verse v16n, Chorus c8n, Verse v16n, Chorus c8d, Outro o8c"),
        Template("bossa-solo", "Verse v8n, Chorus c8n, Verse v8n, Chorus c8d, Solo s8n, Chorus c8d, Outro o4c"),
    ]
    static let folkForms = [
        Template("folk-verses", "Intro i2c, Verse v8n, Verse v8n, Chorus c8n, Verse v8n, Chorus c8d, Outro o4c"),
        Template("folk-12", "Intro i4c, Verse v12n, Chorus c8n, Bridge b4c, Chorus c8d, Outro o4c"),
        Template("folk-instrumental", "Intro i4c, Verse v8n, Chorus c8d, Solo s8n, Verse v8n, Chorus c8d, Outro o6c"),
    ]
    static let flamencoForms = [
        Template("flamenco-falseta", "Intro i4c, Verse v8n, Chorus c8d, Solo s4n, Verse v8n, Chorus c8d, Outro o4c"),
        Template("flamenco-build", "Intro i8c, Verse v8n, Verse v8n, Chorus c8d, Solo s8d, Chorus c8d, Outro o4c"),
        folkForms[2],
    ]
    static let chansonForms = [
        Template("chanson-classic", "Intro i4c, Verse v8n, Chorus c8n, Verse v8n, Chorus c8d, Bridge b8c, Chorus c8d, Outro o4c"),
        Template("chanson-story", "Verse v8c, Verse v8n, Chorus c8d, Verse v8n, Chorus c8d, Outro o4c"),
        folkForms[1],
    ]
    static let electronicForms = [
        Template("edm-builds", "Intro i8c, Build p4n, Drop c16d, Break k8c, Build p4n, Drop c16d, Outro o8c"),
        Template("house-verse", "Intro i8c, Verse v8n, Build p4n, Drop c16d, Breakdown k8c, Drop c8d, Outro o8c"),
        Template("dj-long-intro", "Intro i16c, Drop c16d, Break k8c, Build p4n, Drop c16d, Outro o4c"),
    ]
    static let synthwaveForms = [
        Template("synth-solo", "Intro i8c, Verse v8n, Chorus c8d, Verse v8n, Chorus c8d, Solo s8d, Chorus c8d, Outro o8c"),
        Template("synth-bridge", "Intro i4n, Verse v8n, Pre-chorus p4n, Chorus c8d, Verse v8n, Bridge b8c, Chorus c16d, Outro o4c"),
        electronicForms[0],
    ]
    static let ambientForms = [
        Template("ambient-arc", "Intro i8c, Verse v8c, Chorus c8n, Bridge b8c, Chorus c16d, Outro o8c"),
        Template("ambient-waves", "Intro i8c, Verse v8n, Bridge b8c, Verse v8n, Chorus c8d, Outro o8c"),
        Template("ambient-drift", "Intro i4c, Verse v16c, Chorus c16n, Outro o8c"),
    ]
    static let cinematicForms = [
        Template("film-climax", "Intro i8c, Theme v8n, Build p8n, Climax c8d, Theme v8c, Outro o8c"),
        Template("film-two-themes", "Intro i4c, Theme v8n, Theme v8n, Build p4n, Climax c16d, Outro o8c"),
        Template("film-arc", "Theme v8c, Bridge b8n, Build p8n, Climax c8d, Climax c8d, Outro o8c"),
    ]
    /// British jazz: a piano ostinato alone, the band joins in a groove, a climax, a sparse outro.
    static let britishJazzForms = [
        Template("uk-groove", "Intro i4c, Theme v8n, Groove v8n, Solo s16d, Climax c8d, Outro o8c", shape: .ostinato),
        Template("uk-two-climaxes", "Intro i8c, Theme v8n, Theme v8n, Climax c8d, Solo s8n, Climax c8d, Outro o4c", shape: .ostinato),
        Template("uk-long-theme", "Intro i4c, Groove v8n, Theme v16n, Climax c16d, Outro o8c", shape: .ostinato),
    ]
    /// Minimalism: layers enter one by one, grow to a peak, then thin.
    static let minimalismForms = [
        Template("min-layers", "Intro i4c, Verse v8c, Build p8n, Climax c8d, Bridge b8n, Climax c8d, Outro o8c", shape: .build),
        Template("min-arc", "Intro i8c, Verse v8n, Build p8n, Climax c16d, Outro o8c", shape: .build),
        Template("min-waves", "Intro i4c, Verse v8c, Verse v8n, Build p8n, Climax c8d, Verse v8n, Outro o8c", shape: .build),
    ]

    /// The templates of a family, or of a sub-family when the words name one.
    static func templates(_ family: StyleHarmony.Family, sub: Sub?) -> [Template] {
        switch sub {
        case .britishJazz?: return britishJazzForms
        case .minimalism?: return minimalismForms
        case nil: break
        }
        switch family {
        case .pop: return popForms
        case .rock: return rockForms
        case .funk, .soul, .reggae, .latin: return grooveForms
        case .hipHop: return hipHopForms
        case .lofi: return lofiForms
        case .jazz, .modal: return jazzForms
        case .blues: return bluesForms
        case .bossa: return bossaForms
        case .folk: return folkForms
        case .flamenco: return flamencoForms
        case .chanson: return chansonForms
        case .electronic: return electronicForms
        case .synthwave: return synthwaveForms
        case .ambient: return ambientForms
        case .cinematic: return cinematicForms
        }
    }

    /// The shape a family and sub-family give a form someone else wrote (Claude's).
    public static func shape(_ family: StyleHarmony.Family, sub: Sub?) -> Shape {
        switch sub {
        case .britishJazz?: .ostinato
        case .minimalism?: .build
        case nil: .band
        }
    }

    // MARK: Transitions

    /// How a style leads from one part into the next: electronic styles sweep and rise, beat
    /// styles drop the drums before the hook, bands fill and crash, jazz and blues break before a
    /// bridge and walk in with pickups, acoustic and orchestral styles swell.
    public enum Lead: String, Sendable { case electronic, beat, band, jazz, acoustic }

    public static func lead(_ family: StyleHarmony.Family, sub: Sub?) -> Lead {
        switch sub {
        case .britishJazz?: return .acoustic
        case .minimalism?: return family == .electronic || family == .synthwave ? .electronic : .acoustic
        case nil: break
        }
        switch family {
        case .electronic, .synthwave: return .electronic
        case .hipHop, .lofi: return .beat
        case .pop, .rock, .funk, .soul, .reggae, .latin: return .band
        case .jazz, .blues, .modal: return .jazz
        case .ambient, .cinematic, .folk, .bossa, .flamenco, .chanson: return .acoustic
        }
    }

    /// One side of a boundary.
    public struct Side: Equatable, Sendable {
        public var kind: StyleHarmony.PartKind
        public var solo: Bool
        public var energy: SectionEnergy
        public var bars: Int
        public var drums: Bool
        public var bass: Bool
        public init(kind: StyleHarmony.PartKind, solo: Bool = false, energy: SectionEnergy, bars: Int, drums: Bool, bass: Bool) {
            self.kind = kind; self.solo = solo; self.energy = energy; self.bars = bars; self.drums = drums; self.bass = bass
        }
        var level: Int { energy == .calm ? 0 : energy == .dense ? 2 : 1 }
    }

    /// The transition at the end of `from` into `to`. Rising into a chorus, a solo or a denser
    /// part: a fill and a crash (bands), a drum roll (jazz), a riser with a filter opening
    /// (electronic), the beat dropping out (hip-hop), a swell (acoustic and orchestral). Into a
    /// bridge: a stop, with the bass picking the band up where it plays. Falling or into an outro:
    /// a filter closing (electronic), a bass pickup or a short fill. A crash only where the next
    /// part has drums; a fill only where a drummer plays around it. `pick` varies the small choices.
    public static func transition(_ lead: Lead, family: StyleHarmony.Family, from a: Side, to b: Side, pick: Int) -> SectionTransition {
        let rising = b.level > a.level || (b.kind == .chorus && a.kind != .chorus) || (b.solo && !a.solo)
        let falling = b.level < a.level || b.kind == .outro
        // A fill plays in the part it ends, so only where its drums play: drums that come in with
        // the next part enter on a crash, the part before leading in with a swell or a sweep.
        let drummer = a.drums
        let crash: Bool? = b.drums ? true : nil
        func beats(_ wanted: Int) -> Int { max(1, min(wanted, 8, a.bars * 4)) }
        switch lead {
        case .electronic:
            if falling { return SectionTransition(beats: beats(4), sweep: .down) }
            if rising {
                let build = a.kind == .prechorus
                return SectionTransition(fill: drummer ? .riser : nil, beats: beats(build ? 8 : 4), crash: crash, sweep: build || pick % 2 == 0 || !drummer ? .up : nil)
            }
            return drummer ? SectionTransition(fill: pick % 2 == 0 ? .snare : .roll, beats: beats(2), crash: crash) : SectionTransition(beats: beats(4), crash: crash, sweep: .up)
        case .beat:
            if falling { return SectionTransition(beats: beats(4), sweep: .down) }
            if rising { return drummer && b.drums ? SectionTransition(beats: beats(pick % 2 == 0 ? 2 : 1), stop: .drums, crash: true) : SectionTransition(beats: beats(2), crash: crash, swell: true) }
            return drummer ? SectionTransition(fill: pick % 2 == 0 ? .snare : .toms, beats: 1) : SectionTransition(beats: 1, crash: crash, swell: b.bass ? nil : true, pickup: b.bass ? true : nil)
        case .band:
            if b.kind == .bridge { return SectionTransition(beats: beats(2), stop: .band, pickup: b.bass && pick % 2 == 0 ? true : nil) }
            if rising {
                guard drummer else { return SectionTransition(beats: beats(4), crash: crash, swell: true) }
                let fill: SectionTransition.Fill = [.snare, .roll, .toms][pick % 3]
                return SectionTransition(fill: fill, beats: beats(fill == .roll ? 4 : 2), crash: crash)
            }
            if b.kind == .outro { return drummer ? SectionTransition(fill: .toms, beats: beats(2), crash: crash) : SectionTransition(beats: beats(4), swell: true) }
            if falling, b.bass { return SectionTransition(beats: 1, pickup: true) }
            return drummer ? SectionTransition(fill: falling ? .snare : .toms, beats: 1, crash: falling ? nil : crash) : SectionTransition(beats: 1, crash: falling ? nil : crash, swell: b.bass ? nil : true, pickup: b.bass ? true : nil)
        case .jazz:
            if b.kind == .bridge { return SectionTransition(beats: beats(2), stop: .band, pickup: b.bass ? true : nil) }
            if rising { return drummer ? SectionTransition(fill: .roll, beats: beats(2), crash: crash) : SectionTransition(beats: beats(4), crash: crash, swell: true) }
            if b.bass { return SectionTransition(beats: 1, pickup: true) }
            return SectionTransition(beats: beats(2), swell: true)
        case .acoustic:
            let quiet = family == .ambient
            if rising { return SectionTransition(beats: beats(a.bars >= 8 ? 8 : 4), crash: b.drums && !quiet ? true : nil, swell: true) }
            if b.kind == .bridge, [.folk, .flamenco, .chanson, .bossa, .jazz, .modal].contains(family), a.bass || a.drums {
                return SectionTransition(beats: beats(2), stop: .band, pickup: b.bass ? true : nil)
            }
            if b.bass { return SectionTransition(beats: 1, pickup: true) }
            if quiet, falling { return SectionTransition(beats: beats(4), sweep: .down) }
            return SectionTransition(beats: beats(2), swell: true)
        }
    }

    /// A small stable number for boundary `index` of a song seeded by `seed`.
    static func pick(_ seed: UInt64, _ index: Int) -> Int {
        var value = seed &+ UInt64(index + 1) &* 0x9E37_79B9_7F4A_7C15
        value = (value ^ (value >> 29)) &* 0xBF58_476D_1CE4_E5B9
        return Int((value ^ (value >> 32)) % 997)
    }

    // MARK: Dressing a generated song

    /// What a generated song gets after its parts are written (`ClaudeBacking.candidate`): in a
    /// new form, the layers that rest in each part (a build's bass and drums waiting, an
    /// ostinato intro played by the chords alone, a calm intro without its new lead); in a new form
    /// or new parts, a transition at every boundary that has none, chosen by the style and the
    /// change of energy. Tracks that are locked, the musician's own drums and the melody tracks the
    /// song already had are left alone.
    public static func dress(_ project: inout Project, brief: BackingBrief, before: Project, changed: [UUID]) {
        guard brief.form != .keep else { return }
        let words = brief.words
        let genre = RulesBackingComposer.genre(for: words) ?? StyleBand.fallbackGenre(for: words)
        let family = Self.family(words, project: project, genre: genre)
        let sub = Self.sub(for: words)
        let ids = Set(changed)
        let indices = project.sections.indices.filter { ids.contains(project.sections[$0].id) }
        guard !indices.isEmpty else { return }
        // 84: where the words say which parts have a beat, the form takes it out of no other.
        if brief.form == .free {
            rest(&project, shape: shape(family, sub: sub), density: density(for: words), before: before, drums: !DrumWish.of(words).placed, still: NamedMusic.isStill(words))
        }
        // Only between two new parts: an appended chorus leaves the song before it sounding the same.
        let boundaries = indices.filter { $0 + 1 < project.sections.count && ids.contains(project.sections[$0 + 1].id) }
        addTransitions(&project, words: words, variation: brief.variation, boundaries: boundaries)
    }

    /// A transition, the style's way, at each boundary in `boundaries` (part `index` into the next;
    /// every boundary when nil) that has none (`transition(_:family:from:to:pick:)`). 66 · `profile`:
    /// a style profile the caller already holds (a track builder recipe's), in place of the words'.
    public static func addTransitions(_ project: inout Project, words: String, variation: Int = 0, boundaries: [Int]? = nil, profile: MusicStyleProfile? = nil) {
        let genre = RulesBackingComposer.genre(for: words) ?? StyleBand.fallbackGenre(for: words)
        let family = profile?.harmonyFamily ?? Self.family(words, project: project, genre: genre ?? project.studioGenre)
        let lead = Self.lead(family, sub: profile?.formSub ?? Self.sub(for: words))
        let seed = StyleHarmony.seed(words) &+ UInt64(max(0, variation))
        for index in boundaries ?? Array(0..<max(0, project.sections.count - 1)) where index + 1 < project.sections.count && project.sections[index].transition == nil {
            let chosen = Self.transition(lead, family: family, from: side(project, index), to: side(project, index + 1), pick: pick(seed, index))
            if (try? chosen.validate(sectionBeats: project.sections[index].length / (barTicks / 4))) != nil { project.sections[index].transition = chosen }
        }
    }

    /// 66: the family a request's forms and transitions follow: the style profile's (London jazz:
    /// modal), else the one its words name, else the genre's.
    static func family(_ words: String, project: Project, genre: BeatPreset.Genre?) -> StyleHarmony.Family {
        MusicStyleProfile.resolve(words: words)?.harmonyFamily ?? StyleHarmony.family(request: words, project: project, genre: genre)
    }

    /// 66: melody tracks added after `dress` (the texture's bed, `Texture.arrange`) rest in a new
    /// form wherever its layers leave out the lead, as a new lead does: an ostinato intro stays the
    /// chords alone. `ids`: the tracks the song had when it was dressed.
    public static func restAdded(_ project: inout Project, brief: BackingBrief, since ids: Set<UUID>) {
        guard brief.form == .free else { return }
        let late = project.tracks.filter { !ids.contains($0.id) && $0.role == .melody && $0.locked != true }.map(\.id)
        guard !late.isEmpty else { return }
        let words = brief.words
        let genre = RulesBackingComposer.genre(for: words) ?? StyleBand.fallbackGenre(for: words)
        let family = Self.family(words, project: project, genre: genre)
        let parts = project.sections.map { (StyleHarmony.kind(of: $0.name), $0.backing?.resolvedEnergy ?? .normal) }
        let layers = Self.layers(parts, shape: shape(family, sub: sub(for: words)), density: density(for: words))
        for (index, playing) in layers.enumerated() where !playing.contains(.lead) {
            var backing = project.sections[index].backing ?? SectionBacking()
            backing.restingTracks = (backing.restingTracks ?? []) + late.filter { !(backing.restingTracks ?? []).contains($0) }
            project.sections[index].backing = backing
        }
    }

    /// A section name in the app's language: the names the forms added in 65 from the WholeSong
    /// table (Localizable.strings is frozen), the others from the app's.
    public static func localizedName(_ name: String) -> String {
        switch name {
        case "Breakdown": WholeSongStrings.t("Breakdown")
        case "Groove": WholeSongStrings.t("Groove")
        case "Climax": WholeSongStrings.t("Climax")
        case "Head": WholeSongStrings.t("Head")
        case "Shout chorus": WholeSongStrings.t("Shout chorus")
        default: NSLocalizedString(name, comment: "Section name")
        }
    }

    /// A part as one side of a boundary: its kind, energy, bars and whether drums and bass play.
    static func side(_ project: Project, _ index: Int) -> Side {
        let section = project.sections[index]
        let resting = Set(section.backing?.restingTracks ?? [])
        let drums = project.tracks.firstIndex { $0.role == .drums }.map { track in
            !resting.contains(project.tracks[track].id) && !Arrangement.materialize(project, track: project.tracks[track], section: section).drums.isEmpty
        } ?? false
        let bass = project.tracks.contains { $0.role == .bass && !$0.mute && !resting.contains($0.id) } && !BackingEditor.chordSlots(project, sectionID: section.id).isEmpty
        return Side(kind: StyleHarmony.kind(of: section.name), solo: letter(section.name) == "s", energy: section.backing?.resolvedEnergy ?? .normal,
                    bars: max(1, section.length / barTicks), drums: drums, bass: bass)
    }

    /// Lets the layers a form leaves out of each part rest there: the bass and a new lead through
    /// `SectionBacking.restingTracks`, template drums by taking the beat out of the part. 84: `drums` false leaves the beat where it is;
    /// and unless the music is `still`, the form does not hold the first beat back past `ClaudeBacking.beatByLatestSeconds`.
    static func rest(_ project: inout Project, shape: Shape, density: Double, before: Project, drums: Bool = true, still: Bool = true) {
        func hasBeat(_ index: Int) -> Bool {
            project.tracks.count > 1 && !Arrangement.materialize(project, track: project.tracks[1], section: project.sections[index]).drums.isEmpty
        }
        let parts = project.sections.map { (StyleHarmony.kind(of: $0.name), $0.backing?.resolvedEnergy ?? .normal) }
        let layers = Self.layers(parts, shape: shape, density: density)
        let earlier = Set(before.tracks.map(\.id))
        for (index, playing) in layers.enumerated() where playing != Set(Layer.allCases) {
            let section = project.sections[index]
            guard section.backing?.restingTracks == nil else { continue }
            var resting: [UUID] = []
            for track in project.tracks where track.locked != true {
                switch track.role {
                case .bass where !playing.contains(.bass): resting.append(track.id)
                case .melody where !playing.contains(.lead) && !earlier.contains(track.id): resting.append(track.id)
                default: break
                }
            }
            let late = !still && Double(section.start + section.length) / Double(barTicks) * 240 / max(40, project.bpm) > ClaudeBacking.beatByLatestSeconds
                && !(0..<index).contains(where: hasBeat)
            if drums, !late, !playing.contains(.drums), project.tracks.count > 1, project.tracks[1].role == .drums, !BackingEditor.hasHandMadeDrums(project, sectionID: section.id) {
                _ = BackingEditor.removeDrums(sectionID: section.id, in: &project)
            }
            if !resting.isEmpty {
                var backing = project.sections[index].backing ?? SectionBacking()
                backing.restingTracks = resting
                project.sections[index].backing = backing
            }
        }
    }

    /// The compiled notes without the tracks that rest in each part (`SectionBacking.restingTracks`).
    /// A note that starts before a part and rings into it keeps ringing.
    public static func applyRests(_ notes: [CompiledNote], project: Project) -> [CompiledNote] {
        let spans: [(range: Range<Int>, tracks: Set<Int>)] = project.sections.compactMap { section in
            guard let ids = section.backing?.restingTracks, !ids.isEmpty else { return nil }
            let tracks = Set(project.tracks.indices.filter { ids.contains(project.tracks[$0].id) })
            return tracks.isEmpty ? nil : (section.start..<(section.start + section.length), tracks)
        }
        guard !spans.isEmpty else { return notes }
        return notes.filter { note in !spans.contains { $0.range.contains(note.tick) && $0.tracks.contains(note.track) } }
    }

    // MARK: Prompts

    /// The lines a new form's request adds to the user turn: the form idea for this request
    /// (seeded, skipping the last songs' forms) and, when there were songs for a similar request
    /// before, what to change. Never in the cached system blocks.
    public static func promptLines(_ brief: BackingBrief, project: Project) -> [String] {
        guard enabled, brief.form == .free else { return [] }
        let words = brief.words
        let genre = RulesBackingComposer.genre(for: words) ?? StyleBand.fallbackGenre(for: words)
        let family = Self.family(words, project: project, genre: genre)
        let form = plan(Request(words: words, family: family, variation: brief.variation, avoid: Array(brief.recent.suffix(4))))
        var lines = ["Form idea for this song (use it or a better one for the request; lengths other than 8 bars are welcome; rhythm none where drums rest): "
                     + form.line + "."]
        if let avoid = avoidLine(brief.recent) { lines.append(avoid) }
        return lines
    }

    /// The whole song's lines: the form idea for its words (roles from the form; parts without
    /// voice are named) and what to change from the last songs. None around the musician's melody.
    public static func promptLines(_ brief: WholeSongBrief) -> [String] {
        guard enabled, brief.lockedMelody == nil else { return [] }
        let words = [brief.text, brief.genre?.title ?? "", brief.mood?.title ?? ""].joined(separator: " ")
        let family = MusicStyleProfile.resolve(words: [brief.text, brief.genre?.title ?? ""].joined(separator: " "))?.harmonyFamily
            ?? StyleHarmony.family(for: words) ?? brief.resolvedGenre.map(StyleHarmony.family(for:)) ?? .pop
        let form = plan(Request(words: words, family: family, variation: brief.variation, avoid: Array(brief.recent.suffix(4)), sung: true))
        var lines = ["Form idea for this song (use it or a better one; lengths other than 8 bars are welcome; intros, solos, breaks and outros are played, not sung): "
                     + form.line + "."]
        if let avoid = avoidLine(brief.recent) { lines.append(avoid) }
        return lines
    }

    /// "Recent songs for a similar request: …; make this one differ from each in at least two of
    /// form, tempo, key, progression, groove and lead." Nil without recent songs.
    public static func avoidLine(_ recent: [GenerationFingerprint]) -> String? {
        guard !recent.isEmpty else { return nil }
        // 67 · Andrey: after a rapcore, a space chillout opened on the same keys sound, key and chords.
        // The list holds the last songs of any style too, and the key, the progression and the
        // opening must change, not only the tempo.
        let songs = recent.suffix(4).map(\.line).joined(separator: " | ")
        return "Recent songs (for a similar request, and the last ones of any style): " + songs
            + ". Make this one clearly new: another key and another progression than each of them, another opening (not their first "
            + "chords on the same sound), and another chord sound where the style allows; also change at least one of form, tempo, groove and lead."
    }
}

// MARK: - 65 · A song's fingerprint

/// 65 · What makes two generated songs sound alike: the form, tempo, key, progression, groove and
/// lead. The style memory keeps the last few, and the next song for a similar request differs in
/// at least two of them.
public struct GenerationFingerprint: Codable, Equatable, Hashable, Sendable {
    /// The harmony family (`StyleHarmony.Family`), "" when nothing says.
    public var family: String
    /// Kinds and bars of the parts ("i4 v8 c8 v8 c8 o4").
    public var form: String
    public var tempo: Int
    /// "A minor", "D Kurd".
    public var key: String
    /// The first verse's chords as degrees ("i-VI-III-VII").
    public var progression: String
    /// The first verse's beat (a `BeatPreset` id), "none" without drums.
    public var groove: String
    /// The melody track's sound ("trumpet", a synth's name), "" without one.
    public var lead: String
    /// 67: the chord track's sound ("rhodes", a synth's name); nil in older memories.
    public var keys: String?
    /// 74: what else made the song sound the way it did, so the next one can sound different. All optional: memories
    /// saved before 74 read as nil. The bass and the drum kit's sounds, the verse's texture and bass style, the sound the
    /// song opens on (a track named "Intro"), the guitar player's and the drummer's names.
    public var bass: String?
    public var kit: String?
    public var texture: String?
    public var bassStyle: String?
    public var intro: String?
    public var guitarPlayer: String?
    public var drummer: String?

    public init(family: String, form: String, tempo: Int, key: String, progression: String, groove: String, lead: String) {
        self.family = family; self.form = form; self.tempo = tempo; self.key = key; self.progression = progression; self.groove = groove; self.lead = lead
    }

    /// The fingerprint of a song.
    public init(project: Project) {
        let verse = project.sections.first { StyleForms.letter($0.name) == "v" } ?? project.sections.first
        let genre = project.sections.compactMap { $0.backing?.rhythm }.compactMap(BeatPreset.preset).first?.genre
        let family: String = genre.map { StyleHarmony.family(for: $0).rawValue } ?? (project.scale?.layout != nil ? StyleHarmony.Family.ambient.rawValue : "")
        let root = ClaudeBacking.roots[project.keyRoot]
        let key = project.scale.map { "\(root) \(ScaleCatalog.kind($0.kind)?.name ?? $0.kind)" } ?? "\(root) \(project.minor ? "minor" : "major")"
        let chords = verse.map { BackingEditor.chordSlots(project, sectionID: $0.id).map(\.chord) } ?? []
        let groove = (verse?.backing?.rhythm ?? project.sections.compactMap { $0.backing?.rhythm }.first).flatMap { BeatPreset.preset($0)?.id } ?? "none"
        let melody = project.tracks.first { $0.role == .melody }
        let lead = melody.map { track in track.studioSound ?? track.synth.flatMap { patch in SynthPatch.presets.first { $0.patch == patch }?.name } ?? "melody" } ?? ""
        self.init(family: family, form: StyleForms.signature(project.sections.map { ($0.name, $0.length / barTicks) }), tempo: Int(project.bpm.rounded()), key: key,
                  progression: Self.degrees(chords, keyRoot: project.keyRoot), groove: groove, lead: lead)
        let harmony = project.tracks.first { $0.role == .harmony }
        func sound(_ track: Track) -> String { track.studioSound ?? track.instrumentSample?.name ?? track.synth.flatMap { patch in SynthPatch.presets.first { $0.patch == patch }?.name } ?? "sound" }
        keys = harmony.map(sound)
        bass = project.tracks.first { $0.role == .bass }.map(sound)
        kit = project.tracks.first { $0.role == .drums }.map(sound)
        texture = verse?.backing?.resolvedTexture.rawValue
        bassStyle = verse?.backing?.bass?.rawValue
        intro = project.tracks.first { $0.name == IntroLead.trackName }.map(sound)
        guitarPlayer = project.patterns.compactMap { $0.template }.first { $0.hasPrefix(GuitarPhrases.templatePrefix) }
        drummer = project.patterns.compactMap { $0.template }.first { $0.hasPrefix(DrumPhrases.templatePrefix) }
    }

    /// 74 · What this song used in a slot of `Variety`; nil when the memory predates the field or the song has none.
    public func value(for slot: Variety.Slot) -> String? {
        let text: String? = switch slot {
        case .chords: keys
        case .bass: bass
        case .lead: lead.isEmpty ? nil : lead
        case .kit: kit
        case .intro: intro
        case .texture: texture
        case .bassStyle: bassStyle
        case .guitarPlayer: guitarPlayer
        case .drummer: drummer
        case .band, .riff, .key: nil
        }
        return text?.isEmpty == false ? text : nil
    }

    /// Chords as degrees of the key, one pass of a repeating loop, repeats merged, at most eight
    /// ("i-VI-III-VII" for a four-chord loop written once or filling the part).
    public static func degrees(_ chords: [Chord], keyRoot: Int) -> String {
        let numerals = ["I", "bII", "II", "bIII", "III", "IV", "#IV", "V", "bVI", "VI", "bVII", "VII"]
        let names = chords.map { chord -> String in
            let numeral = numerals[((chord.root - keyRoot) % 12 + 12) % 12]
            let minorish = [Quality.minor, .m7, .dim, .m6, .m9].contains(chord.quality)
            return minorish ? numeral.lowercased() : numeral
        }
        // The shortest loop the chords repeat.
        let period = (1...max(1, names.count)).first { length in names.count % length == 0 && names.indices.allSatisfy { names[$0] == names[$0 % length] } } ?? names.count
        var result: [String] = []
        for name in names.prefix(period) where result.last != name { result.append(name) }
        return result.prefix(8).joined(separator: "-")
    }

    /// How many of form, tempo (3 BPM or more), key, progression, groove and lead differ.
    public func differences(from other: GenerationFingerprint) -> Int {
        var changed = [form != other.form, abs(tempo - other.tempo) >= 3, key != other.key, progression != other.progression, groove != other.groove, lead != other.lead]
        // 74: the sounds count too, where both songs know them (memories from before 74 do not).
        for (mine, theirs) in [(keys, other.keys), (bass, other.bass), (kit, other.kit), (intro, other.intro)] { if let mine, let theirs { changed.append(mine != theirs) } }
        return changed.filter { $0 }.count
    }

    /// For a prompt: "form i4 v8 c8 o4, 92 BPM, A minor, chords i-VI-III-VII, groove lofi-dusty, lead rhodes".
    public var line: String {
        "form \(form), \(tempo) BPM, \(key), chords \(progression), groove \(groove)" + (lead.isEmpty ? "" : ", lead \(lead)")
            + (keys.map { ", chords on \($0)" } ?? "")
    }
}

// MARK: - 65 · The offline composer's new forms

extension RulesBackingComposer {
    /// Nothing in the song holds its key: no melody, no recording, no locked track.
    static func isBlank(_ project: Project) -> Bool {
        (project.audioTracks ?? []).isEmpty && !project.tracks.contains { $0.locked == true } && !project.patterns.contains { !($0.notes ?? []).isEmpty }
    }

    /// A new form by rules (`plan` with `.free`): the style's form for the request, unlike the last
    /// songs (`BackingBrief.recent`): another form, a progression and a beat they did not play
    /// while the family has one, and, when the song may change them, another key and tempo than
    /// the last song's. Drums play only where the form's layers have them; an ostinato style plays
    /// arpeggios and broken chords over an ostinato bass, a build arpeggios that pulse at its peak.
    /// 66 · `profile`: the style profile the words resolve to (London jazz): its mode, tempo range,
    /// harmonic rhythm, beat, techniques, feel and band, inside the form's shape and rests.
    static func formPlan(_ brief: BackingBrief, project: Project, genre named: BeatPreset.Genre, family: StyleHarmony.Family, beat: Bool,
                         profile: MusicStyleProfile? = nil) -> BackingPlan {
        let request = brief.words
        let recent = Array(brief.recent.suffix(4))  // 74: the form's window stays four
        let form = StyleForms.plan(StyleForms.Request(words: request, family: family, variation: brief.variation, avoid: recent))
        // "Acoustic British jazz" is a jazz trio's beat and voicings, not the handpan's.
        let genre = form.shape == .ostinato && named == .acoustic && project.scale?.layout == nil ? BeatPreset.Genre.jazz : named
        let seed = StyleHarmony.seed(request)
        let pick = StyleForms.pick(seed, max(0, brief.variation) + recent.count)
        // The style's usual mode in the relative key, as before; another key and tempo than the last song's. 84: a key the words name stays.
        var keyed = project, named = false
        if !brief.keepKeyAndTempo, project.scale == nil { (keyed, named) = Self.keyed(project, words: request, usualMinor: profile?.prefersMinor ?? family.usualMinor) }
        // 84: a song that starts from nothing takes a key of its own; every first song was in C major or A minor.
        if !brief.keepKeyAndTempo, project.scale == nil, !named, ChordKeyFinder.mode(in: request) == nil, Self.isBlank(project) { keyed.keyRoot = (keyed.keyRoot + [0, 7, 2, 5, 10, 9, 4, 3][Int((seed >> 8) % 8 &+ UInt64(max(0, brief.variation))) % 8]) % 12 }
        // 66: the style's tempo range (London jazz 84–118 BPM); a spelled tempo stays as spelled. 84: every style the words name has its
        // usual range (`StyleTempo`), a few BPM apart from one variation or song to the next.
        let usual = brief.keepKeyAndTempo ? nil : StyleTempo.choice(request, profile: profile, variation: brief.variation, after: recent.last?.tempo)
        var tempo = usual?.tempo ?? Int(project.bpm.rounded())
        if !brief.keepKeyAndTempo, let last = recent.last {
            if project.scale == nil, !named, last.key == "\(ClaudeBacking.roots[keyed.keyRoot]) \(keyed.minor ? "minor" : "major")" { keyed.keyRoot = (keyed.keyRoot + (pick % 2 == 0 ? 5 : 7)) % 12 }
            if usual == nil, abs(last.tempo - tempo) < 3 { tempo = min(180, max(60, tempo + [6, -6, 9, -9][pick % 4])) }
        }
        keyed.bpm = Double(tempo)
        let verseBars = (form.parts.first { StyleForms.letter($0.name) == "v" } ?? form.parts.first { $0.kind == .verse })?.bars
        // A progression the last songs played is skipped while the family has another.
        let played = Set(recent.map(\.progression))
        var harmony = StyleHarmony.song(family, project: keyed, seed: seed, variation: brief.variation, verseBars: verseBars)
        if !played.isEmpty {
            for step in 0..<8 {
                let next = StyleHarmony.song(family, project: keyed, seed: seed, variation: brief.variation + step, verseBars: verseBars)
                if !played.contains(GenerationFingerprint.degrees(next.slots(.verse, bars: verseBars ?? 8).map(\.chord), keyRoot: keyed.keyRoot)) { harmony = next; break }
            }
        }
        // The first of the genre's beats near the tempo that the last songs did not use. 66: of the
        // profile's beats where it chooses them (London jazz: straight and broken grooves, no swing).
        let bpm = Double(tempo)
        // 84: hand drums the words name play cycles of their own.
        let hands = HandDrums.cycles(named: request, bpm: bpm)
        // 84: disco is the style of four on the floor, not a funk beat.
        let floor = StyleBand.exact(positiveGenreWords(request))?.band.id == "disco" ? BeatPreset.preset("funk-disco") : nil
        let beatAt = { (variation: Int) in HandDrums.turn(hands, variation) ?? floor ?? FilmBeats.turn(profile, words: request, variation: variation) ?? profile?.rhythm(bpm: bpm, variation: variation) ?? rhythm(for: genre, bpm: bpm, variation: variation) }
        let grooves = Set(recent.map(\.groove))
        let shift = (0..<max(1, BeatPreset.presets(genre).count, profile?.curatedBeats.count ?? 0)).first { step in
            beatAt(brief.variation + step).map { !grooves.contains($0.id) } ?? true
        } ?? 0
        // British jazz is a piano trio unless the words name other instruments. 66: the profile's band
        // (a cello on the bass line instead of the double bass stays there; its kit fills the drums).
        // 84: the guitar of a rock or metal request is the distorted one, as in every other composer.
        var instruments = (profile.map { $0.instruments(in: request) } ?? InstrumentRequest.plan(request)).map { StyleBand.resolvingBareGuitar($0, words: request) }
        if StyleForms.sub(for: request) == .britishJazz, project.scale?.layout == nil {
            var trio = instruments ?? BackingPlan.Instruments()
            trio.chords = trio.chords ?? "grand-steinway"
            // 84: "no upright bass" leaves the bass to the band.
            if profile?.replaces("upright-pizz") != true, !InstrumentRequest.refuses("upright-pizz", in: request) { trio.bass = trio.bass ?? "upright-pizz" }
            trio.drums = trio.drums ?? profile?.kitID ?? "kit-brushes"
            instruments = trio
        }
        // 84: each variation, and each next song, moves on to another way of playing the chords and the bass.
        let ways = pairs(request, family: family, genre: genre, project: project)
        let (texture, bass) = ways[(max(0, brief.variation) + recent.count) % ways.count]
        let heldEdges = family == .ambient || family == .cinematic
        let parts = form.parts.map { part -> BackingPlan.Part in
            let edge = part.kind == .intro || part.kind == .outro
            let chorus = part.kind == .chorus
            let variation = brief.variation + shift + (chorus ? 1 : 0)
            let preset = beat && part.layers.contains(.drums) ? beatAt(variation) : nil
            var partTexture = edge && texture != .handpan ? ChordTexture.pad : texture
            // The bass plays the style's line from the start (calm parts play it softer); only
            // ambient and film music hold long notes at the edges.
            var partBass = edge && heldEdges ? BassStyle.held : bass
            switch form.shape {
            case .ostinato:
                if texture != .handpan { partTexture = edge || chorus ? .arpeggio : .broken }
                partBass = .ostinato
            case .build:
                if texture != .handpan { partTexture = chorus ? .pulse : .arpeggio }
                partBass = chorus ? .eighths : .ostinato
            case .band: break
            }
            var chords = harmony.plan(part.kind, bars: part.bars)
            var partFeel = feel(for: genre)
            // 66: the profile's harmonic rhythm, techniques and feel. An ostinato or a build keeps its
            // picked figures unless the profile's are its own (a handpan, held chords, stabs), and its
            // bass line unless the bass is bowed.
            if let profile {
                chords = profile.slowed(chords)
                let styledTexture = profile.texture(partTexture, calm: edge, chordsInstrument: instruments?.chords)
                if form.shape == .band || ![.arpeggio, .pulse].contains(styledTexture) { partTexture = styledTexture }
                if form.shape == .band || [.arco, .longTones].contains(profile.technique(for: .bass)) { partBass = profile.bass(partBass, calm: edge && heldEdges) }
                partFeel = profile.feelLevel(partFeel)
            }
            return BackingPlan.Part(name: part.name, bars: part.bars, chords: chords, rhythm: preset?.id ?? "none", bass: partBass.rawValue,
                                    texture: partTexture.rawValue, energy: part.energy.rawValue, feel: partFeel.rawValue,
                                    strumHand: partTexture == .strum ? strumHand(for: genre)?.rawValue : nil)
        }
        let names = form.parts.map { StyleForms.localizedName($0.name) }.joined(separator: " → ")
        return BackingPlan(title: project.name, tempo: tempo, key: .init(root: ClaudeBacking.roots[keyed.keyRoot], mode: keyed.minor ? "minor" : "major"), sections: parts,
                           explanation: WholeSongStrings.t("Offline plan in the %@ style, form: %@.", NSLocalizedString(genre.title, comment: "Genre"), names),
                           instruments: instruments, styleProfile: MusicStyleProfile.planField(for: request))
    }
}
